import AppIntents
#if !USAGE_WIDGET_EXTENSION
import AppKit
#endif

struct RefreshUsageIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh Usage"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    private enum RefreshError: Error {
        case appUnavailable
    }

    @MainActor
    func perform() async throws -> IntentResultContainer<Never, Never, Never, Never> {
        #if USAGE_WIDGET_EXTENSION
        throw RefreshError.appUnavailable
        #else
        guard let menu = NSApplication.shared.delegate as? UsageMenu else {
            throw RefreshError.appUnavailable
        }
        menu.refreshAll()
        return .result()
        #endif
    }
}
