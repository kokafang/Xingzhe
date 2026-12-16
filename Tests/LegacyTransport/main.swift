// Anonymous, user-owned XPC only. No launchd registration, admin privileges
// or production power settings. Exercise the real listener with a fake session.
import Foundation
import XPC

let workQueue = DispatchQueue(label: "test.legacy.power")
let engine = FakeEngine()
final class FakeEngine {
    var owner: UUID?
    var changes = 0
    func disconnected(owner: UUID) {
        if self.owner == owner { self.owner = nil }
    }
}
final class Session {
    let id = UUID()
    let uid: uid_t
    init(uid: uid_t) { self.uid = uid }
    func isConsoleUser() -> Bool { uid == geteuid() }
    func setEnabled(_ enabled: Bool, reply: @escaping (Bool, String) -> Void) {
        workQueue.async {
            engine.changes += 1
            engine.owner = enabled ? self.id : nil
            reply(enabled, "")
        }
    }
    func status(reply: @escaping (Bool, String) -> Void) {
        workQueue.async { reply(engine.owner == self.id, "") }
    }
    func heartbeat(reply: @escaping (Bool, String) -> Void) { status(reply: reply) }
}

func require(_ result: Bool, _ message: String) {
    if !result { fputs("FAIL: \(message)\n", stderr); exit(1) }
    print("PASS: \(message)")
}

let local = try LegacyTransport(requirement: signingRequirement(for: loadedExecutableURL()))
let app = try LegacyTransport(requirement: LegacyTransport.appRequirement)
let helper = try LegacyTransport(requirement: LegacyTransport.helperRequirement)
require(!local.accepts(xpc_dictionary_create_empty()), "locally created messages have no authenticated sender")

func makeClient(allow: LegacyTransport, pin: Bool) throws -> xpc_connection_t {
    let listener = xpc_connection_create(nil, nil)
    if pin { try allow.pin(listener) }
    xpc_connection_set_event_handler(listener) { peer in
        guard xpc_get_type(peer) == XPC_TYPE_CONNECTION else { return }
        acceptLegacyPeer(peer, transport: allow)
    }
    xpc_connection_activate(listener)
    let client = xpc_connection_create_from_endpoint(xpc_endpoint_create(listener))
    if pin { try local.pin(client) }
    xpc_connection_set_event_handler(client) { _ in xpc_connection_cancel(listener) }
    xpc_connection_activate(client)
    return client
}

func send(_ client: xpc_connection_t, _ action: String, _ enabled: Bool? = nil) -> Bool? {
    let request = xpc_dictionary_create_empty()
    xpc_dictionary_set_string(request, "action", action)
    if let enabled { xpc_dictionary_set_bool(request, "enabled", enabled) }
    let response = xpc_connection_send_message_with_reply_sync(client, request)
    if xpc_get_type(response) == XPC_TYPE_ERROR { return nil }
    guard local.accepts(response), !helper.accepts(response),
          let active = xpc_dictionary_get_value(response, "active"),
          xpc_get_type(active) == XPC_TYPE_BOOL else { return nil }
    return xpc_bool_get_value(active)
}

require(geteuid() != 0, "test process runs without root privileges")
for pin in [false, true] {
    let client = try makeClient(allow: local, pin: pin)
    require(send(client, "set", true) == true, "authenticated request and reply, pin=\(pin)")
    require(send(client, "heartbeat") == true, "heartbeat belongs to the same session")
    require(send(client, "set", false) == false, "disable reaches the mock service")
    require(send(client, "set", true) == true, "re-enable before disconnect")
    xpc_connection_cancel(client)
    let deadline = Date().addingTimeInterval(2)
    while Date() < deadline && workQueue.sync(execute: { engine.owner != nil }) { usleep(10_000) }
    require(workQueue.sync { engine.owner == nil }, "disconnect restores the session")
}
let expected = workQueue.sync { engine.changes }
let rejected = try makeClient(allow: app, pin: false)
require(send(rejected, "set", true) == nil, "the app requirement rejects an unrelated signed executable")
xpc_connection_cancel(rejected)
let malformed = try makeClient(allow: local, pin: false)
require(send(malformed, "set") == nil, "missing enabled value cannot disable the session")
xpc_connection_cancel(malformed)
require(workQueue.sync { engine.changes == expected }, "rejected messages never reach power operations")
