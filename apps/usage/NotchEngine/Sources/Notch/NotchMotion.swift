import SwiftUI
import AppKit

/// The motion vocabulary, in one place so the whole surface moves like one thing.
///
/// Springs rather than eased curves throughout: macOS motion reads as physical
/// because things overshoot slightly and settle, and a panel that scales without
/// any of that feels like a slideshow. The numbers are chosen to be *just* under
/// bouncy — `dampingFraction` in the high 0.7s gives a single soft settle rather
/// than a wobble.
enum NotchMotion {
    /// Folding open and shut.
    ///
    /// Heavier and looser than it was at 0.42/0.78, which read as a switch
    /// being thrown. What the notch is meant to look like is a body of liquid
    /// changing shape: slow enough to have mass, and damped just under the
    /// point where it would stop dead, so it settles rather than arrives. The
    /// small overshoot is the whole effect — take it out and no amount of
    /// duration makes it fluid.
    ///
    /// It only reads that way because `SideNotchShape` is `Animatable`: the
    /// spring carries the shape's own numbers, not just the rect it is drawn
    /// into. See its `animatableData`.
    static let unfold = Animation.spring(response: 0.62, dampingFraction: 0.72)
    /// The edge outline and the rings follow the same opening spring.
    static let edgeOpen = Animation.spring(response: 0.34, dampingFraction: 0.86)
    // A finite close has no spring tail to wait through before a cursor
    // reveal can safely relocate the panel. Keep both endpoints at rest.
    static let edgeClose = Animation.easeInOut(duration: 0.14)

    static func edgeRingLag(index: Int, count: Int) -> CGFloat {
        let middle = CGFloat(max(0, count - 1)) / 2
        let distance = max(0, abs(CGFloat(index) - middle) - (count.isMultiple(of: 2) ? 0.5 : 0))
        return 0.08 + min(distance * 0.26, 0.42)
    }

    /// A ring cannot grow faster than its separation from its neighbours.
    /// The middle appears first and the outer rings wait for the contour.
    static func edgeRingScale(progress: CGFloat, lag: CGFloat) -> CGFloat {
        let p = min(1, max(0, progress))
        return min(p, max(0, (p - lag) / (1 - lag)))
    }

    /// **The joined notch stretching across the camera** once it is let go
    /// onto the hole. Looser than `unfold`: the ends reach a touch past the
    /// copies and draw back, which is what makes one body of black read as
    /// liquid spreading rather than a bar being resized.
    static let join = Animation.spring(response: 0.55, dampingFraction: 0.58)

    /// **Letting go of the display's notch** when the notch is picked up.
    ///
    /// Short and firm, because it is the one movement that can still be running
    /// when the drag starts arriving underneath it: the hand goes down and moves
    /// at once. Anything eased while the drag steps is eased on a different
    /// clock from the drag, and for however long that lasts the two can draw
    /// out of step. Settled in about a quarter of a second, with no overshoot to
    /// come back from.
    static let lift = Animation.spring(response: 0.26, dampingFraction: 0.92)

    /// Contents arriving after the shape has started opening. Kept a little
    /// quicker than `unfold` so the readings catch up with the black rather
    /// than dragging behind it.
    static let contents = Animation.spring(response: 0.48, dampingFraction: 0.8)

    /// The tooltip travelling between cells. Slower and more damped than the
    /// fold: it is a bigger object moving a longer way, and the same spring that
    /// feels crisp on a 10pt pill feels abrupt on a 226pt card.
    static let glide = Animation.spring(response: 0.5, dampingFraction: 0.86)

    /// Travel along the notch has a fixed, monotonic ease. The contour's
    /// size changes only when it emerges or folds, eliminating elastic wobble.
    static let compactTravel = Animation.timingCurve(0.25, 0, 0.25, 1, duration: 0.30)

