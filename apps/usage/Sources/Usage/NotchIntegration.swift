import AppKit
import Darwin
import CryptoKit
import UsageCore

/// Usage owns the lifecycle of the bundled provider/overlay engine. The helper
/// has its historical bundle ID to preserve its existing preferences, sessions
/// and credential permissions.
final class NotchIntegration: NSObject {
    private let identifier = "com.vinz.codenotch"
    private let notification = DistributedNotificationCenter.default()
    private let prefix = "com.an-mzn.usage.notch."
    private let defaults = UserDefaults.standard
    private var running: NSRunningApplication?
    private var launching = false
    private var terminating = false
    private var observation: NSObjectProtocol?
    private var terminationObservation: NSObjectProtocol?
    private var restartWork: DispatchWorkItem?
    private var restartDelay: TimeInterval = 2
    private var watchdog: Timer?
    private var heartbeatObservation: NSObjectProtocol?
    private var lastHeartbeat = ProcessInfo.processInfo.systemUptime
    private var lastWatchdogTick = ProcessInfo.processInfo.systemUptime
    private var launchStarted = ProcessInfo.processInfo.systemUptime
    private var pendingSettings = false
    private var pendingRefresh = false
    var onChange: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onQuit: (() -> Void)?
    var onSettingsCommand: ((String, String) -> Void)?

