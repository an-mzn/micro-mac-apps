import SwiftUI
import AppKit

struct CompactAIHoverCard: View {
    let snapshot: ProviderSnapshot
    let edge: NotchEdge
    let drawsBackground: Bool
    var now: Date = Date()

    static let size = CGSize(width: 164, height: 98)
    // The countdown can extend the card, but the shape's curves must retain
    // the same base dimensions as the compact card in every position.
    static let contourCornerSpan: CGFloat = 98
    static let bezelJoinRadius: CGFloat = NotchLayout.curlRadius
    private static let spacing: CGFloat = 22
    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 21.5, weight: .light)

    private var cost: CostModel? { CostModels.model(for: snapshot.id) }
    @ObservedObject private var prices = PriceTable.shared

    static func size(for snapshot: ProviderSnapshot, edge: NotchEdge, now: Date = Date()) -> CGSize {
        let readings = readings(for: snapshot)
        let padding: CGFloat = edge.isVertical ? 48 : 56
        let title = (snapshot.displayName as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .light)]).width
        let resets = resetRows(for: snapshot, now: now)
        let firstWidth = max(columnWidth(readings[0]), resets.map(captionWidth).max() ?? 0)
        let columns = firstWidth + columnWidth(readings[1]) + spacing
        let resetWidth = resets.map(captionWidth).max() ?? 0
        let countWidth = resetCountText(for: snapshot, now: now).map(captionWidth) ?? 0
        let resetRowWidth = countWidth > 0
            ? max(resetWidth, columnWidth(readings[0])) + spacing + max(countWidth, columnWidth(readings[1]))
            : resetWidth
        return CGSize(width: max(size.width, ceil(max(title, columns, resetRowWidth) + padding)),
                      height: size.height + CGFloat(resets.count) * 28)
    }

    private struct SpendRequestKey: Hashable {
        let providerID: String
        let period: CompactSpendPeriod?
    }

    var body: some View {
        let readings = Self.readings(for: snapshot)
        VStack(alignment: .leading, spacing: 8) {
            providerCaption {
                Text(snapshot.displayName)
                    .font(.system(size: 13, weight: .light))
                    .lineLimit(1)
            }
            HStack(alignment: .top, spacing: Self.spacing) {
                ForEach(readings.indices, id: \.self) { index in
                    let reading = readings[index]
                    VStack(alignment: .leading, spacing: 1) {
                        priceValue(reading)
                        providerCaption {
                            Text(reading.label)
                                .font(.system(size: 12, weight: .light))
                                .foregroundStyle(.white.opacity(0.70))
                                .accessibilityLabel(reading.spokenLabel ?? reading.label)
                                .fixedSize()
                        }
                    }
                    .frame(width: index == 0 ? Self.firstColumnWidth(snapshot, now: now) : Self.columnWidth(reading), alignment: .leading)
                }
            }
            let resets = Self.resetRows(for: snapshot, now: now)
            if !resets.isEmpty {
                providerCaption {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(resets.indices, id: \.self) { index in
                            HStack(alignment: .firstTextBaseline, spacing: Self.spacing) {
                                Text(resets[index])
                                    .fixedSize(horizontal: true, vertical: false)
                                    .lineLimit(1)
                                    .frame(width: Self.firstColumnWidth(snapshot, now: now), alignment: .leading)
                                if index == 0, let count = Self.resetCountText(for: snapshot, now: now) {
                                    Text(count).fixedSize().lineLimit(1)
                                }
                            }
                        }
                    }
                    .font(.system(size: 12, weight: .light))
                    .foregroundStyle(.white.opacity(0.70))
                }
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, edge.isVertical ? 24 : 28)
        .frame(width: Self.size(for: snapshot, edge: edge, now: now).width,
               height: Self.size(for: snapshot, edge: edge, now: now).height, alignment: .leading)
        .foregroundStyle(.white)
        .modifier(CompactHoverBackground(edge: edge, enabled: drawsBackground))
        .task(id: SpendRequestKey(providerID: snapshot.id, period: CompactSpendPeriod(window: Self.compactWindow(for: snapshot)))) {
            cost?.requestCompactSpend(for: Self.compactWindow(for: snapshot), plan: snapshot.plan)
            if snapshot.headline?.money != nil { prices.refreshIfDue() }
        }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var providerTextTransition: AnyTransition {
        reduceMotion ? .identity : .asymmetric(
            insertion: .opacity.animation(NotchMotion.compactTextReveal),
            removal: .opacity.animation(NotchMotion.compactTextHide)
        )
    }

    private func priceValue(_ reading: Reading) -> some View {
        ZStack(alignment: .leading) {
            if reading.amount == nil {
                // A placeholder belongs to its provider, even when the next
                // provider has the same missing-value glyph.
                Text(reading.value)
                    .font(.system(size: 21.5, weight: .light))
                    .fixedSize()
                    .id(snapshot.id)
                    .transition(providerTextTransition)
                    .zIndex(1)
            } else {
                // Each provider owns its price view, just like its captions.
                // Recreating it on a provider switch triggers the reveal roll
                // while the outgoing value fades with the rest of the card.
                RollingPrice(text: reading.value, amount: reading.amount)
                    .id(snapshot.id)
                    .transition(providerTextTransition)
                    .zIndex(1)
            }
        }
        .frame(height: 27)
        .clipped()
    }

    private func providerCaption<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ZStack(alignment: .leading) {
            content()
                .id(snapshot.id)
                .transition(providerTextTransition)
                .zIndex(1)
        }
    }

    /// A fresh five-hour window often has no published token bucket yet.
    /// Use the account's weekly window when it has measurable usage instead.
    static func compactWindow(for snapshot: ProviderSnapshot) -> LimitWindow? {
        if CodexProfile.isCodex(providerID: snapshot.id), snapshot.headline?.isFiveHour == true,
           snapshot.headline?.usedFraction == 0, let weekly = snapshot.weeklyLimitWindow,
           weekly.id != snapshot.headline?.id,
           (weekly.usedFraction ?? 0) > 0 {
            return weekly
        }
        return snapshot.headline
    }

    private static func resetCountText(for snapshot: ProviderSnapshot, now: Date) -> String? {
        guard CodexProfile.isCodex(providerID: snapshot.id),
              let credits = snapshot.displayedResetCredits(at: now) else { return nil }
        return credits.availableCount == 1 ? L10n.t("1 reset") : L10n.t("\(credits.availableCount) resets")
    }

    private static func resetText(for snapshot: ProviderSnapshot, now: Date) -> String? {
        guard let reset = compactWindow(for: snapshot)?.resetsAt else { return nil }
        let seconds = max(0, reset.timeIntervalSince(now))
        let hours = Int(seconds / 3_600)
        let countdown = hours >= 24
            ? L10n.t("\(hours / 24)d \(hours % 24)h")
            : ResetCopy.countdown(to: reset, now: now) ?? L10n.t("0s")
        if compactWindow(for: snapshot)?.id != snapshot.headline?.id {
            return L10n.t("Week – \(countdown)")
        }
        return countdown
    }

    private struct Reading {
        let value: String
        let amount: Double?
        let label: String
        var spokenLabel: String?
    }

    private static func firstColumnWidth(_ snapshot: ProviderSnapshot, now: Date) -> CGFloat {
        max(columnWidth(readings(for: snapshot)[0]), resetRows(for: snapshot, now: now).map(captionWidth).max() ?? 0)
    }

    private static func resetRows(for snapshot: ProviderSnapshot, now: Date) -> [String] {
        if let session = snapshot.fiveHourWindow, let weekly = snapshot.weeklyLimitWindow,
           session.id != weekly.id, let sessionReset = session.resetsAt, let weeklyReset = weekly.resetsAt {
            func countdown(_ date: Date) -> String {
                let hours = Int(max(0, date.timeIntervalSince(now)) / 3600)
                return hours >= 24 ? L10n.t("\(hours / 24)d \(hours % 24)h")
                    : ResetCopy.countdown(to: date, now: now) ?? L10n.t("0s")
            }
            return [L10n.t("5 hours – \(countdown(sessionReset))"),
                    L10n.t("Week – \(countdown(weeklyReset))")]
        }
        return resetText(for: snapshot, now: now).map { [$0] } ?? []
    }

    private static func captionWidth(_ text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .light)]).width) + 3
    }

    private static func columnWidth(_ reading: Reading) -> CGFloat {
        ceil(max((reading.value as NSString).size(withAttributes: [.font: valueFont]).width,
                 (reading.label as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .light)]).width)) + 2
    }

    static func dollarValues(for snapshot: ProviderSnapshot) -> (spent: String, left: String) {
        let amounts = dollarAmounts(for: snapshot)
        return (amounts.spent.map(PriceTable.shared.displayUSD) ?? "—",
                amounts.left.map(PriceTable.shared.displayUSD) ?? "—")
    }

    private static func reportedReading(for snapshot: ProviderSnapshot) -> (reading: UsageMonetaryReading, primary: Bool)? {
        func read(_ window: LimitWindow) -> UsageMonetaryReading? {
            if let money = window.money {
                return .init(currency: money.currency, spent: money.spent, remaining: money.remaining)
            }
            return window.monetary
        }
        if let headline = snapshot.headline, let reading = read(headline) { return (reading, true) }
        // A provider's additional prepaid balance or billed spend may be
        // available even when its main ring is a non-monetary quota.
        // A partial source is not the whole Gemini API account.
        if snapshot.id == "gemini-api" { return nil }
        for window in snapshot.windows {
            if let reading = read(window) { return (reading, false) }
        }
        return nil
    }

    /// The plan price is a reference value, not a published token allowance.
    /// Apply the observed weekly fraction to that full reference only when
    /// no comparable API-equivalent estimate is available.
    static func planAllocation(monthlyUSD: Double?, weeklyFraction: Double?) -> (spent: Double, left: Double)? {
        guard let monthlyUSD, monthlyUSD.isFinite, monthlyUSD > 0,
              let weeklyFraction, weeklyFraction.isFinite, (0...1).contains(weeklyFraction) else { return nil }
        return (monthlyUSD * weeklyFraction, monthlyUSD * (1 - weeklyFraction))
    }

    private static func subscriptionAllocation(for snapshot: ProviderSnapshot) -> (spent: Double, left: Double)? {
        guard CodexProfile.isCodex(providerID: snapshot.id),
              let weekly = snapshot.weeklyLimitWindow, let fraction = weekly.usedFraction,
              let plan = snapshot.plan else { return nil }
        let account = CostModels.model(for: snapshot.id)?.account
        guard account?.billing != .api else { return nil }
        let monthly: Double?
        if let override = account?.monthlyPrice, override > 0 {
            monthly = PriceTable.shared.dollars(override, currency: PriceTable.shared.currency)
        } else {
            let prices = PriceTable.shared
            if let local = PlanCatalog.shared.monthly(for: plan, currency: prices.currency, rate: prices.rate) {
                monthly = prices.dollars(local, currency: prices.currency)
            } else {
                monthly = PlanCatalog.shared.usd(for: plan)
            }
        }
        return planAllocation(monthlyUSD: monthly, weeklyFraction: fraction)
    }

    static func dollarAmounts(for snapshot: ProviderSnapshot) -> (spent: Double?, left: Double?) {
        if let reported = reportedReading(for: snapshot), reported.primary {
            let amounts = PriceTable.shared.dollars(reported.reading)
            return (amounts.spent, amounts.remaining)
        }
        let period = CompactSpendPeriod(window: compactWindow(for: snapshot))
        let cost = CostModels.model(for: snapshot.id)
        let estimate = period != nil && cost?.compactSpendPeriod == period ? cost?.compactEstimate : nil
        if let estimate, estimate.spentUSD != nil, estimate.remainingUSD != nil {
            return (estimate.spentUSD, estimate.remainingUSD)
        }
        if let reported = reportedReading(for: snapshot) {
            let amounts = PriceTable.shared.dollars(reported.reading)
            return (amounts.spent, amounts.remaining)
        }
        if let allocation = subscriptionAllocation(for: snapshot) {
            return (allocation.spent, allocation.left)
        }
        if let estimate, estimate.spentUSD != nil || estimate.remainingUSD != nil {
            return (estimate.spentUSD, estimate.remainingUSD)
        }
        return (nil, nil)
    }

    private static func readings(for snapshot: ProviderSnapshot) -> [Reading] {
        let amounts = dollarAmounts(for: snapshot)
        let values = (spent: amounts.spent.map(PriceTable.shared.displayUSD) ?? "—",
                      left: amounts.left.map(PriceTable.shared.displayUSD) ?? "—")
        let evidence = reportedReading(for: snapshot)
        let reported = evidence?.primary == true
        let creditEquivalent = evidence?.reading.unitRate != nil
        let period = CompactSpendPeriod(window: compactWindow(for: snapshot))
        let cost = CostModels.model(for: snapshot.id)
        let estimate = period != nil && cost?.compactSpendPeriod == period ? cost?.compactEstimate : nil
        let planFallback = evidence == nil && (estimate?.spentUSD == nil || estimate?.remainingUSD == nil)
            && subscriptionAllocation(for: snapshot) != nil
        let extraBalance = evidence?.primary == false && evidence?.reading.spent == nil
            && evidence?.reading.remaining != nil && values.spent == "—"
        return [
            Reading(value: values.spent, amount: amounts.spent, label: planFallback ? L10n.t("Plan spent") : L10n.t("Spent"),
                    spokenLabel: planFallback ? "Monthly plan price scaled by weekly usage, not API spend" : creditEquivalent ? L10n.t("Credit-equivalent spend") :
                        reported ? nil : L10n.t("API-equivalent spend since reset")),
            Reading(value: values.left, amount: amounts.left, label: planFallback ? L10n.t("Plan left") : extraBalance ? L10n.t("Balance") : L10n.t("Left"),
                    spokenLabel: planFallback ? "Monthly plan price scaled by remaining weekly usage" : creditEquivalent ? L10n.t("Credit-equivalent allowance left") :
                        reported || extraBalance ? nil : L10n.t("Estimated API-equivalent allowance left"))
        ]
    }

}