    /// Retract the lobe into the still-open notch in one continuous motion.
    /// Avoid a spring crossing zero and briefly reintroducing the contour.
    static let compactRetractionDuration: TimeInterval = 0.16
    static let compactRetract = Animation.timingCurve(0.22, 0.12, 0.30, 1,
                                                     duration: compactRetractionDuration)

    /// Switching the detailed card uses bounded contour motion in both
    /// directions. The opening spring can drive the restored lobe beyond
    /// its intended end, particularly on the first and last providers.
    static func compactDetailTransition(showingDetails: Bool) -> Animation {
        showingDetails ? compactRetract : compactTravel
    }

    // The lettering clears as soon as the contour travels and appears once
    // the new lobe has nearly developed, leaving the outline uninterrupted.
    static let compactTextReveal = Animation.easeOut(duration: 0.15).delay(0.18)
    static let compactTextHide = Animation.linear(duration: 0.08)

    static let quickSettingsTextClear: TimeInterval = 0.07
    static let quickSettingsRetraction: TimeInterval = 0.30
    static let quickSettingsRingReveal: TimeInterval = 0.10
    static let quickSettingsTextHide = Animation.easeOut(duration: quickSettingsTextClear)
    static let quickSettingsRingsIn = Animation.easeOut(duration: quickSettingsRingReveal)

    /// Contents changing inside something that is already moving. Short, and an
    /// ease rather than a spring — a spring on a crossfade has nothing to
    /// overshoot and just arrives late.
    static let crossfade = Animation.easeInOut(duration: 0.16)

    /// A percentage changing under you. Slower on purpose: a ring that snaps to a
    /// new value reads as a glitch, one that sweeps reads as a measurement.
    static let reading = Animation.spring(response: 0.9, dampingFraction: 0.9)

    /// The settings arc being taken back into the notch.
    ///
    /// Quicker than `unfold` and with no delay, which is the whole point: on
    /// the staggered spring the arc lagged the fold, so the notch began closing
    /// first and the arc appeared to leave with the screen edge instead of
    /// being absorbed. It has to be inside the black while there is still black
    /// to be inside. Eased *in* because a thing being drawn into a mass
    /// accelerates as it goes.
    static let merge = Animation.easeIn(duration: 0.2)

    /// Each cell trails the one above it, so the stack unfurls rather than
    /// appearing all at once. Capped so a long list never feels sluggish.
    static func stagger(index: Int) -> Animation {
        contents.delay(min(Double(index) * 0.045, 0.18))
    }

    /// Everything above, unless the system has been asked for less movement.
    static func respectingReduceMotion(_ animation: Animation, _ reduce: Bool) -> Animation? {
        reduce ? nil : animation
    }
}


/// One shared progress controls both the ring's travel and its scale.
/// This follows the growing body from its centre without overlapping icons
/// or revealing a full-size circle through a narrow part of the contour.
struct EdgeRingReveal: AnimatableModifier {
    var progress: CGFloat
    let enabled: Bool
    let foldedOffset: CGPoint
    let lag: CGFloat
    let anchor: UnitPoint

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let p = enabled ? min(1, max(0, progress)) : 1
        let scale = enabled ? NotchMotion.edgeRingScale(progress: p, lag: lag) : 1
        return content
            .environment(\.edgeRingReadingOpacity, Double(min(1, max(0, (scale - 0.40) / 0.40))))
            .scaleEffect(scale, anchor: anchor)
            .opacity(Double(min(1, scale * 3)))
            .offset(x: foldedOffset.x * (1 - p), y: foldedOffset.y * (1 - p))
    }
}

private struct EdgeRingReadingOpacityKey: EnvironmentKey {
    static let defaultValue = 1.0
}

extension EnvironmentValues {
    var edgeRingReadingOpacity: Double {
        get { self[EdgeRingReadingOpacityKey.self] }
        set { self[EdgeRingReadingOpacityKey.self] = newValue }
    }
}

