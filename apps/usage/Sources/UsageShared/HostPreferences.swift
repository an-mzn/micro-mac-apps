import Foundation

/// The settings owned by the Usage menu/widget host, shown in the native
/// SwiftUI settings window of the bundled engine.
struct HostPreferencesState: Codable, Equatable {
    struct MenuOption: Codable, Equatable, Identifiable {
        let id: String
        let title: String
        let profile: UUID?
        let window: String?
        let week: String?
    }
    struct SavedAccount: Codable, Equatable, Identifiable {
        let id: UUID
        let name: String
        let provider: String
        let isManual: Bool
        let canReauthenticate: Bool
    }

    var notchEnabled = true
    var showsMenuBar: Bool? = nil
    var menuBarVisible: Bool { showsMenuBar ?? true }
    var launchAtLogin = false
    var refreshMinutes = 15
    var menuStyle = "usage"
    var menuSelection = "available"
    var menuOptions: [MenuOption] = []
    var showsLogo = true
    var sortsAccounts = true
    var sortOrder = "mostAvailable"
    var showsCountdown = true
    var executable = ""
    var savedAccounts: [SavedAccount] = []
    var error: String? = nil
}

enum HostPreferencesBridge {
    static let prefix = "com.an-mzn.usage.notch."
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Usage/Integration", isDirectory: true)
    }
    static var settingsFile: URL { folder.appendingPathComponent("host-settings.json") }

    static func read() -> HostPreferencesState? {
        guard let data = try? Data(contentsOf: settingsFile) else { return nil }
        return try? JSONDecoder().decode(HostPreferencesState.self, from: data)
    }

    static func write(_ state: HostPreferencesState) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(state)
        guard (try? Data(contentsOf: settingsFile)) != data else { return }
        try data.write(to: settingsFile, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: settingsFile.path)
    }
}
