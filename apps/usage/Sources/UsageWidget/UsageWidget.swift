import AppKit
import SwiftUI
import WidgetKit
import UsageCore

private let appGroup = (Bundle.main.object(forInfoDictionaryKey: "UsageAppGroup") as? String)
    ?? "7FVL4J2UZ9.com.an-mzn.codex-usage"

private struct Allowance: Identifiable {
    let id: String
    let title: String
    let remaining: Int
    let reset: Date?
    var period: AllowancePeriod? = nil
}

private extension AllowancePeriod {
    var title: String {
        switch self {
        case .fiveHour: return "5 hours"
        case .weekly: return "Weekly"
        case .monthly: return "Monthly"
        }
    }

    var compactTitle: String {
        switch self {
        case .fiveHour: return "5h"
        case .weekly: return "Wk"
        case .monthly: return "Mo"
        }
    }
}

private struct AccountReading: Identifiable {
    let id: UUID
    let label: String
    let isClaude: Bool
    let isGrok: Bool
    let billingProvider: BillingStatus?
    let amounts: [UsageAmount]
    let isAntigravity: Bool
    let quotas: [Allowance]
    let allowances: [Allowance]
    let resetCount: Int?

    init(profile: Profile) {
        id = profile.id
        label = profile.label
        isClaude = profile.claudeSnapshotPath != nil
        isGrok = profile.isGrok
        billingProvider = profile.billingProvider
        amounts = Array((profile.snapshot?.amounts ?? []).prefix(2))
        isAntigravity = profile.antigravitySnapshotPath != nil
        resetCount = profile.snapshot?.bankedResetCount
        let windows = profile.snapshot?.windows ?? []
        quotas = isAntigravity ? windows.prefix(2).map {
            Allowance(id: $0.id, title: $0.bucket, remaining: $0.remaining, reset: $0.reset)
        } : []
        allowances = Window.widgetAllowances(in: windows).map { period, window in
            Allowance(id: window.id, title: period.title, remaining: window.remaining, reset: window.reset, period: period)
        }
    }

    init(id: UUID, label: String, allowances: [Allowance]) {
        self.id = id
        self.label = label
        self.isClaude = false
        self.isGrok = false
        self.billingProvider = nil
        self.amounts = []
        self.isAntigravity = false
        self.quotas = []
        self.allowances = allowances
        self.resetCount = nil
    }
}

private struct UsageEntry: TimelineEntry {
    let date: Date
    let accounts: [AccountReading]
    let refreshed: Date?
    let status: String?
}

private enum ResetCountdown {
    static let day: TimeInterval = 86_400

    static func step(for seconds: TimeInterval) -> TimeInterval {
        seconds > day ? day / 10 : 1800
    }

    static func roundedUnits(_ seconds: TimeInterval) -> Int {
        Int(ceil(max(0, seconds) / step(for: seconds) - 0.5))
    }

    static func nextChange(reset: Date, after date: Date) -> Date? {
        let seconds = reset.timeIntervalSince(date)
        let units = roundedUnits(seconds)
        guard units > 0 else { return nil }
        let boundary = (Double(units) - 0.5) * step(for: seconds)
        return reset.addingTimeInterval(-(seconds > day ? max(day, boundary) : boundary))
    }
}

private struct UsageProvider: TimelineProvider {
    func placeholder(in context: Context) -> UsageEntry {
        UsageEntry(date: .now, accounts: [AccountReading(id: UUID(), label: "Personal",
            allowances: [
                Allowance(id: "5h", title: "5 hours", remaining: 78, reset: nil, period: .fiveHour),
                Allowance(id: "week", title: "Weekly", remaining: 64, reset: nil, period: .weekly)
            ])], refreshed: .now, status: nil)
    }
    func getSnapshot(in context: Context, completion: @escaping (UsageEntry) -> Void) { completion(read()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<UsageEntry>) -> Void) {
        let entry = read()
        let horizon = entry.date.addingTimeInterval(3600)
        var dates = Set<Date>()
        for account in entry.accounts.prefix(3) {
            for reset in (account.allowances + account.quotas).compactMap(\.reset) {
                var date = entry.date
                while let boundary = ResetCountdown.nextChange(reset: reset, after: date), boundary > date {
                    guard boundary < horizon else { break }
                    dates.insert(boundary)
                    date = boundary
                }
            }
        }
        let updates = dates.sorted().map {
            UsageEntry(date: $0, accounts: entry.accounts, refreshed: entry.refreshed, status: entry.status)
        }
        completion(Timeline(entries: [entry] + updates, policy: .after(horizon)))
    }
    private func read() -> UsageEntry {
        guard let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else {
            return UsageEntry(date: .now, accounts: [], refreshed: nil, status: "Shared account storage is unavailable")
        }
        do {
            let config = try Storage(root: root).load()
            let accounts = config.profiles.map(AccountReading.init(profile:))
            return UsageEntry(date: .now, accounts: accounts, refreshed: config.lastRefreshed,
                              status: accounts.isEmpty ? "Add an account in Usage" : nil)
        } catch { return UsageEntry(date: .now, accounts: [], refreshed: nil, status: "Could not read allowance") }
    }
}

