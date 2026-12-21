import AppKit
import Darwin
import Combine

/// The parent Usage app owns launch, visibility and updates. Keep the
/// Codenotch bundle identifier so existing user customisations survive.
@MainActor
final class UsageHost {
    nonisolated static var managed: Bool { ProcessInfo.processInfo.arguments.contains("--usage-managed") }
    nonisolated static var initiallyEnabled: Bool { !ProcessInfo.processInfo.arguments.contains("--usage-notch-off") }
    private let prefix = "com.an-mzn.usage.notch."
    private let center = DistributedNotificationCenter.default()
    private var observers: [NSObjectProtocol] = []
    private var parentTimer: Timer?
    private var heartbeatTimer: Timer?
    var enabled = UsageHost.initiallyEnabled
    var onVisibility: ((Bool) -> Void)?
    var onSettings: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onProfiles: (() -> Void)?
    var onMenuStyle: ((Bool) -> Void)?

    struct Reading: Codable {
        let id: String
        let name: String
        let provider: String
        let account: String?
        let plan: String?
        let windows: [Window]
        let stale: Bool

        struct Window: Codable {
            let id: String
            let label: String
            let usedFraction: Double?
            let resetsAt: Date?
            let duration: Double?
            let detail: String?
        }
    }

    private var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Usage/Integration", isDirectory: true)
    }

    func start() {
        for command in ["show", "hide", "settings", "refresh", "profiles", "settingsState", "quit"] {
            observers.append(center.addObserver(forName: Notification.Name(prefix + command), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    switch command {
                    case "show", "hide":
                        self.enabled = command == "show"
                        self.onVisibility?(self.enabled)
                    case "settings": self.onSettings?()
                    case "refresh": self.onRefresh?()
                    case "profiles": self.onProfiles?()
                    case "settingsState": self.onMenuStyle?(HostPreferencesBridge.read().map { $0.menuBarVisible && $0.menuStyle == "detailed" } ?? false)
                    default: NSApp.terminate(nil)
                    }
                }
            })
        }
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "--usage-parent-pid"), arguments.indices.contains(index + 1),
           let pid = Int32(arguments[index + 1]) {
            let parentCheck = Timer(timeInterval: 5, repeats: true) { _ in
                // LaunchServices can temporarily omit background apps after
                // wake. Only exit when the parent process really is gone.
                if kill(pid, 0) == -1 && errno == ESRCH { NSApp.terminate(nil) }
            }
            RunLoop.main.add(parentCheck, forMode: .common)
            parentTimer = parentCheck
            let heartbeat = Timer(timeInterval: 10, repeats: true) { _ in
                DistributedNotificationCenter.default().postNotificationName(
                    Notification.Name("com.an-mzn.usage.notch.heartbeat"), object: nil,
                    userInfo: ["pid": Int(ProcessInfo.processInfo.processIdentifier)], options: .deliverImmediately)
            }
            RunLoop.main.add(heartbeat, forMode: .common)
            heartbeatTimer = heartbeat
        }
        onMenuStyle?(HostPreferencesBridge.read().map { $0.menuBarVisible && $0.menuStyle == "detailed" } ?? false)
        post("ready")
    }

    private func post(_ command: String) {
        center.postNotificationName(Notification.Name(prefix + command), object: nil, userInfo: nil, options: .deliverImmediately)
    }

    func refreshUsage() { post("refreshUsage") }
    func quitUsage() { post("quitUsage") }

    func requestVisibility(_ enabled: Bool) {
        center.postNotificationName(Notification.Name(prefix + "settingsCommand"), object: nil,
                                    userInfo: ["action": "notchEnabled", "value": String(enabled)],
                                    options: .deliverImmediately)
    }

    func publish(_ snapshots: [ProviderSnapshot], accounts: [ProviderSummary]) {
        let readings = snapshots.map { snapshot in
            Reading(id: snapshot.id, name: snapshot.displayName, provider: snapshot.glyph.rawValue,
                    account: accounts.first(where: { $0.id == snapshot.id })?.account?.label,
                    plan: snapshot.plan, windows: snapshot.windows.map {
                Reading.Window(id: $0.id, label: $0.label, usedFraction: $0.usedFraction,
                               resetsAt: $0.resetsAt, duration: $0.duration,
                               detail: $0.detail ?? $0.usedText)
            }, stale: snapshot.status != .ok)
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let url = directory.appendingPathComponent("notch-readings.json")
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(readings)
            guard (try? Data(contentsOf: url)) != data else { return }
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            post("readings")
        } catch { }
    }

    /// Include accounts configured through Usage alongside the engine's native
    /// providers. Prefer a matching engine account, whose detailed data and
    /// session tracking extend the shared reading.
    func supplement(_ snapshots: [ProviderSnapshot], accounts: [ProviderSummary]) -> [ProviderSnapshot] {
        let url = directory.appendingPathComponent("usage-readings.json")
        guard let data = try? Data(contentsOf: url),
              let readings = try? JSONDecoder().decode([Reading].self, from: data) else { return snapshots }
        let additional = readings.compactMap { reading -> ProviderSnapshot? in
            let raw = reading.provider == "antigravity" ? "gemini" : reading.provider
            guard let glyph = ProviderGlyph(rawValue: raw) else { return nil }
            if let address = reading.account?.lowercased(), !address.isEmpty,
               readings.filter({ $0.provider == reading.provider && $0.account?.lowercased() == address }).count == 1,
               accounts.filter({ $0.glyph == glyph && $0.account?.label?.lowercased() == address }).count == 1 { return nil }
            guard !reading.windows.isEmpty else { return nil }
            let windows = reading.windows.map {
                LimitWindow(id: $0.id, label: $0.label, usedFraction: $0.usedFraction,
                            detail: $0.detail, resetsAt: $0.resetsAt, duration: $0.duration)
            }
            return ProviderSnapshot(id: "usage-" + reading.id, displayName: reading.name, glyph: glyph,
                                    fidelity: .official, status: reading.stale ? .stale(since: .distantPast) : .ok,
                                    windows: windows, weeklyID: windows.first(where: { $0.duration == 604_800 })?.id,
                                    plan: reading.plan)
        }
        return snapshots + additional
    }
}
