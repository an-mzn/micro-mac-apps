import AppKit
import ServiceManagement
import UsageCore
import WidgetKit

final class UsageMenu: NSObject, NSApplicationDelegate, NSMenuDelegate, NSTextFieldDelegate, NSWindowDelegate {
    private static let expiringResetColor = NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 1, green: 0.49, blue: 0.45, alpha: 1)
        }
        return NSColor(srgbRed: 0.75, green: 0.19, blue: 0.16, alpha: 1)
    }
    private static let usageLabelToPercentageGap: CGFloat = 10

    private static let lightProviderLogos = providerLogos(tint: .black)
    private static let darkProviderLogos = providerLogos(tint: .white)

    private static func providerLogos(tint: NSColor) -> [String: NSImage] {
        var logos: [String: NSImage] = [:]
        for name in ["openai", "claude", "google", "grok", "copilot", "deepseek"] {
            logos[name] = providerLogo(named: name, tint: tint)
        }
        return logos
    }

    private static func providerLogo(named name: String, tint: NSColor) -> NSImage? {
        let source = Bundle.main.url(forResource: name, withExtension: "svg")
            .flatMap { NSImage(contentsOf: $0) }
        guard let image = source else { return nil }
        let size = NSSize(width: 14, height: 14)
        let raster = NSImage(size: size)
        raster.lockFocus()
        let bounds = NSRect(origin: .zero, size: size)
        image.draw(in: bounds)
        tint.setFill()
        bounds.fill(using: .sourceIn)
        raster.unlockFocus()
        return raster
    }

    private let appGroup = (Bundle.main.object(forInfoDictionaryKey: "UsageAppGroup") as? String)
        ?? "7FVL4J2UZ9.com.an-mzn.codex-usage"
    private lazy var storage = makeStorage()
    private var config = Configuration()
    private let notch = NotchIntegration()
    private var snapshotChecks: [UUID: Date] = [:]
    private var widgetReloadPending = false
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var menuIsOpen = false
    private var settingsWindow: NSWindow?
    private weak var settingsTabs: NSTabViewController?
    private weak var accountSettingsStack: NSStackView?
    private weak var accountSortControl: NSPopUpButton?
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .utility
        return queue
    }()
    private enum Work: Equatable { case refresh, login, remove }
    private struct Job {
        let work: Work
        let token = Cancellation()
        let status: String
    }
    private struct Failure {
        let text: String
        let count: Int
        let retry: Date
    }
    private struct WidgetAllowanceState: Equatable {
        let period: AllowancePeriod
        let remaining: Int
        let reset: Date?
    }
    private struct WidgetProfileState: Equatable {
        let id: UUID
        let label: String
        let allowances: [WidgetAllowanceState]
        let resetCount: Int?
        let googleQuotas: [Window]
        let amounts: [UsageAmount]
    }
    private var jobs: [UUID: Job] = [:]
    private var refreshBatch: Set<UUID> = []
    private var manualRefreshPending = false
    private var manualRefreshActive = false
    private var manualRefreshShowingSavedReadings = false
    private var manualRefreshToken: UUID?
    private var batchUpdated = false
    private var afterJob: [UUID: () -> Void] = [:]
    private var failures: [UUID: Failure] = [:]
    private var loginPanel: NSPanel?
    private var deviceCode: String?
    private weak var copyCodeButton: NSButton?
    private var loginID: UUID?
    private var timer: Timer?
    private var asleep = false
    private var quitPending = false
    private var grace = Date().addingTimeInterval(45)
    private var storageProblem = false
    private var loadFailed = false
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var powerObserver: NSObjectProtocol?
    private var interval: TimeInterval { Double(min(120, max(5, config.minutes))) * 60 }
    private var cli: URL? { Client.executable(override: config.binary) }
    private var orderedProfiles: [Profile] {
        guard config.automaticAccountSorting == true else { return config.profiles }
        let indexed = Array(config.profiles.enumerated())
        return indexed.sorted { left, right in
            let leftScore = accountSortValue(left.element)
            let rightScore = accountSortValue(right.element)
            if leftScore.primary != rightScore.primary { return leftScore.primary < rightScore.primary }
            if leftScore.secondary != rightScore.secondary { return leftScore.secondary < rightScore.secondary }
            return left.offset < right.offset
        }.map(\.element)
    }

    private func accountSortValue(_ profile: Profile) -> (primary: Double, secondary: Double) {
        // Purchased-credit balances are separate from the included rate-limit windows.
        let windows = profile.snapshot?.windows.filter { $0.minutes == 300 || $0.minutes == 10_080 } ?? []
        if config.accountSortOrder == "nextReset" {
            let nextReset = windows.compactMap(\.reset).filter { $0 > Date() }.min()?.timeIntervalSince1970 ?? .greatestFiniteMagnitude
            let remaining = windows.map(\.remaining).max() ?? -1
            return (nextReset, Double(100 - remaining))
        }
        let remaining = windows.map(\.remaining).max() ?? -1
        let nextReset = windows.compactMap(\.reset).filter { $0 > Date() }.min()?.timeIntervalSince1970 ?? .greatestFiniteMagnitude
        return (Double(100 - remaining), nextReset)
    }

    private var applicationSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    private func makeStorage() -> Storage {
        let support = applicationSupport.appendingPathComponent("Usage", isDirectory: true)
        if let shared = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) {
            do {
                try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                let values = try FileManager.default.attributesOfItem(atPath: shared.path)
                if values[.ownerAccountID] as? NSNumber == NSNumber(value: getuid()), access(shared.path, W_OK) == 0 {
                    return Storage(root: shared, homeRoot: support)
                }
            } catch { }
        }
        return Storage(root: support, homeRoot: support)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            try storage.migrateLocalStorage(from: applicationSupport.appendingPathComponent("Codex Usage", isDirectory: true))
            config = try storage.load()
        }
        catch { storageProblem = true; loadFailed = true }
        let widgetVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        let versionKey = "widgetTimelineBundleVersion"
        if let widgetVersion, UserDefaults.standard.string(forKey: versionKey) != widgetVersion {
            reloadUsageWidget()
            UserDefaults.standard.set(widgetVersion, forKey: versionKey)
        }
        item.button?.target = self
        item.button?.action = #selector(showUsageMenu(_:))
        menu.delegate = self
        updateIcon()
        let center = NSWorkspace.shared.notificationCenter
        sleepObserver = center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            asleep = true
            schedule()
            jobs.values.filter { $0.work == .refresh }.forEach { $0.token.cancel() }
        }
        wakeObserver = center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            asleep = false
            grace = Date().addingTimeInterval(60)
            schedule()
        }
        powerObserver = NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.updateIcon()
            self?.schedule()
        }
        notch.onChange = { [weak self] in
            self?.importNotchAccountNames()
            self?.refreshOpenMenuContents()
        }
        notch.onRefresh = { [weak self] in self?.refreshAll() }
        notch.onQuit = { NSApp.terminate(nil) }
        notch.publish(config.profiles)
        if notch.available && !UserDefaults.standard.bool(forKey: "notchLoginMigrated") {
            // The original notch was launched at login. The host owns login
            // registration after migration so there is one start entry.
            if UserDefaults(suiteName: "com.vinz.codenotch")?.bool(forKey: "launchAtLogin") == true,
               SMAppService.mainApp.status != .enabled {
                try? SMAppService.mainApp.register()
            }
            UserDefaults.standard.set(true, forKey: "notchLoginMigrated")
        }
        notch.start()
        schedule()
    }

    func applicationWillTerminate(_ notification: Notification) {
        notch.stop()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settings()
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "codex-usage" {
            switch url.host {
            case "refresh": refreshAll()
            case "settings":
                settings()
                if url.path == "/notch" { settingsTabs?.selectedTabViewItemIndex = 2 }
            default: break
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !jobs.isEmpty else { return .terminateNow }
        quitPending = true
        timer?.invalidate()
        afterJob.removeAll()
        jobs.values.forEach { $0.token.cancel() }
        return .terminateLater
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if storageProblem { info("Could not read or save profile settings", in: menu) }
        if cli == nil, config.profiles.contains(where: { $0.usesCodexCLI }) {
            info("Codex CLI unavailable · Select a binary in Settings", in: menu)
        }
        if config.profiles.isEmpty { info("No accounts connected", in: menu) }
        if hasNoUsageLeft { info("Cooked – no AI usage left", in: menu, color: .systemOrange) }
        for profile in orderedProfiles {
            menu.addItem(.separator())
            let manage = NSMenu()
            let header = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            let font = NSFont.menuFont(ofSize: 0)
            let title = NSTextField(labelWithString: profile.label)
            title.font = font
            title.textColor = .labelColor
            title.lineBreakMode = .byTruncatingTail
            let provider = profile.billingProvider?.rawValue ?? (profile.isGrok ? "grok" : (
                profile.antigravitySnapshotPath != nil ? "google" : (profile.claudeSnapshotPath == nil ? "openai" : "claude")
            ))
            let darkMode = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let logos = darkMode ? Self.darkProviderLogos : Self.lightProviderLogos
            let nameViews: [NSView] = {
                guard let logo = logos[provider] else { return [title] }
                let logoView = NSImageView(image: logo)
                logoView.imageScaling = .scaleProportionallyUpOrDown
                logoView.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    logoView.widthAnchor.constraint(equalToConstant: 14),
                    logoView.heightAnchor.constraint(equalToConstant: 14)
                ])
                return [logoView, title]
            }()
            let nameRow = NSStackView(views: nameViews)
            nameRow.orientation = .horizontal
            nameRow.alignment = .centerY
            nameRow.spacing = 8
            nameRow.translatesAutoresizingMaskIntoConstraints = false
            let creditsLabel = NSTextField(labelWithString: "")
            creditsLabel.font = font
            creditsLabel.textColor = .tertiaryLabelColor
            var resetLabel = NSTextField(labelWithString: "")
            resetLabel.font = font
            resetLabel.textColor = .tertiaryLabelColor
            var showsCredits = false
            let isManualRefreshLoading = manualRefreshActive && !manualRefreshShowingSavedReadings && refreshBatch.contains(profile.id)
            if isManualRefreshLoading {
                creditsLabel.stringValue = "Refreshing…"
                showsCredits = true
            } else if let snapshot = profile.snapshot, profile.usesCodexCLI {
                if let credits = accountCreditSummary(snapshot) {
                    creditsLabel.stringValue = "\(credits) •"
                    showsCredits = true
                }
                let now = Date()
                let expiration = snapshot.nextBankedResetExpiration(now: now)
                let expiresSoon = snapshot.nextBankedResetExpiringSoon(now: now) != nil
                var resetText = resetSummary(snapshot.bankedResetCount)
                if let expiration {
                    let hoursRemaining = max(0, Int(expiration.timeIntervalSince(now) / 3_600))
                    let days = hoursRemaining / 24
                    let hours = hoursRemaining % 24
                    let timeRemaining = days > 0 ? "\(days)d \(hours)h" : "\(hours)h"
                    resetText += " → " + timeRemaining
                }
                let resetColor = expiresSoon ? Self.expiringResetColor : NSColor.tertiaryLabelColor
                let resetFont = expiresSoon ? NSFont.systemFont(ofSize: font.pointSize, weight: .semibold) : font
                resetLabel = NSTextField(labelWithString: resetText)
                resetLabel.font = resetFont
                resetLabel.textColor = resetColor
            }
            let leadingInset: CGFloat = 17
            let maxNameWidth = orderedProfiles.map { account -> CGFloat in
                let label = NSTextField(labelWithString: account.label)
                label.font = font
                let accountProvider = account.billingProvider?.rawValue ?? (account.isGrok ? "grok" : (
                    account.antigravitySnapshotPath != nil ? "google" : (account.claudeSnapshotPath == nil ? "openai" : "claude")
                ))
                let logoWidth: CGFloat = logos[accountProvider] == nil ? 0 : 22
                return logoWidth + label.fittingSize.width
            }.max() ?? title.fittingSize.width
            let creditsColumnX = leadingInset + maxNameWidth + 6
            let headerHost = HighlightMenuRow(frame: NSRect(x: 0, y: 0, width: 440, height: 24))
            let disclosure = NSImageView(image: NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Opens account actions")!)
            disclosure.contentTintColor = .tertiaryLabelColor
            disclosure.imageScaling = .scaleProportionallyDown
            let resetHighlightColor = resetLabel.textColor
            headerHost.addSubview(nameRow)
            headerHost.addSubview(creditsLabel)
            headerHost.addSubview(resetLabel)
            headerHost.addSubview(disclosure)
            for view in [nameRow, creditsLabel, resetLabel, disclosure] { view.translatesAutoresizingMaskIntoConstraints = false }
            NSLayoutConstraint.activate([
                nameRow.leadingAnchor.constraint(equalTo: headerHost.leadingAnchor, constant: leadingInset),
                nameRow.centerYAnchor.constraint(equalTo: headerHost.centerYAnchor),
                nameRow.widthAnchor.constraint(equalToConstant: maxNameWidth),
                creditsLabel.leadingAnchor.constraint(equalTo: headerHost.leadingAnchor, constant: creditsColumnX),
                creditsLabel.centerYAnchor.constraint(equalTo: headerHost.centerYAnchor),
                resetLabel.leadingAnchor.constraint(equalTo: showsCredits ? creditsLabel.trailingAnchor : headerHost.leadingAnchor, constant: showsCredits ? 8 : creditsColumnX),
                resetLabel.trailingAnchor.constraint(lessThanOrEqualTo: disclosure.leadingAnchor, constant: -8),
                resetLabel.centerYAnchor.constraint(equalTo: headerHost.centerYAnchor),
                disclosure.trailingAnchor.constraint(equalTo: headerHost.trailingAnchor, constant: -20),
                disclosure.centerYAnchor.constraint(equalTo: headerHost.centerYAnchor),
                disclosure.widthAnchor.constraint(equalToConstant: 8),
                disclosure.heightAnchor.constraint(equalToConstant: 12)
            ])
            resetLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            resetLabel.lineBreakMode = .byTruncatingTail
            headerHost.onHighlight = { highlighted in
                creditsLabel.textColor = highlighted ? .labelColor : .tertiaryLabelColor
                resetLabel.textColor = highlighted ? .labelColor : resetHighlightColor
                disclosure.contentTintColor = highlighted ? .labelColor : .tertiaryLabelColor
            }
            header.view = headerHost
            header.submenu = manage
            menu.addItem(header)
            action("Rename…", #selector(rename(_:)), in: manage, id: profile.id)
            action("Account Details…", #selector(accountDetailsForMenu(_:)), in: manage, id: profile.id)
            if profile.isGrok {
                action("Update Grok Usage…", #selector(reauthenticate(_:)), in: manage, id: profile.id)
            } else if profile.usesCodexCLI {
                action("Reauthenticate…", #selector(reauthenticate(_:)), in: manage, id: profile.id)
            }
            action("Remove…", #selector(remove(_:)), in: manage, id: profile.id)
            if isManualRefreshLoading {
                info("Refreshing…", in: menu, color: .secondaryLabelColor)
            } else if let snapshot = profile.snapshot {
                if let amounts = snapshot.amounts {
                    for amount in amounts {
                        info("\(amount.label) · \(amount.displayValue)", in: menu)
                    }
                } else if snapshot.windows.isEmpty {
                    info("No allowance windows returned", in: menu)
                }
                for window in snapshot.windows { usageRow(window, in: menu) }
            }
            if let job = jobs[profile.id], job.work != .refresh {
                info(job.status, in: menu)
            } else if let failure = failures[profile.id] {
                info(failure.text, in: menu)
            }
            if isManualRefreshLoading {
                // Keep the title and account actions visible while temporarily hiding old values.
            } else if profile.isGrok, let snapshot = profile.snapshot {
                info("Manual reading · \(dateText(snapshot.at))", in: menu, color: .secondaryLabelColor)
            } else if profile.snapshot?.due(interval: interval) == true ||
                (profile.snapshot != nil && failures[profile.id] != nil) {
                info("Stale · Showing the last successful reading", in: menu)
            } else if profile.snapshot == nil && jobs[profile.id] == nil && failures[profile.id] == nil {
                info("Waiting for first reading", in: menu)
            }
        }
        if manualRefreshPending {
            info("Refresh queued…", in: menu, color: .secondaryLabelColor)
        } else if manualRefreshActive && manualRefreshShowingSavedReadings && !refreshBatch.isEmpty {
            info("Refresh taking longer · Showing saved readings", in: menu, color: .secondaryLabelColor)
        } else if !refreshBatch.isEmpty {
            info("Refreshing accounts…", in: menu, color: .secondaryLabelColor)
        }
        refreshRow(in: menu)
        if let loginID {
            action("Show Sign-In", #selector(showSignIn), in: menu)
            action("Cancel Sign-In", #selector(cancelSignIn), in: menu, id: loginID)
        }
        if notch.available {
            let integrations = NSMenu()
            for reading in notch.readings {
                let account = NSMenu()
                if let plan = reading.plan { info(plan, in: account, color: .secondaryLabelColor) }
                if reading.stale { info("Last available reading", in: account, color: .secondaryLabelColor) }
                for window in reading.windows {
                    let value = window.usedFraction.map { "\(Int(max(0, min(100, (1 - $0) * 100)).rounded()))% left" }
                        ?? window.detail ?? "Unavailable"
                    info("\(window.label) · \(value)", in: account)
                }
                if account.items.isEmpty { info("No reading available", in: account, color: .secondaryLabelColor) }
                let entry = NSMenuItem(title: reading.name, action: nil, keyEquivalent: "")
                entry.submenu = account
                integrations.addItem(entry)
            }
            if integrations.items.isEmpty { info("Waiting for readings", in: integrations, color: .secondaryLabelColor) }
            let entry = NSMenuItem(title: "Additional integrations", action: nil, keyEquivalent: "")
            entry.submenu = integrations
            menu.addItem(entry)
            let toggle = NSMenuItem(title: "Show notch", action: #selector(toggleNotch), keyEquivalent: "")
            toggle.target = self
            toggle.state = notch.enabled ? .on : .off
            menu.addItem(toggle)
            action("Notch & integrations settings…", #selector(openNotchSettings), in: menu)
        }
        action("Settings…", #selector(settings), in: menu, key: ",")
        action("Quit Usage", #selector(quit), in: menu, key: "q")
    }

    @objc private func showUsageMenu(_ button: NSStatusBarButton) {
        guard let window = button.window, let screen = window.screen else { return }
        let buttonFrame = window.convertToScreen(button.convert(button.bounds, to: nil))
        let gapBelowMenuBar: CGFloat = 1.5
        let anchor = NSPoint(x: buttonFrame.minX,
                             y: screen.visibleFrame.maxY - gapBelowMenuBar)
        button.highlight(true)
        defer { button.highlight(false) }
        menu.popUp(positioning: nil, at: anchor, in: nil)
    }

    func menuWillOpen(_ menu: NSMenu) {
        menuIsOpen = true
        DispatchQueue.main.async { [weak self] in self?.beginRefreshBatch(maxAge: 120) }
    }

    func menuDidClose(_ menu: NSMenu) { menuIsOpen = false }

    private func refreshOpenMenuContents() {
        guard menuIsOpen else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.menuIsOpen else { return }
            self.menuNeedsUpdate(self.menu)
            self.menu.update()
        }
    }

    private func usageRow(_ window: Window, in menu: NSMenu) {
        let title = NSTextField(labelWithString: shortWindowTitle(window))
        title.font = .menuFont(ofSize: 0)
        title.textColor = .labelColor
        title.lineBreakMode = .byTruncatingTail
        let usageTitleWidth = (orderedProfiles.flatMap { $0.snapshot?.windows ?? [] } + [window])
            .map { candidate -> CGFloat in
                let label = NSTextField(labelWithString: shortWindowTitle(candidate))
                label.font = .menuFont(ofSize: 0)
                return label.fittingSize.width
            }
            .max() ?? title.fittingSize.width
        title.setContentHuggingPriority(.required, for: .horizontal)
        let remaining = NSTextField(labelWithString: "\(window.remaining)% left")
        remaining.font = .menuFont(ofSize: 0)
        remaining.textColor = .labelColor
        let reset = NSTextField(labelWithString: window.reset.map(resetText) ?? "")
        reset.font = .menuFont(ofSize: 0)
        reset.textColor = .secondaryLabelColor
        reset.alignment = .right
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 24))
        host.addSubview(title)
        host.addSubview(remaining)
        host.addSubview(reset)
        for view in [title, remaining, reset] { view.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 17),
            title.centerYAnchor.constraint(equalTo: host.centerYAnchor),
            title.widthAnchor.constraint(equalToConstant: usageTitleWidth),
            remaining.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 17 + usageTitleWidth + Self.usageLabelToPercentageGap),
            remaining.centerYAnchor.constraint(equalTo: host.centerYAnchor),
            reset.leadingAnchor.constraint(greaterThanOrEqualTo: remaining.trailingAnchor, constant: 12),
            reset.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -20),
            reset.centerYAnchor.constraint(equalTo: host.centerYAnchor)
        ])
        let entry = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        entry.view = host
        menu.addItem(entry)
    }

    private func info(_ title: String, in menu: NSMenu, color: NSColor = .labelColor) {
        let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let label = NSTextField(labelWithString: title)
        label.font = .menuFont(ofSize: 0)
        label.textColor = color
        label.sizeToFit()
        let inset: CGFloat = 14
        let height = max(22, label.frame.height + 4)
        let row = NSView(frame: NSRect(x: 0, y: 0, width: label.frame.width + 2 * inset, height: height))
        label.setFrameOrigin(NSPoint(x: inset, y: (height - label.frame.height) / 2))
        row.addSubview(label)
        entry.view = row
        menu.addItem(entry)
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        for case let row as HighlightMenuRow in menu.items.compactMap(\.view) {
            row.highlighted = item?.view === row
        }
    }

    private func refreshRow(in menu: NSMenu) {
        menu.addItem(.separator())
        let isRefreshing = !refreshBatch.isEmpty || manualRefreshPending
        let title = NSButton(title: "Refresh All", target: self, action: #selector(refreshAll))
        title.isBordered = false
        title.alignment = .left
        title.isEnabled = !isRefreshing
        title.contentTintColor = isRefreshing ? .tertiaryLabelColor : .labelColor
        title.attributedTitle = NSAttributedString(string: "Refresh All", attributes: [
            .font: NSFont.menuFont(ofSize: 0),
            .foregroundColor: isRefreshing ? NSColor.tertiaryLabelColor : NSColor.labelColor
        ])
        let last = NSTextField(labelWithString: config.lastRefreshed.map { "Last refreshed \(dateText($0))" } ?? "Not refreshed yet")
        last.font = .menuFont(ofSize: 0)
        last.textColor = .tertiaryLabelColor
        last.alignment = .right
        let shortcut = NSTextField(labelWithString: "⌘R")
        shortcut.font = .menuFont(ofSize: 0)
        shortcut.textColor = .tertiaryLabelColor
        shortcut.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = HighlightMenuRow(frame: NSRect(x: 0, y: 0, width: 440, height: 28))
        row.addSubview(title)
        row.addSubview(last)
        row.addSubview(shortcut)
        row.onHighlight = { highlighted in
            guard !isRefreshing else { return }
            last.textColor = highlighted ? .labelColor : .tertiaryLabelColor
            shortcut.textColor = highlighted ? .labelColor : .tertiaryLabelColor
        }
        title.translatesAutoresizingMaskIntoConstraints = false
        last.translatesAutoresizingMaskIntoConstraints = false
        shortcut.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 16),
            title.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            last.leadingAnchor.constraint(greaterThanOrEqualTo: title.trailingAnchor, constant: 12),
            last.trailingAnchor.constraint(equalTo: shortcut.leadingAnchor, constant: -10),
            shortcut.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -20),
            shortcut.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            last.centerYAnchor.constraint(equalTo: row.centerYAnchor)
        ])
        let entry = NSMenuItem(title: "Refresh All", action: #selector(refreshAll), keyEquivalent: isRefreshing ? "" : "r")
        entry.target = self
        entry.isEnabled = !isRefreshing
        entry.view = row
        menu.addItem(entry)
    }

    private func action(_ title: String, _ selector: Selector, in menu: NSMenu, id: UUID? = nil, key: String = "") {
        let entry = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        entry.target = self
        entry.representedObject = id
        menu.addItem(entry)
    }

    private func shortWindowTitle(_ window: Window) -> String {
        if [40_320, 43_200, 44_640].contains(window.minutes ?? -1) {
            return window.bucketID == "codex" ? "Mnth" : "\(window.bucket) · Mnth"
        }
        if window.bucketID == "antigravity" { return window.bucket }
        let duration: String
        switch window.minutes {
        case 300: duration = "5h"
        case 10_080: duration = "Wk"
        default: return window.title
        }
        return window.bucketID == "codex" ? duration : "\(window.bucket) · \(duration)"
    }

    private func dateText(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    private func resetText(_ date: Date) -> String {
        guard config.resetDisplayTimeLeft == true else { return dateText(date) }
        let seconds = max(0, Int(date.timeIntervalSinceNow))
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        if hours >= 24 { return "\(hours / 24)d \(hours % 24)h" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(max(1, minutes))m"
    }

    private var hasNoUsageLeft: Bool {
        let balances = config.profiles.compactMap { profile -> Int? in
            let windows = profile.snapshot?.windows ?? []
            let primary = windows.filter { $0.bucketID == "codex" }
            let candidates = primary.isEmpty ? windows : primary
            let relevant = candidates.filter { $0.minutes == 300 || $0.minutes == 10_080 }
            return relevant.map(\.remaining).max()
        }
        return !balances.isEmpty && balances.allSatisfy { $0 == 0 }
    }

    private func resetSummary(_ count: Int?) -> String {
        guard let count, count >= 0 else { return "Resets unavailable" }
        return "\(count) reset\(count == 1 ? "" : "s")"
    }

    private func accountCreditSummary(_ snapshot: Snapshot) -> String? {
        if snapshot.unlimitedCredits == true { return "Unlimited credits" }
        guard let balance = snapshot.creditBalance,
              let decimal = Decimal(string: balance, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 2
        return "\(formatter.string(from: NSDecimalNumber(decimal: decimal)) ?? balance) \(decimal == 1 ? "credit" : "credits")"
    }

    private lazy var statusLogo: NSImage? = {
        let image = Bundle.main.url(forResource: "usage", withExtension: "svg")
            .flatMap { NSImage(contentsOf: $0) }
            ?? NSImage(systemSymbolName: "speedometer", accessibilityDescription: "Usage")
        image?.size = NSSize(width: 18, height: 18)
        image?.isTemplate = true
        return image
    }()

    private func updateIcon() {
        let mostAvailable = config.menuShowsMostAvailable == true ? config.mostAvailable : nil
        let profile = mostAvailable?.profile ?? config.profiles.first { $0.id == config.menuProfile }
        let windows = profile?.snapshot?.windows ?? []
        let showsBoth = config.menuWeeklyWindow != nil
        let window = mostAvailable?.window ?? windows.first { $0.id == config.menuWindow && (!showsBoth || $0.minutes == 300) }
        let week = windows.first { $0.id == config.menuWeeklyWindow && $0.minutes == 10_080 }
        var values = [window, week].compactMap { $0 }.map { "\($0.remaining)%" }
        if let mostAvailable { values.insert(mostAvailable.profile.label, at: 0) }
        let stale = profile.map { p in
            !p.isGrok && (p.snapshot?.due(interval: interval) == true || failures[p.id] != nil || (p.usesCodexCLI && cli == nil))
        } ?? false
        let logo = config.menuShowsLogo == false ? nil : statusLogo
        let text = values.joined(separator: " · ") + (stale && !values.isEmpty ? "*" : "")
        let title = text.isEmpty ? (logo == nil ? "Usage" : "") : (logo == nil ? text : " " + text)
        if let button = item.button {
            button.image = logo
            button.imagePosition = logo == nil ? .noImage : .imageLeading
            // Align the title with the surrounding menu bar text.
            button.attributedTitle = NSAttributedString(string: title, attributes: [
                .font: NSFont.menuBarFont(ofSize: 0),
                .baselineOffset: -1
            ])
        }
        var details = [window, week].compactMap { $0 }.map { "\($0.title) · \($0.remaining)% left" }
        if let mostAvailable { details.insert(mostAvailable.profile.label, at: 0) }
        item.button?.toolTip = nil
        item.button?.setAccessibilityLabel(details.isEmpty ? "Usage" :
            details.joined(separator: " | ") + (stale ? " · stale" : ""))
    }

    private func importNotchAccountNames() {
        guard !loadFailed else { return }
        let names = notch.existingNotchNames(for: config.profiles)
        guard !names.isEmpty else { return }
        var next = config
        for index in next.profiles.indices {
            let id = next.profiles[index].id
            if let name = names[id] { next.profiles[index].label = name }
        }
        do {
            if next != config { try commit(next) }
            notch.markNotchNamesImported(Array(names.keys))
        } catch {
            storageProblem = true
        }
    }

    private func commit(_ next: Configuration) throws {
        guard !loadFailed else { throw UsageError.rejected }
        let widgetDataChanged = config.lastRefreshed != next.lastRefreshed
            || widgetProfileStates(config) != widgetProfileStates(next)
        try storage.save(next)
        config = next
        notch.publish(config.profiles)
        storageProblem = false
        rebuildAccountSettingsPage()
        if widgetDataChanged {
            if refreshBatch.isEmpty && !widgetReloadPending {
                reloadUsageWidget()
            } else {
                widgetReloadPending = true
            }
        }
        updateIcon()
        refreshOpenMenuContents()
    }

    private func reloadUsageWidget() {
        WidgetCenter.shared.reloadTimelines(ofKind: "CodexUsageWidget")
    }

    private func widgetProfileStates(_ configuration: Configuration) -> [WidgetProfileState] {
        configuration.profiles.map { profile in
            let windows = profile.snapshot?.windows ?? []
            return WidgetProfileState(
                id: profile.id,
                label: profile.label,
                allowances: Window.widgetAllowances(in: windows).map { period, window in
                    WidgetAllowanceState(period: period, remaining: window.remaining, reset: window.reset)
                },
                resetCount: profile.snapshot?.bankedResetCount,
                googleQuotas: profile.antigravitySnapshotPath == nil ? [] : Array(windows.prefix(2)),
                amounts: Array((profile.snapshot?.amounts ?? []).prefix(2))
            )
        }
    }

    private func change(_ edit: (inout Configuration) -> Void) {
        do {
            var next = config
            edit(&next)
            try commit(next)
        } catch {
            storageProblem = true
            alert("Could not save settings", "Check access to the shared Usage storage.")
        }
        schedule()
    }

    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard refreshBatch.isEmpty, !asleep, !quitPending, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        let now = Date()
        let codexAvailable = cli != nil
        let next = config.profiles.compactMap { profile -> Date? in
            guard jobs[profile.id] == nil, !profile.isGrok, profile.localSnapshotPath != nil || codexAvailable else { return nil }
            if let failure = failures[profile.id] { return failure.retry == .distantFuture ? nil : failure.retry }
            if profile.localSnapshotPath != nil {
                return snapshotChecks[profile.id]?.addingTimeInterval(interval) ?? now
            }
            guard let snapshot = profile.snapshot else { return now }
            let resets = snapshot.windows.compactMap(\.reset).filter { $0 > snapshot.at }
            return min(resets.min() ?? .distantFuture, snapshot.at.addingTimeInterval(interval))
        }.min()
        guard let next else { return }
        let timer = Timer(fire: max(grace, next, now.addingTimeInterval(1)), interval: 0, repeats: false) { [weak self] _ in
            self?.automatic()
        }
        timer.tolerance = 30
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func automatic() {
        defer { updateIcon(); schedule() }
        guard !asleep, !quitPending, !ProcessInfo.processInfo.isLowPowerModeEnabled,
              Date() >= grace else { return }
        beginRefreshBatch()
    }

    private func start<T>(_ id: UUID, _ job: Job, perform: @escaping () throws -> T,
                          complete: @escaping (Result<T, Error>) -> Void) {
        precondition(jobs[id] == nil)
        jobs[id] = job
        queue.addOperation {
            let result = Result { try perform() }
            DispatchQueue.main.async {
                self.jobs.removeValue(forKey: id)
                self.finish(id, work: job.work, result, complete: complete)
            }
        }
        schedule()
    }

    private func finish<T>(_ id: UUID, work: Work, _ result: Result<T, Error>, complete: (Result<T, Error>) -> Void) {
        let next = afterJob.removeValue(forKey: id)
        var runQueuedManualRefresh = false
        if work != .refresh || (next == nil && !quitPending) { complete(result) }
        if work == .refresh, refreshBatch.remove(id) != nil, refreshBatch.isEmpty {
            if batchUpdated && !quitPending { change { $0.lastRefreshed = Date() } }
            if widgetReloadPending && !quitPending {
                reloadUsageWidget()
                widgetReloadPending = false
            }
            batchUpdated = false
            if manualRefreshActive {
                manualRefreshActive = false
                manualRefreshShowingSavedReadings = false
                manualRefreshToken = nil
            }
            runQueuedManualRefresh = manualRefreshPending
            manualRefreshPending = false
        }
        if !quitPending { next?() }
        if runQueuedManualRefresh && !quitPending {
            DispatchQueue.main.async { [weak self] in self?.beginRefreshBatch(manual: true) }
        }
        if quitPending && jobs.isEmpty { NSApp.reply(toApplicationShouldTerminate: true) }
        updateIcon()
        refreshOpenMenuContents()
        schedule()
    }

    private func refresh(_ id: UUID) {
        guard !quitPending, jobs[id] == nil, afterJob[id] == nil,
              let profile = config.profiles.first(where: { $0.id == id }) else { return }
        let binary = cli
        guard !profile.isGrok, profile.localSnapshotPath != nil || binary != nil else { return }
        let job = Job(work: .refresh, status: "Loading allowance…")
        let client = binary.map { Client(binary: $0, storage: storage) }
        if profile.localSnapshotPath != nil { snapshotChecks[id] = Date() }
        start(id, job, perform: {
            if let provider = profile.billingProvider, let path = profile.billingSnapshotPath {
                return (provider.identity, try provider.read(path: path))
            }
            if let path = profile.antigravitySnapshotPath {
                return (AntigravityStatus.identity, try AntigravityStatus.read(path: path))
            }
            if let path = profile.claudeSnapshotPath {
                return (ClaudeStatus.identity, try ClaudeStatus.read(path: path))
            }
            guard let client else { throw UsageError.cli }
            return try client.refresh(id, cancellation: job.token)
        }) { result in
            guard let index = self.config.profiles.firstIndex(where: { $0.id == id }) else { return }
            do {
                let (identity, snapshot) = try result.get()
                var next = self.config
                next.profiles[index].identity = identity
                next.profiles[index].snapshot = snapshot
                if next != self.config {
                    try self.commit(next)
                    self.batchUpdated = true
                }
                if self.manualRefreshActive { self.batchUpdated = true }
                self.failures.removeValue(forKey: id)
            } catch let error as UsageError where error == .cancelled {
                return
            } catch {
                let count = min(5, (self.failures[id]?.count ?? 0) + 1)
                let delay = min(7200, self.interval * pow(2, Double(count - 1)))
                self.failures[id] = Failure(text: error.localizedDescription, count: count,
                                            retry: (error as? UsageError) == .signIn ? .distantFuture : Date().addingTimeInterval(delay))
            }
        }
    }

    @objc func refreshAll() {
        notch.refresh()
        guard cli != nil || config.profiles.contains(where: { $0.localSnapshotPath != nil }) else {
            if !notch.available { alert("CLI unavailable", "Select a Codex executable in Settings.") }
            return
        }
        if !refreshBatch.isEmpty {
            guard !manualRefreshActive, !manualRefreshPending else { return }
            manualRefreshPending = true
            refreshOpenMenuContents()
            return
        }
        beginRefreshBatch(manual: true)
    }

    private func beginRefreshBatch(manual: Bool = false, maxAge: TimeInterval? = nil) {
        guard refreshBatch.isEmpty, !quitPending else { return }
        let now = Date()
        let accounts = config.profiles.filter { profile in
            guard !profile.isGrok, jobs[profile.id] == nil, afterJob[profile.id] == nil else { return false }
            guard profile.localSnapshotPath != nil || cli != nil else { return false }
            if manual { return true }
            if let failure = failures[profile.id] { return failure.retry <= now }
            if profile.localSnapshotPath != nil {
                return snapshotChecks[profile.id].map { now.timeIntervalSince($0) >= (maxAge ?? interval) } ?? true
            }
            return profile.snapshot?.due(interval: maxAge ?? interval, now: now) != false
        }
        guard !accounts.isEmpty else { return }
        refreshBatch = Set(accounts.map(\.id))
        batchUpdated = false
        if manual {
            manualRefreshActive = true
            manualRefreshShowingSavedReadings = false
            let token = UUID()
            manualRefreshToken = token
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, self.manualRefreshToken == token, self.manualRefreshActive else { return }
                self.manualRefreshShowingSavedReadings = true
                self.refreshOpenMenuContents()
            }
        }
        refreshOpenMenuContents()
        accounts.forEach { refresh($0.id) }
    }

    @objc private func addGrok() {
        guard let label = prompt("Add Grok Account", value: "Grok", button: "Continue") else { return }
        editGrok(label: label, existing: nil)
    }

    private func editGrok(label: String, existing: Profile?) {
        let dialog = NSAlert()
        dialog.messageText = "Update Grok Usage"
        dialog.informativeText = "Enter the weekly percentage used from Grok → Settings → Usage."
        let percentage = NSTextField(string: existing?.snapshot?.windows.first?.used.formatted() ?? "")
        percentage.placeholderString = "Percentage used (0–100)"
        percentage.setAccessibilityLabel("Weekly percentage used")
        let resetLabel = NSTextField(labelWithString: "Reset date and time (optional)")
        let reset = NSTextField(string: "")
        reset.placeholderString = "YYYY-MM-DD HH:mm"
        reset.setAccessibilityLabel("Reset date and time")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        if let date = existing?.snapshot?.windows.first?.reset {
            reset.stringValue = formatter.string(from: date)
        }
        let fields = NSStackView(views: [percentage, resetLabel, reset])
        fields.orientation = .vertical
        fields.alignment = .leading
        fields.spacing = 8
        fields.frame = NSRect(x: 0, y: 0, width: 300, height: 78)
        percentage.widthAnchor.constraint(equalToConstant: 280).isActive = true
        reset.widthAnchor.constraint(equalToConstant: 280).isActive = true
        dialog.accessoryView = fields
        dialog.addButton(withTitle: "Save")
        dialog.addButton(withTitle: "Cancel")
        dialog.window.initialFirstResponder = percentage
        NSApp.activate(ignoringOtherApps: true)
        guard dialog.runModal() == .alertFirstButtonReturn else { return }
        let resetText = reset.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let date = formatter.date(from: resetText)
        guard resetText.isEmpty || date.map(formatter.string(from:)) == resetText else {
            alert("Invalid reset time", "Enter the reset in local time as YYYY-MM-DD HH:mm.")
            return
        }
        let number = NumberFormatter()
        number.numberStyle = .decimal
        guard let used = number.number(from: percentage.stringValue)?.doubleValue,
              let profile = Profile.grok(id: existing?.id ?? UUID(), label: label,
                                         usedPercentage: used, reset: date) else {
            alert("Invalid usage percentage", "Enter a number from 0 to 100.")
            return
        }
        change {
            if let index = $0.profiles.firstIndex(where: { $0.id == profile.id }) {
                $0.profiles[index] = profile
            } else {
                $0.profiles.append(profile)
            }
            $0.lastRefreshed = profile.snapshot?.at
        }
    }

    @objc private func addClaude() { addSnapshotAccount(antigravity: false) }
    @objc private func addAntigravity() { addSnapshotAccount(antigravity: true) }
    @objc private func addCopilot() { addSnapshotAccount(antigravity: false, billing: .copilot) }
    @objc private func addDeepSeek() { addSnapshotAccount(antigravity: false, billing: .deepseek) }

    private func addSnapshotAccount(antigravity: Bool, billing: BillingStatus? = nil) {
        let provider = billing?.title ?? (antigravity ? "Antigravity" : "Claude Code")
        guard let label = prompt("Add \(provider) Account", value: provider, button: "Choose Snapshot…") else { return }
        let panel = NSOpenPanel()
        panel.message = "Choose the JSON snapshot for \(provider)."
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = url.standardizedFileURL.path
        guard !config.profiles.contains(where: { $0.localSnapshotPath == path }) else {
            alert("Snapshot already connected", "Choose a separate snapshot file for each account.")
            return
        }
        do {
            let profile: Profile
            if let billing {
                profile = Profile(id: UUID(), label: label, identity: billing.identity,
                                  snapshot: try billing.read(path: path), billingSnapshotPath: path)
            } else {
                let snapshot = try antigravity ? AntigravityStatus.read(path: path) : ClaudeStatus.read(path: path)
                profile = Profile(id: UUID(), label: label,
                                  identity: antigravity ? AntigravityStatus.identity : ClaudeStatus.identity,
                                  snapshot: snapshot, claudeSnapshotPath: antigravity ? nil : path,
                                  antigravitySnapshotPath: antigravity ? path : nil)
            }
            change { $0.profiles.append(profile) }
        } catch {
            alert("Could not read \(provider) limits", "Choose a valid snapshot generated for this provider.")
        }
    }

    @objc private func add() {
        guard loginID == nil else { return }
        if let label = prompt("Add Account", value: "", button: "Continue") {
            beginLogin(UUID(), label: label, existing: false)
        }
    }

    @objc private func rename(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        renameProfile(id)
    }

    @objc private func renameProfileButton(_ sender: NSButton) {
        guard let id = sender.cell?.representedObject as? UUID else { return }
        renameProfile(id)
    }

    private func renameProfile(_ id: UUID) {
        guard let profile = config.profiles.first(where: { $0.id == id }),
              let label = prompt("Rename Account", value: profile.label, button: "Rename") else { return }
        change { config in
            if let index = config.profiles.firstIndex(where: { $0.id == id }) {
                config.profiles[index].label = label
            }
        }
    }

    @objc private func reauthenticate(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        reauthenticateProfile(id)
    }

    @objc private func reauthenticateProfileButton(_ sender: NSButton) {
        guard let id = sender.cell?.representedObject as? UUID else { return }
        reauthenticateProfile(id)
    }

    private func reauthenticateProfile(_ id: UUID) {
        guard loginID == nil, jobs[id]?.work != .remove,
              let profile = config.profiles.first(where: { $0.id == id }) else { return }
        if profile.isGrok {
            editGrok(label: profile.label, existing: profile)
            return
        }
        guard profile.usesCodexCLI else { return }
        beginLogin(id, label: profile.label, existing: true)
    }

    private func beginLogin(_ id: UUID, label: String, existing: Bool) {
        guard loginID == nil, let cli else { alert("CLI unavailable", "Select a Codex executable in Settings."); return }
        guard !storageProblem else { alert("Profile settings unavailable", "Check access to Application Support."); return }
        loginID = id
        showLoginPanel("Starting device sign-in…")
        afterCurrentWork(id) {
            guard self.loginID == id else { return }
            let job = Job(work: .login, status: "Waiting for sign-in…")
            let client = Client(binary: cli, storage: self.storage)
            self.start(id, job, perform: {
                do {
                    return try client.signIn(id, cancellation: job.token) { challenge in
                        DispatchQueue.main.async {
                            guard self.loginID == id, !job.token.isCancelled else { return }
                            self.showLoginPanel("Choose the intended ChatGPT account and workspace in your browser. Enter this one-time code there.",
                                                challenge: challenge)
                        }
                    }
                } catch {
                    if !existing { try self.storage.remove(id) }
                    throw error
                }
            }) { result in
                self.endLogin()
                switch result {
                case .success(let identity):
                    do {
                        var next = self.config
                        if let index = next.profiles.firstIndex(where: { $0.id == id }) {
                            next.profiles[index].identity = identity
                            next.profiles[index].snapshot = nil
                        } else {
                            next.profiles.append(Profile(id: id, label: label, identity: identity))
                        }
                        try self.commit(next)
                        self.failures.removeValue(forKey: id)
                        self.beginRefreshBatch()
                    } catch {
                        self.storageProblem = true
                        if !existing {
                            self.queue.addOperation { try? self.storage.remove(id) }
                        }
                        if !self.quitPending { self.alert("Could not save account", error.localizedDescription) }
                    }
                case .failure(let error):
                    if !self.quitPending && (error as? UsageError) != .cancelled {
                        if existing {
                            self.failures[id] = Failure(text: error.localizedDescription, count: 0,
                                                        retry: Date().addingTimeInterval(self.interval))
                        }
                        self.alert("Sign-in failed", error.localizedDescription)
                    }
                }
            }
        }
    }

    private func afterCurrentWork(_ id: UUID, _ action: @escaping () -> Void) {
        if let job = jobs[id] {
            afterJob[id] = action
            job.token.cancel()
        } else {
            action()
        }
    }

    @objc private func showSignIn() {
        NSApp.activate(ignoringOtherApps: true)
        loginPanel?.makeKeyAndOrderFront(nil)
    }

    @objc private func cancelSignIn() {
        guard let id = loginID else { return }
        if jobs[id]?.work == .login {
            jobs[id]?.token.cancel()
            showLoginPanel("Cancelling sign-in…")
        } else {
            afterJob.removeValue(forKey: id)
            endLogin()
        }
    }

    @objc private func openVerification(_ sender: NSButton) {
        if let url = sender.identifier.map(\.rawValue).flatMap(URL.init(string:)) { NSWorkspace.shared.open(url) }
    }

    @objc private func copyDeviceCode() {
        guard let deviceCode else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if pasteboard.setString(deviceCode, forType: .string) {
            copyCodeButton?.title = "Copied"
        }
    }

    private func endLogin() {
        deviceCode = nil
        copyCodeButton = nil
        loginPanel?.orderOut(nil)
        loginPanel = nil
        loginID = nil
    }

    private func showLoginPanel(_ message: String, challenge: DeviceChallenge? = nil) {
        let panel = loginPanel ?? NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
                                         styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = "ChatGPT Sign-In"
        panel.hidesOnDeactivate = false
        deviceCode = challenge?.code
        copyCodeButton = nil
        let label = NSTextField(wrappingLabelWithString: message)
        let stack = NSStackView(views: [label])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        if let challenge {
            let code = NSButton(title: challenge.code, target: self, action: #selector(copyDeviceCode))
            code.isBordered = false
            code.font = .monospacedSystemFont(ofSize: 22, weight: .semibold)
            code.toolTip = "Click to copy the one-time code"
            code.setAccessibilityHelp("Copies the one-time code to the clipboard.")
            let copy = NSButton(title: "Copy", target: self, action: #selector(copyDeviceCode))
            copyCodeButton = copy
            let codeRow = NSStackView(views: [code, copy])
            codeRow.orientation = .horizontal
            codeRow.alignment = .centerY
            codeRow.spacing = 12
            stack.addArrangedSubview(codeRow)
            let browser = NSButton(title: "Open Verification Page", target: self, action: #selector(openVerification(_:)))
            browser.keyEquivalent = "\r"
            browser.identifier = NSUserInterfaceItemIdentifier(challenge.url.absoluteString)
            stack.addArrangedSubview(browser)
        }
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelSignIn))
        cancel.keyEquivalent = "\u{1b}"
        stack.addArrangedSubview(cancel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let view = NSView()
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 20)
        ])
        panel.contentView = view
        if loginPanel == nil { panel.center() }
        loginPanel = panel
        showSignIn()
    }

    @objc private func remove(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        removeProfile(id)
    }

    @objc private func removeProfileButton(_ sender: NSButton) {
        guard let id = sender.cell?.representedObject as? UUID else { return }
        removeProfile(id)
    }

    private func removeProfile(_ id: UUID) {
        guard id != loginID, jobs[id]?.work != .remove,
              let profile = config.profiles.first(where: { $0.id == id }) else { return }
        let dialog = NSAlert()
        dialog.messageText = "Are you sure you want to remove \(profile.label)?"
        dialog.informativeText = profile.usesCodexCLI
            ? "This deletes the tracker’s cached allowance and its private Codex sign-in."
            : "This removes the account from Usage. Your snapshot file stays on disk."
        dialog.addButton(withTitle: "Cancel")
        dialog.addButton(withTitle: "Remove").hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        guard dialog.runModal() == .alertSecondButtonReturn else { return }
        afterCurrentWork(id) {
            let job = Job(work: .remove, status: "Removing…")
            self.start(id, job, perform: { if profile.usesCodexCLI { try self.storage.remove(id) } }) { result in
                do {
                    try result.get()
                    var next = self.config
                    next.profiles.removeAll { $0.id == id }
                    if next.menuProfile == id {
                        next.menuProfile = nil
                        next.menuWindow = nil
                        next.menuWeeklyWindow = nil
                    }
                    try self.commit(next)
                    self.failures.removeValue(forKey: id)
                    self.snapshotChecks.removeValue(forKey: id)
                } catch {
                    if !self.quitPending { self.alert("Could not remove account", error.localizedDescription) }
                }
            }
        }
    }

    private func prompt(_ title: String, value: String, button: String) -> String? {
        let dialog = NSAlert()
        dialog.messageText = title
        dialog.informativeText = "Enter a label that identifies this account or workspace."
        let field = NSTextField(string: value)
        field.frame = NSRect(x: 0, y: 0, width: 300, height: 24)
        dialog.accessoryView = field
        dialog.addButton(withTitle: button)
        dialog.addButton(withTitle: "Cancel")
        dialog.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard dialog.runModal() == .alertFirstButtonReturn else { return nil }
        let label = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return label.isEmpty ? nil : String(label.prefix(80))
    }

    private func alert(_ title: String, _ message: String) {
        let dialog = NSAlert()
        dialog.messageText = title
        dialog.informativeText = message
        NSApp.activate(ignoringOtherApps: true)
        dialog.runModal()
    }

    private struct DisplayOption {
        let profile: UUID
        let window: String
        let week: String?
    }

    @objc private func settings() {
        if let settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            settingsWindow.makeKeyAndOrderFront(nil)
            return
        }
        let interval = NSPopUpButton()
        let choices = [5, 10, 15, 30, 60, 120]
        interval.addItems(withTitles: choices.map { "\($0) minutes" })
        interval.selectItem(at: choices.firstIndex(of: config.minutes) ?? 2)
        for (item, minutes) in zip(interval.itemArray, choices) { item.tag = minutes }
        interval.target = self
        interval.action = #selector(changeRefreshInterval(_:))
        interval.setAccessibilityLabel("Background refresh interval")
        let selection = NSPopUpButton()
        selection.setAccessibilityLabel("Menu bar allowance")
        selection.addItem(withTitle: "Icon only")
        selection.addItem(withTitle: "Most allowance available")
        selection.lastItem?.tag = 1
        selection.target = self
        selection.action = #selector(changeMenuDisplay(_:))
        let profileOptionsStart = selection.numberOfItems
        var options: [DisplayOption] = []
        func addOption(_ title: String, profile: UUID, window: String, week: String? = nil) {
            let option = DisplayOption(profile: profile, window: window, week: week)
            options.append(option)
            let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            entry.representedObject = option
            selection.menu?.addItem(entry)
        }
        for profile in orderedProfiles {
            let windows = profile.snapshot?.windows ?? []
            for window in windows where window.minutes == 300 {
                if let week = windows.first(where: { $0.minutes == 10_080 && $0.bucketID == window.bucketID }) {
                    let prefix = window.bucketID == "codex" ? profile.label : "\(profile.label) · \(window.bucket)"
                    addOption("\(prefix) · 5h + Wk", profile: profile.id, window: window.id, week: week.id)
                }
            }
            for window in windows {
                addOption("\(profile.label) · \(shortWindowTitle(window))", profile: profile.id, window: window.id)
            }
        }
        if config.menuShowsMostAvailable == true {
            selection.selectItem(at: 1)
        } else if let profileID = config.menuProfile, let windowID = config.menuWindow,
           let profile = config.profiles.first(where: { $0.id == profileID }) {
            if let index = options.firstIndex(where: {
                $0.profile == profileID && $0.window == windowID && $0.week == config.menuWeeklyWindow
            }) {
                selection.selectItem(at: index + profileOptionsStart)
            } else {
                addOption("\(profile.label) · Saved display (reading unavailable)",
                          profile: profileID, window: windowID, week: config.menuWeeklyWindow)
                selection.selectItem(at: selection.numberOfItems - 1)
            }
        }
        let showLogo = NSButton(checkboxWithTitle: "Show logo in menu bar", target: self,
                                action: #selector(changeMenuLogo(_:)))
        showLogo.state = config.menuShowsLogo == false ? .off : .on
        let launch = NSButton(checkboxWithTitle: "Launch at login", target: self, action: #selector(changeLaunchAtLogin(_:)))
        launch.state = launchAtLoginEnabled ? .on : .off
        let binary = NSTextField(string: config.binary ?? "")
        binary.placeholderString = "Automatic discovery"
        binary.delegate = self
        binary.setAccessibilityLabel("Codex executable path")
        let choose = NSButton(title: "Choose Executable…", target: self, action: #selector(chooseBinary(_:)))
        choose.cell?.representedObject = binary
        let resetDisplay = NSButton(checkboxWithTitle: "Show time until reset", target: self, action: #selector(changeResetDisplay(_:)))
        resetDisplay.state = config.resetDisplayTimeLeft == true ? .on : .off
        let autoSort = NSButton(checkboxWithTitle: "Sort accounts automatically", target: self, action: #selector(changeAccountSorting(_:)))
        autoSort.state = config.automaticAccountSorting == true ? .on : .off
        let sortOrder = NSPopUpButton()
        sortOrder.addItems(withTitles: ["Most available", "Next reset"])
        sortOrder.selectItem(at: config.accountSortOrder == "nextReset" ? 1 : 0)
        sortOrder.isEnabled = config.automaticAccountSorting == true
        sortOrder.target = self
        sortOrder.action = #selector(changeAccountSortOrder(_:))
        accountSortControl = sortOrder
        let general = settingsPage([
            fieldRow("Background refresh", interval),
            fieldRow("Menu bar display", selection),
            showLogo,
            autoSort,
            fieldRow("Sort by", sortOrder),
            resetDisplay,
            launch,
            NSTextField(labelWithString: "Codex executable"),
            binary,
            choose
        ])
        let accountsPage = accountSettingsPage()
        let generalItem = NSTabViewItem(viewController: pageController(title: "General", view: general))
        generalItem.label = "General"
        generalItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        let accountsItem = NSTabViewItem(viewController: pageController(title: "Accounts", view: accountsPage))
        accountsItem.label = "Accounts"
        accountsItem.image = NSImage(systemSymbolName: "person.2", accessibilityDescription: nil)
        let notchToggle = NSButton(checkboxWithTitle: "Show notch at screen edge", target: self,
                                   action: #selector(changeNotch(_:)))
        notchToggle.state = notch.enabled ? .on : .off
        notchToggle.isEnabled = notch.available
        let advanced = NSButton(title: "Notch & integrations settings…", target: self,
                                action: #selector(openNotchSettings))
        advanced.isEnabled = notch.available
        let credit = NSTextField(wrappingLabelWithString: "Referenced CodeNotch by Vinz")
        credit.textColor = .secondaryLabelColor
        let notchPage = settingsPage([notchToggle, advanced, credit])
        let notchItem = NSTabViewItem(viewController: pageController(title: "Notch", view: notchPage))
        notchItem.label = "Notch"
        notchItem.image = NSImage(systemSymbolName: "rectangle.righthalf.inset.filled", accessibilityDescription: nil)
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.addTabViewItem(generalItem)
        tabs.addTabViewItem(accountsItem)
        tabs.addTabViewItem(notchItem)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Usage"
        window.contentViewController = tabs
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self
        settingsWindow = window
        settingsTabs = tabs
        installApplicationMenu()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func changeNotch(_ sender: NSButton) {
        notch.enabled = sender.state == .on
        if notch.enabled { notch.start() }
    }

    @objc private func toggleNotch() {
        notch.enabled.toggle()
        if notch.enabled { notch.start() }
        refreshOpenMenuContents()
    }

    @objc private func openNotchSettings() { notch.openSettings() }

    private func installApplicationMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem(title: "Usage", action: nil, keyEquivalent: "")
        let appMenu = NSMenu(title: "Usage")
        let quitItem = NSMenuItem(title: "Quit Usage", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)
        NSApp.mainMenu = mainMenu
    }

    private func fieldRow(_ title: String, _ control: NSView) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.setContentHuggingPriority(.required, for: .horizontal)
        let row = NSStackView(views: [label, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 14
        return row
    }

    private func settingsPage(_ views: [NSView]) -> NSView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -24)
        ])
        return container
    }

    private func pageController(title: String, view: NSView) -> NSViewController {
        let controller = NSViewController()
        controller.title = title
        controller.view = view
        return controller
    }

    private func accountSettingsPage() -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        accountSettingsStack = stack
        fillAccountSettings(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -24)
        ])
        return container
    }

    private func rebuildAccountSettingsPage() {
        guard let stack = accountSettingsStack else { return }
        stack.arrangedSubviews.forEach { view in stack.removeArrangedSubview(view); view.removeFromSuperview() }
        fillAccountSettings(stack)
    }

    private func fillAccountSettings(_ stack: NSStackView) {
        let intro = NSTextField(labelWithString: "Manage connected AI accounts and usage snapshots.")
        intro.textColor = .secondaryLabelColor
        let refresh = NSButton(title: "Refresh All", target: self, action: #selector(refreshAll))
        refresh.keyEquivalent = "r"
        let addAccount = NSButton(title: "Add Codex Account…", target: self, action: #selector(add))
        let details = NSButton(title: "Account Details…", target: self, action: #selector(accountDetails))
        details.isEnabled = !config.profiles.isEmpty
        let rows: [NSView] = orderedProfiles.map { profile in
            let name = NSTextField(labelWithString: profile.label)
            name.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
            let identity = NSTextField(labelWithString: profile.identity.context.isEmpty ? "Account details unavailable" : profile.identity.context)
            identity.textColor = .secondaryLabelColor
            identity.lineBreakMode = .byTruncatingTail
            let column = NSStackView(views: [name, identity])
            column.orientation = .vertical
            column.alignment = .leading
            column.spacing = 3
            var accountActions: [NSView] = [
                profileButton("Rename…", selector: #selector(renameProfileButton(_:)), id: profile.id),
                profileButton("Details…", selector: #selector(accountDetailsForButton(_:)), id: profile.id),
                profileButton("Remove…", selector: #selector(removeProfileButton(_:)), id: profile.id)
            ]
            if profile.isGrok {
                accountActions.insert(profileButton("Update Grok Usage…", selector: #selector(reauthenticateProfileButton(_:)), id: profile.id), at: 2)
            } else if profile.usesCodexCLI {
                accountActions.insert(profileButton("Reauthenticate…", selector: #selector(reauthenticateProfileButton(_:)), id: profile.id), at: 2)
            }
            let actions = NSStackView(views: accountActions)
            actions.orientation = .horizontal
            actions.alignment = .centerY
            actions.spacing = 8
            let details = NSStackView(views: [column, actions])
            details.orientation = .vertical
            details.alignment = .leading
            details.spacing = 8
            let row = AccountDropRow(profileID: profile.id) { [weak self] source, destination in
                self?.moveProfile(source, to: destination)
            }
            let handle = AccountDragHandle(profileID: profile.id, row: row)
            handle.isHidden = config.automaticAccountSorting == true
            let content = NSStackView(views: [handle, details])
            content.orientation = .horizontal
            content.alignment = .centerY
            content.spacing = 10
            content.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(content)
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: row.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: row.trailingAnchor),
                content.topAnchor.constraint(equalTo: row.topAnchor),
                content.bottomAnchor.constraint(equalTo: row.bottomAnchor)
            ])
            return row
        }
        let addClaudeAccount = NSButton(title: "Add Claude Account…", target: self, action: #selector(addClaude))
        let addGoogleAccount = NSButton(title: "Add Antigravity Account…", target: self, action: #selector(addAntigravity))
        let addGrokAccount = NSButton(title: "Add Grok Account…", target: self, action: #selector(addGrok))
        let addCopilotAccount = NSButton(title: "Add Copilot Account…", target: self, action: #selector(addCopilot))
        let addDeepSeekAccount = NSButton(title: "Add DeepSeek Account…", target: self, action: #selector(addDeepSeek))
        let addAccounts = AccountButtonFlow([
            addAccount, addClaudeAccount, addGoogleAccount, addGrokAccount, addCopilotAccount, addDeepSeekAccount
        ])
        addAccounts.translatesAutoresizingMaskIntoConstraints = false
        var content: [NSView] = [intro, refresh, addAccounts, details]
        if !rows.isEmpty {
            let divider = NSBox()
            divider.boxType = .separator
            content.append(divider)
            content.append(contentsOf: rows)
        } else {
            let empty = NSTextField(labelWithString: "No accounts connected yet.")
            empty.textColor = .secondaryLabelColor
            content.append(empty)
        }
        content.forEach { stack.addArrangedSubview($0) }
        addAccounts.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    private func moveProfile(_ source: UUID, to destination: UUID) {
        guard config.automaticAccountSorting != true else { return }
        guard let sourceIndex = config.profiles.firstIndex(where: { $0.id == source }),
              let destinationIndex = config.profiles.firstIndex(where: { $0.id == destination }),
              sourceIndex != destinationIndex else { return }
        change { profiles in
            let moving = profiles.profiles.remove(at: sourceIndex)
            let adjustedDestination = destinationIndex > sourceIndex ? destinationIndex - 1 : destinationIndex
            profiles.profiles.insert(moving, at: adjustedDestination)
        }
    }

    @objc private func changeResetDisplay(_ sender: NSButton) {
        change { $0.resetDisplayTimeLeft = sender.state == .on }
    }

    @objc private func changeAccountSorting(_ sender: NSButton) {
        let enabled = sender.state == .on
        change { $0.automaticAccountSorting = enabled }
        accountSortControl?.isEnabled = enabled
    }

    @objc private func changeAccountSortOrder(_ sender: NSPopUpButton) {
        change { $0.accountSortOrder = sender.indexOfSelectedItem == 1 ? "nextReset" : "mostAvailable" }
    }

    private func profileButton(_ title: String, selector: Selector, id: UUID) -> NSButton {
        let button = NSButton(title: title, target: self, action: selector)
        button.cell?.representedObject = id
        return button
    }

    @objc private func changeRefreshInterval(_ sender: NSPopUpButton) {
        guard let minutes = sender.selectedItem?.tag else { return }
        change { $0.minutes = minutes }
        sender.selectItem(withTag: config.minutes)
    }

    @objc private func changeMenuDisplay(_ sender: NSPopUpButton) {
        let option = sender.selectedItem?.representedObject as? DisplayOption
        change {
            $0.menuProfile = option?.profile
            $0.menuWindow = option?.window
            $0.menuWeeklyWindow = option?.week
            $0.menuShowsMostAvailable = sender.selectedItem?.tag == 1
        }
    }

    @objc private func changeMenuLogo(_ sender: NSButton) {
        change { $0.menuShowsLogo = sender.state == .on }
        sender.state = config.menuShowsLogo == false ? .off : .on
    }

    private var launchAtLoginEnabled: Bool {
        let status = SMAppService.mainApp.status
        return status == .enabled || status == .requiresApproval
    }

    @objc private func changeLaunchAtLogin(_ sender: NSButton) {
        let wantsOn = sender.state == .on
        do {
            if wantsOn { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            if wantsOn && SMAppService.mainApp.status == .requiresApproval {
                alert("Launch at login needs approval", "Enable Usage in System Settings under General → Login Items.")
            }
        } catch {
            alert("Could not change launch at login", error.localizedDescription)
        }
        sender.state = launchAtLoginEnabled ? .on : .off
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        updateBinary(field)
    }

    private func updateBinary(_ field: NSTextField) {
        let path = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let valid = path.isEmpty || Client.executable(override: path) != nil
        let warning = valid ? nil : "Choose an absolute path to an executable Codex binary."
        field.textColor = valid ? .labelColor : .systemRed
        field.toolTip = warning
        field.setAccessibilityHelp(warning)
        guard valid else { return }
        let binary = path.isEmpty ? nil : path
        if binary != config.binary { change { $0.binary = binary } }
    }

    @objc private func accountDetails() {
        let details = config.profiles.map { accountDetailText($0) }
        alert("Account Details", details.joined(separator: "\n\n"))
    }

    @objc private func accountDetailsForMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        showAccountDetails(id)
    }

    @objc private func accountDetailsForButton(_ sender: NSButton) {
        guard let id = sender.cell?.representedObject as? UUID else { return }
        showAccountDetails(id)
    }

    private func showAccountDetails(_ id: UUID) {
        guard let profile = config.profiles.first(where: { $0.id == id }) else { return }
        alert("Account Details", accountDetailText(profile))
    }

    private func accountDetailText(_ profile: Profile) -> String {
        let context = profile.identity.context
        return context.isEmpty ? profile.label : "\(profile.label)\n\(context)"
    }

    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === settingsWindow {
            settingsWindow = nil
            settingsTabs = nil
        }
    }

    @objc private func chooseBinary(_ sender: NSButton) {
        guard let field = sender.cell?.representedObject as? NSTextField else { return }
        let picker = NSOpenPanel()
        picker.message = "Select the Codex executable"
        picker.treatsFilePackagesAsDirectories = true
        if picker.runModal() == .OK, let url = picker.url {
            field.stringValue = url.path
            updateBinary(field)
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

private extension NSPasteboard.PasteboardType {
    static let usageAccountID = NSPasteboard.PasteboardType("com.an-mzn.usage.account-id")
}

private final class AccountDragHandle: NSView, NSDraggingSource {
    private let profileID: UUID
    private weak var row: AccountDropRow?
    private let glyph = NSImageView()

    init(profileID: UUID, row: AccountDropRow) {
        self.profileID = profileID
        self.row = row
        super.init(frame: .zero)
        let image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: "Reorder account")
        glyph.image = image
        glyph.contentTintColor = .secondaryLabelColor
        glyph.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glyph)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 24),
            heightAnchor.constraint(equalToConstant: 34),
            glyph.centerXAnchor.constraint(equalTo: centerXAnchor),
            glyph.centerYAnchor.constraint(equalTo: centerYAnchor),
            glyph.widthAnchor.constraint(equalToConstant: 14),
            glyph.heightAnchor.constraint(equalToConstant: 14)
        ])
        toolTip = "Drag to reorder account"
        setAccessibilityLabel("Drag to reorder account")
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { nil }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDragged(with event: NSEvent) {
        let item = NSPasteboardItem()
        item.setString(profileID.uuidString, forType: .usageAccountID)
        let draggingItem = NSDraggingItem(pasteboardWriter: item)
        let image: NSImage
        let frame: NSRect
        if let row, let bitmap = row.bitmapImageRepForCachingDisplay(in: row.bounds) {
            row.cacheDisplay(in: row.bounds, to: bitmap)
            image = NSImage(size: row.bounds.size)
            image.addRepresentation(bitmap)
            frame = row.convert(row.bounds, to: self)
        } else {
            image = glyph.image ?? NSImage(size: NSSize(width: 14, height: 14))
            frame = bounds
        }
        draggingItem.setDraggingFrame(frame, contents: image)
        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .move }
}

private final class AccountDropRow: NSView {
    private let profileID: UUID
    private let reorder: (UUID, UUID) -> Void

    init(profileID: UUID, reorder: @escaping (UUID, UUID) -> Void) {
        self.profileID = profileID
        self.reorder = reorder
        super.init(frame: .zero)
        registerForDraggedTypes([.usageAccountID])
    }

    required init?(coder: NSCoder) { nil }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.string(forType: .usageAccountID).flatMap(UUID.init(uuidString:)) != profileID else { return [] }
        return .move
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { draggingEntered(sender) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let value = sender.draggingPasteboard.string(forType: .usageAccountID),
              let source = UUID(uuidString: value), source != profileID else { return false }
        reorder(source, profileID)
        return true
    }
}

private final class HighlightMenuRow: NSView {
    var onHighlight: ((Bool) -> Void)?
    var highlighted = false {
        didSet {
            guard oldValue != highlighted else { return }
            needsDisplay = true
            onHighlight?(highlighted)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard highlighted else { return }
        NSColor.labelColor.withAlphaComponent(0.42).setFill()
        let highlight = NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 2),
                                     xRadius: 6, yRadius: 6)
        highlight.fill()
    }
}


private final class AccountButtonFlow: NSView {
    private let buttons: [NSButton]
    private let spacing: CGFloat = 8
    private var lastLayoutWidth: CGFloat = 0

    init(_ buttons: [NSButton]) {
        self.buttons = buttons
        super.init(frame: .zero)
        buttons.forEach { addSubview($0) }
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric,
               height: arrange(width: bounds.width > 0 ? bounds.width : 452, place: false))
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        guard width > 0 else { return }
        _ = arrange(width: width, place: true)
        if width != lastLayoutWidth {
            lastLayoutWidth = width
            invalidateIntrinsicContentSize()
        }
    }

    private func arrange(width: CGFloat, place: Bool) -> CGFloat {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for button in buttons {
            let size = button.intrinsicContentSize
            let buttonWidth = min(ceil(size.width), width)
            if x > 0, x + buttonWidth > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            if place {
                button.frame = NSRect(x: x, y: y, width: buttonWidth, height: size.height)
            }
            x += buttonWidth + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return y + rowHeight
    }
}
