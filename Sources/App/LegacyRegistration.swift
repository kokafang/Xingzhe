import Foundation
import ServiceManagement
import Security

// Called only from an explicit activation or repair on Big Sur / Monterey.
// SMJobBless installs a verified copy in /Library/PrivilegedHelperTools.
@available(macOS, introduced: 11, obsoleted: 13)
enum LegacyRegistration {
    static let installed = URL(fileURLWithPath: "/Library/PrivilegedHelperTools/" + legacyServiceName)
    static let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LaunchServices/" + legacyServiceName)

    static func installIfNeeded(force: Bool = false) throws {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(LegacyTransport.helperRequirement as CFString, [], &requirement) == errSecSuccess,
              let requirement,
              SecStaticCodeCreateWithPath(bundled as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), requirement) == errSecSuccess
        else { throw AwakeError(text: "旧版后台服务的签名无效，请安装官方签名版本。") }

        let files = FileManager.default
        if !force, files.fileExists(atPath: "/Library/LaunchDaemons/\(legacyServiceName).plist"),
           files.contentsEqual(atPath: installed.path, andPath: bundled.path) { return }

        var auth: AuthorizationRef?
        let status = kSMRightBlessPrivilegedHelper.withCString { name -> OSStatus in
            var item = AuthorizationItem(name: name, valueLength: 0, value: nil, flags: 0)
            return withUnsafeMutablePointer(to: &item) { pointer in
                var rights = AuthorizationRights(count: 1, items: pointer)
                return AuthorizationCreate(&rights, nil, [.interactionAllowed, .extendRights, .preAuthorize], &auth)
            }
        }
        guard status == errAuthorizationSuccess, let auth else {
            throw AwakeError(text: status == errAuthorizationCanceled ? "已取消授权，醒着未开启。" : "需要管理员授权才能安装后台服务。")
        }
        defer { AuthorizationFree(auth, [.destroyRights]) }
        var error: Unmanaged<CFError>?
        guard SMJobBless(kSMDomainSystemLaunchd, legacyServiceName as CFString, auth, &error) else {
            let reason = error?.takeRetainedValue().localizedDescription ?? "请重试。"
            throw AwakeError(text: "安装后台服务失败：\(reason)")
        }
        guard files.contentsEqual(atPath: installed.path, andPath: bundled.path) else {
            throw AwakeError(text: "后台服务版本不匹配，未更改电源设置。")
        }
    }
}
