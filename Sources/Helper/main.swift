import Foundation
import SystemConfiguration
import Darwin
import IOKit

final class SystemPowerBackend: PowerBackend {
    private let directory = URL(fileURLWithPath: "/var/db/local.xingzhe.awake", isDirectory: true)
    private var journal: URL { directory.appendingPathComponent("recovery.json") }

    private func pmset(_ arguments: [String]) throws -> String {
        let started = ProcessInfo.processInfo.systemUptime
        defer {
            let elapsed = ProcessInfo.processInfo.systemUptime - started
            if elapsed > 2 {
                AwakeLog.helper.notice("Slow pmset operation: arguments=\(arguments.joined(separator: " ")), seconds=\(elapsed)")
            }
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let watchdog = DispatchWorkItem { [weak process] in
            if let process, process.isRunning { process.terminate() }
        }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 5, execute: watchdog)
        let hardStop = DispatchWorkItem { [weak process] in
            if let process, process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 6, execute: hardStop)
        defer { watchdog.cancel(); hardStop.cancel() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(decoding: data, as: UTF8.self)
        guard process.terminationStatus == 0 else {
            throw AwakeError(text: "电源设置失败：\(output.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return output
    }

    func readDisabled() throws -> Bool {
        try SleepStateReader.read(pmsetOutput: { try self.pmset(["-g"]) }, kernelValue: {
            let root = IOServiceGetMatchingService(mach_port_t(MACH_PORT_NULL), IOServiceMatching("IOPMrootDomain"))
            guard root != IO_OBJECT_NULL else { return nil }
            defer { IOObjectRelease(root) }
            return IORegistryEntryCreateCFProperty(root, "SleepDisabled" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        })
    }

    func writeDisabled(_ value: Bool) throws { _ = try pmset(["-a", "disablesleep", value ? "1" : "0"]) }
    func readJournal() throws -> Bool? {
        guard FileManager.default.fileExists(atPath: journal.path) else { return nil }
        let data = try Data(contentsOf: journal)
        return try JSONDecoder().decode(Bool.self, from: data)
    }
    func saveJournal(_ value: Bool) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(value).write(to: journal, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: journal.path)
        let fd = open(journal.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { throw AwakeError(text: "无法保存恢复记录。") }
        defer { close(fd) }
        guard fsync(fd) == 0 else { throw AwakeError(text: "无法同步恢复记录。") }
    }
    func clearJournal() throws { try FileManager.default.removeItem(at: journal) }
}

let workQueue = DispatchQueue(label: "local.xingzhe.awake.power", qos: .userInitiated)
let engine = RecoveryEngine(backend: SystemPowerBackend())

final class Session: NSObject, AwakeService {
    let id = UUID()
    let uid: uid_t
    init(uid: uid_t) { self.uid = uid }

    func isConsoleUser() -> Bool {
        var current: uid_t = 0
        _ = SCDynamicStoreCopyConsoleUser(nil, &current, nil)
        return uid == current && uid != 0
    }

    func setEnabled(_ enabled: Bool, reply: @escaping (Bool, String) -> Void) {
        workQueue.async {
            do {
                AwakeLog.helper.notice("Set enabled=\(enabled)")
                if enabled {
                    guard self.isConsoleUser() else { throw AwakeError(text: "仅当前登录用户可以开启。") }
                    try engine.enable(owner: self.id, now: ProcessInfo.processInfo.systemUptime)
                } else { try engine.disable(owner: self.id) }
                reply(engine.owner == self.id, "")
            } catch {
                AwakeLog.helper.error("Set failed: \(error.localizedDescription)")
                reply(engine.owner == self.id, error.localizedDescription)
            }
        }
    }
    func heartbeat(reply: @escaping (Bool, String) -> Void) {
        workQueue.async {
            do {
                guard self.isConsoleUser() else {
                    engine.disconnected(owner: self.id)
                    throw AwakeError(text: "用户会话已切换，已结束保持清醒。")
                }
                try engine.renew(owner: self.id, now: ProcessInfo.processInfo.systemUptime)
                reply(true, "")
            } catch {
                AwakeLog.helper.error("保持清醒心跳结束：\(error.localizedDescription)")
                reply(false, error.localizedDescription)
            }
        }
    }
    func status(reply: @escaping (Bool, String) -> Void) {
        workQueue.async { reply(engine.owner == self.id, engine.lastError) }
    }
}

#if !LEGACY_HELPER
final class ListenerDelegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier != 0 else { return false }
        let session = Session(uid: connection.effectiveUserIdentifier)
        connection.exportedInterface = NSXPCInterface(with: AwakeService.self)
        connection.exportedObject = session
        connection.invalidationHandler = { workQueue.async { engine.disconnected(owner: session.id) } }
        connection.interruptionHandler = { workQueue.async { engine.disconnected(owner: session.id) } }
        connection.resume()
        return true
    }
}
#endif

if CommandLine.arguments.contains("--diagnostics") {
    do {
        print("SleepDisabled=\(try SystemPowerBackend().readDisabled())")
#if LEGACY_HELPER
        print("legacyService=\(legacyServiceName)")
#else
        let containingApp = try containingAppURL()
        print("clientRequirement=\(try signingRequirement(for: containingApp))")
#endif
        exit(0)
    } catch { fputs("\(error.localizedDescription)\n", stderr); exit(1) }
}

guard geteuid() == 0 else { fputs("后台服务需要系统授权。\n", stderr); exit(1) }
// An OS upgrade can leave an older blessed job registered. Only one daemon
// may ever read/write the recovery journal or change the global preference.
let powerLock = open("/var/run/local.xingzhe.awake.power.lock",
                     O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
guard powerLock >= 0 else { exit(1) }
if flock(powerLock, LOCK_EX | LOCK_NB) != 0 {
#if LEGACY_HELPER
    if #available(macOS 13, *), errno == EWOULDBLOCK { exit(0) }
#endif
    exit(1)
}
#if LEGACY_HELPER
// On Ventura and later the app uses SMAppService. Recover once if necessary,
// then retire without opening the old endpoint. launchd retries on failure.
if #available(macOS 13, *) {
    do { try engine.recover(); exit(0) } catch { exit(1) }
}
#endif
// Recover even if the containing application has since become invalid.
workQueue.sync { try? engine.recover() }
let timer = DispatchSource.makeTimerSource(queue: workQueue)
timer.schedule(deadline: .now() + 2, repeating: 2)
timer.setEventHandler { engine.tick(now: ProcessInfo.processInfo.systemUptime) }
timer.resume()

#if LEGACY_HELPER
let listener: xpc_connection_t
do { listener = try startLegacyListener() }
catch { AwakeLog.helper.error("旧版后台初始化失败：\(error.localizedDescription)"); exit(1) }
#else
let listener = NSXPCListener(machServiceName: serviceName)
let delegate = ListenerDelegate()
do {
    listener.setConnectionCodeSigningRequirement(try signingRequirement(for: containingAppURL()))
    listener.delegate = delegate
    listener.resume()
} catch { AwakeLog.helper.error("后台初始化失败：\(error.localizedDescription)") }
#endif
// Remain alive to retry restoration, even if authentication cannot initialize.
for sig in [SIGTERM, SIGINT] { signal(sig, SIG_IGN) }
let shutdown = DispatchSource.makeSignalSource(signal: SIGTERM, queue: workQueue)
shutdown.setEventHandler {
    // The older launchd job retries unsuccessful exits. Never signal a
    // successful shutdown while the recovery journal still needs attention.
    do { try engine.recover(); exit(0) } catch { exit(1) }
}
shutdown.resume()
dispatchMain()
