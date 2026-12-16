import Foundation
import Security
import XPC

let legacyServiceName = "local.xingzhe.awake.legacy"

// NSXPCConnection's signature checks require macOS 13. On 11 and 12, check
// the audit token attached to *each message*, including each reply. Never
// identify a process by PID or by a path provided in the message.
@available(macOS 11, *)
struct LegacyTransport {
    private static let developer = #" and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "HFM5UG38N7""#
    static let appRequirement = #"identifier "local.xingzhe.awake""# + developer
    static let helperRequirement = "identifier \"\(legacyServiceName)\"" + developer

    // The SDK declares SecCodeCreateWithXPCMessage without an availability
    // annotation. Resolve it only on supported systems to keep the app
    // loadable on older Intel Macs. The Security framework is already linked.
    private typealias CreateCode = @convention(c) (
        xpc_object_t, UInt32, UnsafeMutablePointer<Unmanaged<SecCode>?>
    ) -> OSStatus
    private static let createCode: CreateCode? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "SecCodeCreateWithXPCMessage") else {
            return nil
        }
        return unsafeBitCast(symbol, to: CreateCode.self)
    }()

    private let requirement: SecRequirement
    private let expression: String

    init(requirement expression: String) throws {
        var parsed: SecRequirement?
        guard Self.createCode != nil,
              SecRequirementCreateWithString(expression as CFString, [], &parsed) == errSecSuccess,
              let parsed else { throw AwakeError(text: "无法初始化后台服务签名校验。") }
        self.requirement = parsed
        self.expression = expression
    }

    // Install before activation, on the listener and the outgoing connection.
    func pin(_ connection: xpc_connection_t) throws {
        if #available(macOS 12, *),
           xpc_connection_set_peer_code_signing_requirement(connection, expression) != 0 {
            throw AwakeError(text: "无法设置后台服务签名要求。")
        }
    }

    func accepts(_ message: xpc_object_t) -> Bool {
        var reference: Unmanaged<SecCode>?
        guard xpc_get_type(message) == XPC_TYPE_DICTIONARY,
              let create = Self.createCode,
              create(message, 0, &reference) == errSecSuccess,
              let code = reference?.takeRetainedValue() else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
}
