import Foundation
import XPC

// SMJobBless copies this helper out of the app. Use an embedded requirement,
// independent of the current location of any app bundle on disk.
@available(macOS 11, *)
func startLegacyListener() throws -> xpc_connection_t {
    let transport = try LegacyTransport(requirement: LegacyTransport.appRequirement)
    let listener = xpc_connection_create_mach_service(
        legacyServiceName, nil, UInt64(XPC_CONNECTION_MACH_SERVICE_LISTENER))
    do { try transport.pin(listener) }
    catch { xpc_connection_cancel(listener); throw error }
    xpc_connection_set_event_handler(listener) { incoming in
        guard xpc_get_type(incoming) == XPC_TYPE_CONNECTION else { return }
        acceptLegacyPeer(incoming, transport: transport)
    }
    xpc_connection_activate(listener)
    return listener
}

@available(macOS 11, *)
func acceptLegacyPeer(_ peer: xpc_connection_t, transport: LegacyTransport) {
    let uid = xpc_connection_get_euid(peer)
    let session = Session(uid: uid)
    guard uid != 0, session.isConsoleUser() else { xpc_connection_cancel(peer); return }
    // XPC serializes this handler. An invalidation is enqueued behind any
    // preceding set request, so it can never leave a newly acquired lease.
    xpc_connection_set_event_handler(peer) { [weak peer] request in
        if xpc_get_type(request) == XPC_TYPE_ERROR {
            workQueue.async { engine.disconnected(owner: session.id) }
            return
        }
        guard let peer else { return }
        guard transport.accepts(request), xpc_connection_get_euid(peer) == uid,
              session.isConsoleUser(), let action = xpc_dictionary_get_string(request, "action"),
              let response = xpc_dictionary_create_reply(request) else {
            xpc_connection_cancel(peer)
            return
        }
        let reply: (Bool, String) -> Void = { active, message in
            xpc_dictionary_set_bool(response, "active", active)
            xpc_dictionary_set_string(response, "message", message)
            xpc_connection_send_message(peer, response)
        }
        switch String(cString: action) {
        case "set":
            guard let enabled = xpc_dictionary_get_value(request, "enabled"),
                  xpc_get_type(enabled) == XPC_TYPE_BOOL else { xpc_connection_cancel(peer); return }
            session.setEnabled(xpc_bool_get_value(enabled), reply: reply)
        case "heartbeat": session.heartbeat(reply: reply)
        case "status": session.status(reply: reply)
        default: xpc_connection_cancel(peer)
        }
    }
    xpc_connection_activate(peer)
}
