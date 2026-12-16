import Foundation

enum WakeSupport: String {
    case managed, blessed, idleOnly

    static var current: WakeSupport {
        if #available(macOS 13, *) { return .managed }
        if #available(macOS 11, *) { return .blessed }
        return .idleOnly
    }
}

protocol WakeClient: AnyObject {
    var onDisconnect: (() -> Void)? { get set }
    func request(_ action: String, enabled: Bool, completion: @escaping (Bool, String) -> Void)
    func disconnect()
}

extension ServiceClient: WakeClient {}
@available(macOS 11, *)
extension LegacyClient: WakeClient {}

func makeWakeClient() -> WakeClient {
    if #available(macOS 13, *) { return ServiceClient() }
    if #available(macOS 11, *) { return LegacyClient() }
    // Local-only sessions never make requests. ServiceClient is lazy and its
    // connection factory rejects pre-13 systems even if called accidentally.
    return ServiceClient()
}
