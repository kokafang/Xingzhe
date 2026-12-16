import Foundation
import ServiceManagement

// Refresh the running daemon for every build, including Developer ID builds
// whose designated signing requirement stays stable across app updates.
final class HelperRegistration {
    @available(macOS 13, *)
    private var service: SMAppService { SMAppService.daemon(plistName: daemonPlist) }
    private let probe = ServiceClient()
    private let defaults = UserDefaults.standard
    private let signatureKey = "registeredHelperAppSignature"
    private(set) var isRepairing = false
    var wasRegistered: Bool { defaults.string(forKey: signatureKey) != nil }
    var requiresApproval: Bool {
        if #available(macOS 13, *) { return service.status == .requiresApproval }
        return false
    }
    var isEnabled: Bool {
        if #available(macOS 13, *) { return service.status == .enabled }
        return false
    }

    private func registrationIdentity() throws -> String {
        let requirement = try signingRequirement(for: Bundle.main.bundleURL)
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        return requirement + "|build=" + build
    }

    func markCurrent() {
        guard #available(macOS 13, *) else { return }
        if let signature = try? registrationIdentity() {
            defaults.set(signature, forKey: signatureKey)
        }
    }

    func ensureCurrent(activating: Bool = false, completion: @escaping (String?) -> Void) {
        guard #available(macOS 13, *) else {
            guard activating, #available(macOS 11, *) else { completion(nil); return }
            isRepairing = true
            DispatchQueue.global(qos: .userInitiated).async {
                let failure: String?
                do { try LegacyRegistration.installIfNeeded(); failure = nil }
                catch { failure = error.localizedDescription }
                DispatchQueue.main.async { self.finish(failure, completion) }
            }
            return
        }
        if activating && (service.status == .notRegistered || service.status == .notFound) {
            do { try service.register() }
            catch { completion(error.localizedDescription); return }
        }
        guard service.status == .enabled else {
            if requiresApproval {
                completion("需批准后台服务 · 批准后再打开开关")
                if activating { SMAppService.openSystemSettingsLoginItems() }
            } else { completion(activating ? "后台服务未启用，请在系统设置中批准。" : nil) }
            return
        }
        do {
            let signature = try registrationIdentity()
            guard defaults.string(forKey: signatureKey) != signature else { completion(nil); return }
            isRepairing = true
            AwakeLog.app.notice("Refreshing helper after app update")
            service.unregister { [weak self] error in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if let error { self.finish(error.localizedDescription, completion); return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        do {
                            try self.service.register()
                            guard self.service.status == .enabled else {
                                self.finish("需批准后台服务 · 批准后再打开开关", completion)
                                return
                            }
                            self.probe.request("status") { _, message in
                                self.probe.disconnect()
                                if message.isEmpty { self.defaults.set(signature, forKey: self.signatureKey) }
                                self.finish(message.isEmpty ? nil : message, completion)
                            }
                        } catch { self.finish(error.localizedDescription, completion) }
                    }
                }
            }
        } catch { completion(error.localizedDescription) }
    }

    private func finish(_ error: String?, _ completion: (String?) -> Void) {
        isRepairing = false
        if let error { AwakeLog.app.error("Helper refresh failed: \(error)") }
        else { AwakeLog.app.notice("Updated helper is ready") }
        completion(error)
    }
}