private struct CompactHoverBackground: ViewModifier {
    let edge: NotchEdge
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.background(Palette.notch)
                .clipShape(CompactHoverOutline(edge: edge, progress: 1))
        } else {
            content
        }
    }
}

/// The leading corners round off toward the desktop. The opposite curves
/// flare into the notch, so the card and the edge read as one shape.
private struct CompactHoverOutline: Shape {
    let edge: NotchEdge
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let placement = NotchPlacement(edge: edge, panelSize: rect.size)
        let length = placement.panelLength
        let depth = placement.panelDepth * min(1, max(0, progress))
        guard depth > 0 else { return Path() }
        let shoulder = min(8, length * 0.07)
        let flare = min(12, depth * 0.22)
        let nose = min(14, depth * 0.24, length * 0.15)
        func point(_ along: CGFloat, _ across: CGFloat) -> CGPoint {
            placement.point(along: along, across: across)
        }

        var path = Path()
        path.move(to: point(0, 0))
        path.addCurve(to: point(shoulder, flare),
                      control1: point(0, flare * 0.62),
                      control2: point(shoulder, flare * 0.50))
        path.addLine(to: point(shoulder, depth - nose))
        path.addQuadCurve(to: point(shoulder + nose, depth),
                          control: point(shoulder, depth))
        path.addLine(to: point(length - shoulder - nose, depth))
        path.addQuadCurve(to: point(length - shoulder, depth - nose),
                          control: point(length - shoulder, depth))
        path.addLine(to: point(length - shoulder, flare))
        path.addCurve(to: point(length, 0),
                      control1: point(length - shoulder, flare * 0.50),
                      control2: point(length, flare * 0.62))
        path.closeSubpath()
        return path
    }
}