    private var bundleURL: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Usage.app")
    }

    var isRunning: Bool { running?.isTerminated == false }

    var available: Bool { FileManager.default.fileExists(atPath: bundleURL.path) }

    var enabled: Bool {
        get { defaults.object(forKey: "notchEnabled") as? Bool ?? true }
        set {
            defaults.set(newValue, forKey: "notchEnabled")
            send(newValue ? "show" : "hide")
        }
    }

    private var bridgeFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Usage/Integration", isDirectory: true)
    }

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

    func start() {
        guard available, !terminating else { return }
        startWatchdog()
        guard !launching, running?.isTerminated != false else { return }
        if observation == nil {
            observation = notification.addObserver(forName: Notification.Name(prefix + "ready"),
                                                   object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.send(self.enabled ? "show" : "hide")
                if self.pendingSettings { self.pendingSettings = false; self.send("settings") }
                if self.pendingRefresh { self.pendingRefresh = false; self.send("refresh") }
                self.onChange?()
            }
            notification.addObserver(self, selector: #selector(engineChanged(_:)), name: Notification.Name(prefix + "readings"), object: nil)
            notification.addObserver(self, selector: #selector(refreshRequested(_:)), name: Notification.Name(prefix + "refreshUsage"), object: nil)
            notification.addObserver(self, selector: #selector(quitRequested(_:)), name: Notification.Name(prefix + "quitUsage"), object: nil)
            notification.addObserver(self, selector: #selector(settingsCommand(_:)), name: Notification.Name(prefix + "settingsCommand"), object: nil)
        }
        if terminationObservation == nil {
            terminationObservation = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
            ) { [weak self] note in
                guard let self, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.processIdentifier == self.running?.processIdentifier else { return }
                self.running = nil
                self.onChange?()
                self.scheduleRestart()
            }
        }
        launching = true
        launchStarted = ProcessInfo.processInfo.systemUptime
        lastHeartbeat = launchStarted
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.createsNewApplicationInstance = true
        configuration.arguments = ["--usage-managed", "--usage-parent-pid", String(ProcessInfo.processInfo.processIdentifier),
                                   enabled ? "--usage-notch-on" : "--usage-notch-off"]
        NSWorkspace.shared.openApplication(at: bundleURL, configuration: configuration) { [weak self] application, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.launching = false
                if self.terminating { application?.terminate(); return }
                self.running = application
                if application == nil { self.scheduleRestart() }
                self.onChange?()
            }
        }
    }

    private func startWatchdog() {
        guard watchdog == nil else { return }
        heartbeatObservation = notification.addObserver(
            forName: Notification.Name(prefix + "heartbeat"), object: nil, queue: .main
        ) { [weak self] note in
            guard let self, let pid = note.userInfo?["pid"] as? Int,
                  pid == Int(self.running?.processIdentifier ?? -1) else { return }
            self.lastHeartbeat = ProcessInfo.processInfo.systemUptime
        }
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkHelper() }
        }
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    /// A background helper can exit without a Workspace termination
    /// notification. Check its actual executable and heartbeat independently.
    private func checkHelper() {
        guard !terminating else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastWatchdogTick > 20 { lastHeartbeat = now; launchStarted = now }
        lastWatchdogTick = now
        if launching {
            if now - launchStarted < 30 { return }
            launching = false
        }
        if let app = running {
            let pid = app.processIdentifier
            var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            let executablePath = Bundle(url: bundleURL)?.executableURL?.path
            let exists = proc_pidpath(pid, &path, UInt32(path.count)) > 0
                && String(cString: path) == executablePath
            if exists, now - lastHeartbeat < 35 { return }
            if exists { app.forceTerminate() }
            running = nil
        }
        onChange?()
        scheduleRestart()
    }

    /// The overlay is a separate process and may exit during an update or
    /// after a crash. Retry with backoff while Usage remains open.
    private func scheduleRestart() {
        guard !terminating, restartWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.restartWork = nil
            guard !self.terminating, !self.isRunning else { return }
            self.start()
        }
        restartWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + restartDelay, execute: work)
        restartDelay = min(30, restartDelay * 2)
    }

    @objc private func engineChanged(_ message: Notification) {
        restartDelay = 2
        onChange?()
    }
    @objc private func refreshRequested(_ message: Notification) { onRefresh?() }
    @objc private func quitRequested(_ message: Notification) { onQuit?() }

    @objc private func settingsCommand(_ message: Notification) {
        guard let action = message.userInfo?["action"] as? String,
              let value = message.userInfo?["value"] as? String else { return }
        DispatchQueue.main.async { [weak self] in self?.onSettingsCommand?(action, value) }
    }

    func publishSettings(_ state: HostPreferencesState) {
        do { try HostPreferencesBridge.write(state) } catch { return }
        send("settingsState")
    }

    func stop() {
        terminating = true
        watchdog?.invalidate()
        watchdog = nil
        if let heartbeatObservation { notification.removeObserver(heartbeatObservation) }
        restartWork?.cancel()
        restartWork = nil
        if let terminationObservation {
            NSWorkspace.shared.notificationCenter.removeObserver(terminationObservation)
        }
        send("quit")
        running?.terminate()
        if let observation { notification.removeObserver(observation) }
        notification.removeObserver(self)
    }

    func openSettings() {
        if running?.isTerminated != false { pendingSettings = true; start() }
        else { send("settings") }
    }

    func refresh() {
        if running?.isTerminated != false { pendingRefresh = true; start() }
        else { send("refresh") }
    }

    private func send(_ command: String) {
        notification.postNotificationName(Notification.Name(prefix + command), object: nil,
                          userInfo: nil, options: .deliverImmediately)
    }

    func publish(_ profiles: [Profile]) {
        let readings = profiles.map { profile in
            let windows = (profile.snapshot?.windows ?? []).map {
                Reading.Window(id: $0.id, label: $0.title, usedFraction: $0.used / 100,
                               resetsAt: $0.reset, duration: $0.minutes.map { Double($0 * 60) }, detail: nil)
            }
            let amounts = (profile.snapshot?.amounts ?? []).enumerated().map { index, amount in
                Reading.Window(id: "amount-\(index)", label: amount.label, usedFraction: nil,
                               resetsAt: nil, duration: nil, detail: amount.displayValue)
            }
            return Reading(id: profile.id.uuidString, name: profile.label,
                    provider: profile.usesCodexCLI ? "openai" : profile.identity.account.type,
                    account: profile.identity.account.email, plan: profile.identity.account.planType,
                    windows: windows + amounts, stale: profile.snapshot == nil)
        }
        do {
            try FileManager.default.createDirectory(at: bridgeFolder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let url = bridgeFolder.appendingPathComponent("usage-readings.json")
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(readings)
            guard (try? Data(contentsOf: url)) != data else { return }
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            send("profiles")
        } catch { /* Existing Usage data remains available if the bridge cannot be written. */ }
    }

    /// Import the established notch labels once, matching unique identities
    /// rather than display order or the names being replaced.
    func existingNotchNames(for profiles: [Profile]) -> [UUID: String] {
        let imported = Set(defaults.stringArray(forKey: "notchNamesImported") ?? [])
        let accounts = readings
        func identity(_ value: String?) -> String? {
            guard let address = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  !address.isEmpty else { return nil }
            return address
        }
        var names: [UUID: String] = [:]
        for profile in profiles where profile.usesCodexCLI && !imported.contains(profile.id.uuidString) {
            guard let address = identity(profile.identity.account.email),
                  profiles.filter({ $0.usesCodexCLI && identity($0.identity.account.email) == address }).count == 1 else { continue }
            let matches = accounts.filter { $0.provider == "openai" && identity($0.account) == address }
            guard matches.count == 1, let name = matches.first?.name,
                  !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            names[profile.id] = name
        }
        return names
    }

    func markNotchNamesImported(_ ids: [UUID]) {
        let imported = Set(defaults.stringArray(forKey: "notchNamesImported") ?? [])
        defaults.set(imported.union(ids.map(\.uuidString)).sorted(), forKey: "notchNamesImported")
    }

    /// Project engine accounts into the existing menu/widget data format. A
    /// unique email match keeps the original Usage profile ID and credit
    /// details; unmatched engine accounts receive a stable local ID.
    func integratedAccounts(for configuration: Configuration) -> (profiles: [Profile], linked: [UUID])? {
        guard let accounts = loadReadings() else { return nil }
        var linked = Set(configuration.linkedProfileIDs ?? [])
        let old = configuration.integratedProfiles ?? []
        var result: [Profile] = []
        for reading in accounts {
            let address = reading.account?.lowercased()
            let candidates = configuration.profiles.filter {
                reading.provider == "openai" && $0.usesCodexCLI && address != nil &&
                $0.identity.account.email?.lowercased() == address
            }
            let matches = accounts.filter { $0.provider == reading.provider && address != nil && $0.account?.lowercased() == address }
            let legacy = candidates.count == 1 && matches.count == 1 ? candidates.first : nil
            if let legacy { linked.insert(legacy.id) }
            let id = legacy?.id ?? stableID(for: reading.id)
            let previous = old.first { $0.id == id }
            let nativeWindows = reading.windows.compactMap { item -> Window? in
                guard let fraction = item.usedFraction, fraction.isFinite else { return nil }
                let minutes = item.duration.map { Int(($0 / 60).rounded()) }
                let existing = ["primary", "secondary", "weekly", "weekly_all", "session"].contains(item.id)
                    ? legacy?.snapshot?.windows.first { $0.minutes == minutes && minutes != nil && $0.bucketID == "codex" }
                    : nil
                let bucket = reading.provider == "openai" ? "codex" : item.label
                return Window(id: existing?.id ?? "engine:\(item.id):\(item.label)",
                              bucket: existing?.bucket ?? bucket, slot: existing?.slot ?? item.label,
                              minutes: minutes, used: min(100, max(0, fraction * 100)), reset: item.resetsAt)
            }
            // Other native integrations remain accessible in the full
            // provider menu even when they publish counts rather than quotas.
            guard !nativeWindows.isEmpty || legacy != nil else { continue }
            let oldSnapshot = legacy?.snapshot
            // Retain the legacy detailed windows and credit/reset data while
            // replacing the linked account's actual quota readings.
            let retained = (oldSnapshot?.windows ?? []).filter { window in
                !nativeWindows.contains { $0.id == window.id || ($0.minutes == window.minutes && window.bucketID == "codex") }
            }
            let windows = nativeWindows + retained
            var profile = legacy ?? Profile(id: id, label: reading.name,
                identity: Identity(account: Account(type: reading.provider == "openai" ? "chatgpt" : reading.provider,
                    email: reading.account, planType: reading.plan, workspaceName: nil), workspaceID: nil))
            profile.label = reading.name
            profile.nativeProvider = reading.provider
            profile.nativeAccountID = reading.id
            profile.nativeStale = reading.stale
            let at = previous?.snapshot?.windows == windows
                ? previous?.snapshot?.at ?? Date()
                : Date()
            profile.snapshot = Snapshot(at: at, windows: windows, creditBalance: oldSnapshot?.creditBalance,
                unlimitedCredits: oldSnapshot?.unlimitedCredits, bankedResetCount: oldSnapshot?.bankedResetCount,
                bankedResetExpirations: oldSnapshot?.bankedResetExpirations, amounts: oldSnapshot?.amounts)
            result.append(profile)
        }
        return (result, linked.sorted { $0.uuidString < $1.uuidString })
    }

    private func stableID(for providerID: String) -> UUID {
        let bytes = Array(SHA256.hash(data: Data(("usage-engine:" + providerID).utf8)))
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    var readings: [Reading] { loadReadings() ?? [] }

    private func loadReadings() -> [Reading]? {
        let url = bridgeFolder.appendingPathComponent("notch-readings.json")
        guard let data = try? Data(contentsOf: url),
              let values = try? JSONDecoder().decode([Reading].self, from: data) else { return nil }
        return values
    }
}