/// Independent, place-aligned odometer reels. A price can be retargeted
/// while it moves: the next trajectory starts at its current presentation
/// position, not at the previous destination.
struct RollingPrice: View {
    let text: String
    let amount: Double?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayed: String
    @State private var previousAmount: Double?
    @State private var visibleColumns: [Column]
    @State private var reels: [String: Motion] = [:]
    @State private var widths: [String: Motion] = [:]
    @State private var finish: Date?

    init(text: String, amount: Double?) {
        self.text = text
        self.amount = amount
        _displayed = State(initialValue: text)
        _previousAmount = State(initialValue: amount)
        _visibleColumns = State(initialValue: Self.columns(text))
    }

    private struct Reading: Equatable {
        let text: String
        let amount: Double?
    }

    private struct Column: Identifiable {
        let id: String
        let glyph: String
        let order: Int
        var digit: Int? { Int(glyph) }
    }

    private struct Motion {
        let start: Double
        let target: Double
        let started: Date
        var duration: TimeInterval = 0.60
        var immediateRoll = false

        var ends: Date { started.addingTimeInterval(duration) }
        var direction: Double { target >= start ? 1 : -1 }

        func position(at date: Date) -> Double {
            let progress = min(1, max(0, date.timeIntervalSince(started) / duration))
            let eased = immediateRoll ? 1 - pow(1 - progress, 2) : Self.ease(progress)
            return start + (target - start) * eased
        }

        // Solve x(t) for cubic-bezier(.65, 0, .25, 1). The corresponding
        // y(t) gives a monotonic, non-bouncing acceleration and settle.
        private static func ease(_ progress: Double) -> Double {
            guard progress > 0, progress < 1 else { return progress }
            var low = 0.0
            var high = 1.0
            for _ in 0..<15 {
                let t = (low + high) / 2
                let u = 1 - t
                let x = 3 * u * u * t * 0.65 + 3 * u * t * t * 0.25 + t * t * t
                if x < progress { low = t } else { high = t }
            }
            let t = (low + high) / 2
            return t * t * (3 - 2 * t)
        }
    }