struct UsageWidget: Widget {
    let kind = "CodexUsageWidget"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: UsageProvider()) { entry in
            UsageWidgetView(entry: entry).containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Usage")
        .description("See your remaining usage across reported reset windows.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct UsageWidgetView: View {
    private static let logo = Bundle.main.url(forResource: "usage", withExtension: "svg")
        .flatMap { NSImage(contentsOf: $0) }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetFamily) private var family
    let entry: UsageEntry
    var body: some View {
        Group {
            switch family {
            case .systemSmall: small
            case .systemMedium: medium
            default: large
            }
        }
            .fontDesign(.rounded).foregroundStyle(.primary)
    }
    private var small: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if let account = entry.accounts.first, account.billingProvider != nil {
                VStack(alignment: .leading, spacing: 6) {
                    accountName(account, size: 13)
                    billingSummary(account)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else if let account = entry.accounts.first, account.isAntigravity {
                VStack(alignment: .leading, spacing: 6) {
                    accountName(account, size: 13)
                    quotaSummary(account)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else if let account = entry.accounts.first {
                HStack(alignment: .center, spacing: 8) {
                    SplitAllowanceRing(allowances: account.allowances, size: 38)
                    VStack(alignment: .leading, spacing: 4) {
                        accountName(account, size: 13)
                        compactAllowances(account)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: .infinity, alignment: .center)
            } else {
                Spacer(minLength: 0)
                Text(entry.status ?? "No usage available").font(.caption).foregroundStyle(Color.primary.opacity(0.9))
                Spacer(minLength: 0)
            }
        }.padding(.horizontal, 8).padding(.vertical, 16)
    }
    private var medium: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            if !entry.accounts.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(Array(entry.accounts.prefix(3))) { account in
                        VStack(alignment: .leading, spacing: 5) {
                            accountName(account, size: 12)
                            if account.billingProvider != nil {
                                billingSummary(account)
                            } else if account.isAntigravity {
                                quotaSummary(account)
                            } else {
                                HStack(spacing: 5) {
                                    SplitAllowanceRing(allowances: account.allowances, size: 26)
                                    VStack(alignment: .leading, spacing: 2) {
                                        compactAllowances(account)
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
                Spacer(minLength: 0)
                footer
            } else {
                Spacer(minLength: 0)
                Text(entry.status ?? "No usage available").font(.caption).foregroundStyle(Color.primary.opacity(0.9))
                Spacer(minLength: 0)
            }
        }.padding(.horizontal, 12).padding(.vertical, 15)
    }
    private var large: some View {
        VStack(alignment: .leading, spacing: 7) {
            header
            if !entry.accounts.isEmpty {
                VStack(spacing: 3) {
                    ForEach(Array(entry.accounts.prefix(3))) { account in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                accountName(account, size: 13)
                                if let count = account.resetCount, count >= 0 {
                                    Text(count == 1 ? "1 reset" : "\(count) resets")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1).minimumScaleFactor(0.75)
                                }
                            }
                            .frame(width: 58, alignment: .leading)
                            if account.billingProvider != nil {
                                billingSummary(account)
                            } else if account.isAntigravity {
                                ForEach(account.quotas) { quota in
                                    allowanceColumn(quota, title: quota.title)
                                }
                            } else {
                                if account.allowances.isEmpty {
                                    allowanceColumn(nil, title: "Allowance")
                                } else {
                                    ForEach(account.allowances) { allowance in
                                        allowanceColumn(allowance, title: allowance.title)
                                    }
                                }
                            }
                        }
                        .frame(height: 76)
                        if account.id != entry.accounts.prefix(3).last?.id {
                            Rectangle().fill(.quaternary).frame(height: 1)
                        }
                    }
                }
                Spacer(minLength: 0)
                footer
            } else {
                Spacer(minLength: 0)
                Text(entry.status ?? "No usage available").font(.callout).foregroundStyle(Color.primary.opacity(0.9))
                Spacer(minLength: 0)
            }
        }.padding(16)
    }
    private func billingSummary(_ account: AccountReading) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(account.amounts.indices, id: \.self) { index in
                let amount = account.amounts[index]
                VStack(alignment: .leading, spacing: 1) {
                    Text(amount.label)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                    Text(amount.displayValue)
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            }
        }
    }

    private func quotaSummary(_ account: AccountReading) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(account.quotas) { quota in
                VStack(alignment: .leading, spacing: 1) {
                    Text(quota.title)
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 4) {
                        Text("\(quota.remaining)%").fontWeight(.semibold)
                        if let reset = quota.reset {
                            Text(resetTimeLeft(reset)).foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1).minimumScaleFactor(0.75)
                }
            }
        }
        .font(.system(size: 10))
    }

    private static let openAILogo = providerLogo("openai")
    private static let grokIcon = NSImage(systemSymbolName: "g.circle", accessibilityDescription: "Grok")
    private static let googleLogo = providerLogo("google")
    private static let claudeLogo = providerLogo("claude")

    private static func providerLogo(_ name: String) -> NSImage? {
        Bundle.main.url(forResource: name, withExtension: "svg")
            .flatMap { NSImage(contentsOf: $0) }
    }

    private func accountName(_ account: AccountReading, size: CGFloat) -> some View {
        HStack(spacing: 4) {
            let logo = account.billingProvider.flatMap { provider in
                NSImage(systemSymbolName: provider == .copilot ? "c.circle" : "d.circle", accessibilityDescription: nil)
            } ?? (account.isGrok ? Self.grokIcon : (
                account.isAntigravity ? Self.googleLogo : (account.isClaude ? Self.claudeLogo : Self.openAILogo)
            ))
            if let logo {
                Image(nsImage: logo)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 11, height: 11)
                    .foregroundStyle(colorScheme == .dark ? Color.white : Color.black)
                    .offset(y: 1)
                    .accessibilityHidden(true)
            }
            Text(account.label)
                .font(.system(size: size, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            if let logo = Self.logo {
                Image(nsImage: logo)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 13, height: 13)
                    .foregroundStyle(.primary)
                    .accessibilityHidden(true)
            }
            Text("Usage").font(.system(size: 14, weight: .semibold))
            Spacer(minLength: 0)
            if family == .systemSmall {
                refreshButton
            }
        }
        .offset(x: -2, y: -3)
    }
    private func resetTimeLeft(_ reset: Date) -> String {
        let seconds = max(0, reset.timeIntervalSince(entry.date))
        let units = ResetCountdown.roundedUnits(seconds)
        if seconds > ResetCountdown.day {
            let tenths = units % 10
            return tenths == 0 ? "\(units / 10)d" : "\(units / 10).\(tenths)d"
        }
        let halfHours = units
        return halfHours.isMultiple(of: 2) ? "\(halfHours / 2)h" : "\(halfHours / 2).5h"
    }

    @ViewBuilder
    private func compactAllowances(_ account: AccountReading) -> some View {
        if account.allowances.isEmpty {
            Text("No limit reported")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        } else {
            ForEach(account.allowances) { allowance in
                let reset = allowance.reset.map(resetTimeLeft)
                ViewThatFits(in: .horizontal) {
                    compactAllowanceLine(allowance, reset: reset)
                        .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 0) {
                        compactAllowanceLine(allowance, reset: nil)
                        if let reset {
                            Text(reset)
                                .font(.system(size: 8, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func compactAllowanceLine(_ allowance: Allowance, reset: String?) -> some View {
        HStack(spacing: 2) {
            Text(allowance.period?.compactTitle ?? allowance.title)
                .font(.system(size: 8, weight: .medium))
            Text("\(allowance.remaining)%")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
            if let reset {
                Text(reset)
                    .font(.system(size: 8, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
    }

    private func allowanceColumn(_ allowance: Allowance?, title: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased()).lineLimit(1).truncationMode(.middle)
                .font(.system(size: 10, weight: .medium, design: .rounded)).foregroundStyle(Color.primary.opacity(0.9))
            if let allowance {
                Text("\(allowance.remaining)% left")
                    .font(.system(size: 18, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.75)
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.quaternary)
                        Capsule().fill(gaugeColor(allowance.remaining))
                            .frame(width: proxy.size.width * CGFloat(allowance.remaining) / 100)
                    }
                }.frame(height: 4)
                Text(allowance.reset.map { "Resets in \(resetTimeLeft($0))" } ?? "Reset time unavailable")
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.primary.opacity(0.9))
            } else {
                Text("—").font(.system(size: 18, weight: .semibold, design: .rounded)).foregroundStyle(Color.primary.opacity(0.72))
                Capsule().fill(.quaternary).frame(height: 4)
                Text("No limit reported").font(.system(size: 9, weight: .medium, design: .rounded)).foregroundStyle(Color.primary.opacity(0.72))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private var footer: some View {
        HStack {
            if let refreshed = entry.refreshed {
                Text("Updated \(refreshed, style: .relative)").font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.primary.opacity(0.72))
            }
            Spacer(minLength: 0)
            refreshButton
        }
    }
    private var refreshButton: some View {
        Button(intent: RefreshUsageIntent()) {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.primary.opacity(0.72))
                .frame(width: 28, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Refresh usage")
    }
    private func gaugeColor(_ remaining: Int) -> Color {
        if remaining <= 15 { return .orange }; if remaining <= 35 { return .yellow }; return .green
    }
}

private struct SplitAllowanceRing: View {
    let allowances: [Allowance]
    let size: CGFloat
    var body: some View {
        ZStack {
            if let allowance = allowances.first, allowances.count == 1 {
                segment(allowance, from: 180, to: -180)
            } else if allowances.count == 2, allowances.first?.period == .fiveHour {
                segment(allowances[0], from: 221, to: 319)
                segment(allowances[1], from: 197, to: -17)
            } else {
                ForEach(Array(allowances.enumerated()), id: \.element.id) { index, allowance in
                    let span = 360.0 / Double(allowances.count)
                    let start = -90 + (Double(index) + 0.5) * span
                    segment(allowance, from: start - 8, to: start - span + 8)
                }
            }
            RoundedRectangle(cornerRadius: size * 0.04)
                .fill(Color.primary.opacity(0.8))
                .frame(width: size * 0.24, height: size * 0.24)
                .rotationEffect(.degrees(45))
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ringAccessibilityLabel)
    }

    private var ringAccessibilityLabel: String {
        if allowances.isEmpty { return "No limit reported" }
        return allowances.map { "\($0.title) allowance \($0.remaining) percent" }.joined(separator: ", ")
    }

    private func segment(_ allowance: Allowance, from start: Double, to end: Double) -> some View {
        let style = StrokeStyle(lineWidth: size * 0.065, lineCap: .round)
        let track = RingArc(start: start, end: end)
        let fraction = Double(allowance.remaining) / 100
        return track.stroke(.quaternary, style: style)
            .overlay {
                RingArc(start: start, end: start + (end - start) * fraction)
                    .stroke(Color.primary, style: style)
            }
    }
}

private struct RingArc: Shape {
    let start: Double
    let end: Double

    func path(in rect: CGRect) -> Path {
        let inset = rect.width * 0.08
        let radius = min(rect.width, rect.height) / 2 - inset
        var path = Path()
        guard radius > 0, end != start else { return path }
        if abs(end - start) == 360 {
            return Path(ellipseIn: CGRect(x: rect.midX - radius, y: rect.midY - radius,
                                          width: 2 * radius, height: 2 * radius))
        }
        path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: radius,
                    startAngle: .degrees(start), endAngle: .degrees(end), clockwise: end < start)
        return path
    }
}

@main
struct UsageWidgetBundle: WidgetBundle {
    var body: some Widget { UsageWidget() }
}
