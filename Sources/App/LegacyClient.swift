import Foundation
import XPC

// The connection and UI callbacks belong to the main queue. Claim a reply
// off-main, just like ServiceClient, so a busy menu cannot cause a timeout.
@available(macOS 11, *)
final class LegacyClient {
    private var connection: xpc_connection_t?
    var onDisconnect: (() -> Void)?

    private func connect(_ transport: LegacyTransport) throws -> xpc_connection_t {
        if let connection { return connection }
        let peer = xpc_connection_create_mach_service(
            legacyServiceName, nil, UInt64(XPC_CONNECTION_MACH_SERVICE_PRIVILEGED))
        do { try transport.pin(peer) }
        catch { xpc_connection_cancel(peer); throw error }
        // This side only expects solicited replies. An interruption or an
        // unsolicited message ends this session and requires a new connection.
        xpc_connection_set_event_handler(peer) { [weak self, weak peer] _ in
            DispatchQueue.main.async {
                guard let self, let peer, self.connection === peer else { return }
                self.disconnect()
                self.onDisconnect?()
            }
        }
        connection = peer
        xpc_connection_activate(peer)
        return peer
    }

    func request(_ action: String, enabled: Bool = false, completion: @escaping (Bool, String) -> Void) {
        let reply = ServiceReply(completion: completion)
        do {
            let transport = try LegacyTransport(requirement: LegacyTransport.helperRequirement)
            let peer = try connect(transport)
            let request = xpc_dictionary_create_empty()
            xpc_dictionary_set_string(request, "action", action)
            xpc_dictionary_set_bool(request, "enabled", enabled)
            xpc_connection_send_message_with_reply(peer, request, nil) { [weak self, weak peer] response in
                guard let peer, xpc_connection_get_euid(peer) == 0,
                      transport.accepts(response),
                      let active = xpc_dictionary_get_value(response, "active"),
                      xpc_get_type(active) == XPC_TYPE_BOOL,
                      let raw = xpc_dictionary_get_string(response, "message"),
                      let message = String(validatingUTF8: raw) else {
                    DispatchQueue.main.async {
                        guard let self, let peer, self.connection === peer else { return }
                        self.disconnect()
                    }
                    reply.resolve(false, "后台服务未连接或签名校验失败。")
                    return
                }
                reply.resolve(xpc_bool_get_value(active), message)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + ServiceTiming.responseTimeout) { [weak self, weak peer] in
                guard reply.resolve(false, "后台服务响应超时，正在自动恢复原设置。") else { return }
                if let peer, self?.connection === peer { self?.disconnect() }
            }
        } catch { reply.resolve(false, error.localizedDescription) }
    }

    func disconnect() {
        guard let peer = connection else { return }
        connection = nil
        xpc_connection_cancel(peer)
    }

    deinit { disconnect() }
}