    /// The formatter uses US dollars. Group separators and the currency
    /// sign retain their own slots; digits are keyed by their decimal place.
    private static func columns(_ value: String) -> [Column] {
        let characters = Array(value)
        let decimal = characters.firstIndex(of: ".") ?? characters.endIndex
        var wholePlace = characters[..<decimal].filter(\.isNumber).count - 1
        var fractionPlace = 0
        return characters.enumerated().map { index, character in
            let glyph = String(character)
            if character.isNumber {
                if index < decimal {
                    defer { wholePlace -= 1 }
                    return Column(id: "whole-\(wholePlace)", glyph: glyph, order: -2 * wholePlace)
                }
                defer { fractionPlace += 1 }
                return Column(id: "fraction-\(fractionPlace)", glyph: glyph, order: 2 + fractionPlace * 2)
            }
            switch character {
            case ",": return Column(id: "group-\(wholePlace)", glyph: glyph, order: -2 * wholePlace - 1)
            case ".": return Column(id: "decimal", glyph: glyph, order: 1)
            case "$": return Column(id: "currency", glyph: glyph, order: -1000)
            case "-": return Column(id: "minus", glyph: glyph, order: -1001)
            default: return Column(id: "literal-\(index)-\(glyph)", glyph: glyph, order: -999 + index)
            }
        }
    }

    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 21.5, weight: .light)
    private static let rowHeight: CGFloat = 27

    private static func width(of glyph: String) -> CGFloat {
        (glyph as NSString).size(withAttributes: [.font: font]).width
    }

    private func update(_ reading: Reading) {
        let oldAmount = previousAmount
        defer {
            displayed = reading.text
            previousAmount = reading.amount
        }
        guard displayed != reading.text else { return }
        let incoming = Self.columns(reading.text)
        guard !reduceMotion, let amount = reading.amount,
              incoming.contains(where: { ($0.digit ?? 0) != 0 }) else {
            visibleColumns = incoming
            reels = [:]
            widths = [:]
            finish = nil
            return
        }

        let now = Date()
        let direction: Double = oldAmount.map { amount >= $0 ? 1 : -1 } ?? 1
        let old = Dictionary(uniqueKeysWithValues: visibleColumns.map { ($0.id, $0) })
        let new = Dictionary(uniqueKeysWithValues: incoming.map { ($0.id, $0) })
        let priorTarget = Dictionary(uniqueKeysWithValues: Self.columns(displayed).map { ($0.id, $0) })
        // A dash is an unavailable reading, so it fades away immediately
        // when the first actual digits arrive.
        let union = new.merging(old.filter { oldAmount != nil && new[$0.key] == nil }) { first, _ in first }
        let ordered = union.values.sorted { $0.order < $1.order }
        var nextReels: [String: Motion] = [:]
        var nextWidths: [String: Motion] = [:]
        var changed = 0

        // Start with the least significant changed digit. Existing in-flight
        // reels reverse immediately; only newly started ones are staggered.
        for column in ordered.reversed() {
            let id = column.id
            let prior = old[id]
            let incoming = new[id]
            let oldReel = reels[id]
            let previousDigit = priorTarget[id]?.digit
            let targetDigit = incoming?.digit
            let active = oldReel.map { now < $0.ends } ?? false
            let changingDigit = prior?.digit != targetDigit || active
            let changingWidth = prior == nil || incoming == nil || widths[id] != nil
            let delay = active ? 0 : Double(min(changed, 8)) * 0.03
            let started = now.addingTimeInterval(delay)
            if changingDigit || (changingWidth && (prior?.digit != nil || targetDigit != nil)) {
                changed += 1
            }

            if let digit = targetDigit {
                let current = oldReel?.position(at: now) ?? Double(prior?.digit ?? digit) - (prior == nil ? direction * 4 : 0)
                if previousDigit == digit, let oldReel, active, oldReel.direction == direction {
                    nextReels[id] = oldReel
                } else if previousDigit != digit || active {
                    let base = Double(digit)
                    let turns = (current - base) / 10
                    let nearest = base + 10 * (direction > 0 ? ceil(turns) : floor(turns))
                    // Preserve the requested casino feel on very small
                    // changes, while moving through consecutive digits.
                    let minimum = previousDigit == digit ? 0.01 : (prior == nil ? 4 : 3)
                    let destination = abs(nearest - current) < minimum ? nearest + 10 * direction : nearest
                    nextReels[id] = Motion(start: current, target: destination, started: started)
                }
            } else if let digit = prior?.digit {
                let current = oldReel?.position(at: now) ?? Double(digit)
                nextReels[id] = Motion(start: current, target: current + 4 * direction, started: started)
            }

            let width = widths[id]?.position(at: now) ?? (prior == nil ? 0 : 1)
            let targetWidth: Double = incoming == nil ? 0 : 1
            if abs(width - targetWidth) > 0.001 {
                // Width changes follow the existing 300 ms lobe travel,
                // independently of the longer digit sequence.
                nextWidths[id] = Motion(start: width, target: targetWidth, started: now, duration: 0.30)
            }
        }
        visibleColumns = ordered
        reels = nextReels
        widths = nextWidths
        finish = (nextReels.values.map(\.ends) + nextWidths.values.map(\.ends)).max()
    }

    private func revealPrice() {
        guard !reduceMotion, amount != nil, reels.isEmpty,
              visibleColumns.contains(where: { ($0.digit ?? 0) != 0 }) else { return }
        let now = Date()
        for (ordinal, column) in visibleColumns.reversed().filter({ $0.digit != nil }).enumerated() {
            guard let digit = column.digit else { continue }
            let offset = Double(min(ordinal, 8)) * 0.025
            reels[column.id] = Motion(start: Double(digit) - 9.5 - Double(ordinal % 3) * 1.3,
                                      target: Double(digit), started: now.addingTimeInterval(-offset),
                                      duration: 0.60 + Double(min(ordinal, 8)) * 0.07, immediateRoll: true)
        }
        finish = reels.values.map(\.ends).max()
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: finish == nil)) { timeline in
            Canvas(opaque: false, rendersAsynchronously: false) { context, size in
                drawPrice(in: context, size: size, at: timeline.date)
            }
        }
        .frame(width: Self.columns(text).reduce(0) { $0 + Self.width(of: $1.glyph) },
               height: Self.rowHeight)
        .drawingGroup(opaque: false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .onAppear { revealPrice() }
        .onChange(of: Reading(text: text, amount: amount)) { _, reading in
            update(reading)
        }
        .onChange(of: reduceMotion) { _, reduced in
            if reduced {
                visibleColumns = Self.columns(text)
                reels = [:]
                widths = [:]
                finish = nil
            }
        }
        .task(id: finish) {
            guard let finish else { return }
            try? await Task.sleep(for: .seconds(max(0, finish.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            visibleColumns = Self.columns(displayed)
            reels = [:]
            widths = [:]
            self.finish = nil
        }
    }

    private func drawPrice(in context: GraphicsContext, size: CGSize, at date: Date) {
        var x: CGFloat = 0
        let height = size.height
        for column in visibleColumns {
            let factor = min(1, max(0, widths[column.id]?.position(at: date) ?? 1))
            let width = Self.width(of: column.glyph) * factor
            defer { x += width }
            guard width > 0.01 else { continue }
            let centre = x + width / 2
            var cell = context
            cell.opacity *= factor
            let area = CGRect(x: x, y: 0, width: width, height: height)
            if factor < 0.999 { cell.clip(to: Path(area)) }

            if let reel = reels[column.id], column.digit != nil, date < reel.ends {
                let position = reel.position(at: date)
                let lower = Int(floor(position))
                let fraction = position - Double(lower)
                // Only alpha is masked. No dark rectangle is introduced
                // into the transparent price row.
                cell.clipToLayer { mask in
                    mask.fill(Path(area), with: .linearGradient(
                        Gradient(stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .white, location: 0.18),
                            .init(color: .white, location: 0.82),
                            .init(color: .clear, location: 1)
                        ]),
                        startPoint: CGPoint(x: centre, y: 0),
                        endPoint: CGPoint(x: centre, y: height)
                    ))
                }
                drawRollingDigit(Self.digit(lower), in: cell, x: centre, height: height, offset: -fraction)
                drawRollingDigit(Self.digit(lower + 1), in: cell, x: centre, height: height, offset: 1 - fraction)
            } else {
                draw(column.glyph, in: cell, at: CGPoint(x: centre, y: height / 2))
            }
        }
    }

    private static func digit(_ value: Int) -> String {
        String((value % 10 + 10) % 10)
    }

    private func drawRollingDigit(_ glyph: String, in context: GraphicsContext,
                                  x: CGFloat, height: CGFloat, offset: Double) {
        let progress = min(1, abs(offset))
        var faded = context
        faded.opacity *= 1 - progress * progress * (3 - 2 * progress)
        // Blend the native-style soft focus into the physical reel.
        // A centred glyph is sharp, and the blur peaks during its travel.
        let blur = CGFloat(1.15 * sin(.pi * progress))
        if blur > 0.01 {
            faded.addFilter(.blur(radius: blur))
        }
        draw(glyph, in: faded, at: CGPoint(x: x, y: height * (0.5 + offset)))
    }

    private func draw(_ glyph: String, in context: GraphicsContext, at point: CGPoint) {
        let text = Text(glyph)
            .font(.system(size: 21.5, weight: .light))
            .monospacedDigit()
            .foregroundColor(.white)
        context.draw(text, at: point, anchor: .center)
    }
}
