import Foundation
import os

// Log only app-owned state and errors; never enable system-wide private logging.
struct AwakeLog {
    static let app = AwakeLog("app")
    static let helper = AwakeLog("helper")
    static let recovery = AwakeLog("recovery")
    private let log: OSLog

    private init(_ category: String) {
        log = OSLog(subsystem: "local.xingzhe.awake", category: category)
    }

    func notice(_ message: String) { os_log("%{public}@", log: log, type: .default, message) }
    func error(_ message: String) { os_log("%{public}@", log: log, type: .error, message) }
}
