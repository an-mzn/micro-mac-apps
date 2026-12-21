import AppKit
import Combine
import SwiftUI

@MainActor
final class HostPreferencesModel: ObservableObject {
    @Published private(set) var state = HostPreferencesState()
    private var observer: NSObjectProtocol?

    init() {
        if let saved = HostPreferencesBridge.read() { state = saved }
        guard UsageHost.managed else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(HostPreferencesBridge.prefix + "settingsState"),
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                if let saved = HostPreferencesBridge.read() { self?.state = saved }
            }
        }
    }

    deinit {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
    }

    func send(_ action: String, value: String = "") {
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(HostPreferencesBridge.prefix + "settingsCommand"),
            object: nil, userInfo: ["action": action, "value": value], options: .deliverImmediately
        )
    }

    func flag(_ key: WritableKeyPath<HostPreferencesState, Bool>, action: String) -> Binding<Bool> {
        Binding(get: { self.state[keyPath: key] }, set: { value in
            self.state[keyPath: key] = value
            self.send(action, value: String(value))
        })
    }

    func text(_ key: WritableKeyPath<HostPreferencesState, String>, action: String) -> Binding<String> {
        Binding(get: { self.state[keyPath: key] }, set: { value in
            self.state[keyPath: key] = value
            self.send(action, value: value)
        })
    }

    var interval: Binding<Int> {
        Binding(get: { self.state.refreshMinutes }, set: { value in
            self.state.refreshMinutes = value
            self.send("refreshMinutes", value: String(value))
        })
    }

    func chooseExecutable() {
        let picker = NSOpenPanel()
        picker.message = "Select the Codex executable"
        picker.treatsFilePackagesAsDirectories = true
        if picker.runModal() == .OK, let url = picker.url {
            send("executable", value: url.path)
        }
    }
}

struct HostMenuPreferences: View {
    @ObservedObject var host: HostPreferencesModel
    var body: some View {
        Picker("Menu bar display", selection: host.text(\.menuSelection, action: "menuSelection")) {
            ForEach(host.state.menuOptions) { option in
                Text(option.title).tag(option.id)
            }
        }
        .pickerStyle(.menu)
        Toggle("Show logo in menu bar", isOn: host.flag(\.showsLogo, action: "showsLogo"))
        Toggle("Sort accounts automatically", isOn: host.flag(\.sortsAccounts, action: "sortsAccounts"))
        if host.state.sortsAccounts {
            Picker("Sort by", selection: host.text(\.sortOrder, action: "sortOrder")) {
                Text("Most available").tag("mostAvailable")
                Text("Next reset").tag("nextReset")
            }
            .pickerStyle(.menu)
        }
    }
}

struct HostGeneralPreferences: View {
    @ObservedObject var host: HostPreferencesModel
    var body: some View {
        Toggle("Show in menu bar", isOn: Binding(
            get: { host.state.menuBarVisible },
            set: { host.send("showsMenuBar", value: String($0)) }
        ))
        Text("Reopen Usage from Applications to change settings when the menu bar item is hidden.")
            .font(.caption)
            .foregroundStyle(.secondary)
        Toggle("Launch at login", isOn: host.flag(\.launchAtLogin, action: "launchAtLogin"))
        Picker("Background refresh", selection: host.interval) {
            ForEach([5, 10, 15, 30, 60, 120], id: \.self) { minutes in
                Text("\(minutes) minutes").tag(minutes)
            }
        }
        .pickerStyle(.menu)
        LabeledContent("Codex executable") {
            Text(host.state.executable.isEmpty ? "Automatic discovery" : host.state.executable)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.secondary)
        }
        HStack {
            Button("Choose executable…") { host.chooseExecutable() }
            if !host.state.executable.isEmpty {
                Button("Automatic discovery") { host.send("executable", value: "") }
            }
        }
        if let error = host.state.error {
            Text(error).font(.caption).foregroundStyle(.orange)
        }
    }
}

/// These are the existing Usage-only snapshot sources. Engine-connected
/// accounts continue to use the primary native Accounts rows above.
struct HostSavedAccountPreferences: View {
    @ObservedObject var host: HostPreferencesModel
    var body: some View {
        Section("Saved Usage sources") {
                ForEach(host.state.savedAccounts) { account in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(account.name)
                            Text(account.provider)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if account.isManual || account.canReauthenticate {
                            Button(account.isManual ? "Update…" : "Reconnect…") {
                                host.send("reauthenticateSaved", value: account.id.uuidString)
                            }
                        }
                        Button("Rename…") { host.send("renameSaved", value: account.id.uuidString) }
                        Button("Remove…") { host.send("removeSaved", value: account.id.uuidString) }
                    }
                }
                Menu("Import usage source…") {
                    Button("Claude status line snapshot") { host.send("addClaudeSnapshot") }
                    Button("Antigravity status line snapshot") { host.send("addAntigravitySnapshot") }
                    Button("Copilot billing snapshot") { host.send("addCopilotSnapshot") }
                    Button("DeepSeek billing snapshot") { host.send("addDeepSeekSnapshot") }
                    Button("Manual Grok reading") { host.send("addManualGrok") }
                }
            }
    }
}
