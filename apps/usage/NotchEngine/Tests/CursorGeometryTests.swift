import AppKit
import SwiftUI
import XCTest
@testable import Codenotch

@MainActor
final class CursorGeometryTests: XCTestCase {
    private struct Screen: ScreenDescribing {
        var frameValue = CGRect(x: -1920, y: 100, width: 1920, height: 1080)
        var visibleFrameValue: CGRect { frameValue }
        var hardwareNotch: HardwareNotch?
        var displayIdentifier: String? { "same-display" }
    }

    private func model(edge: NotchEdge = .right, expanded: Bool = true) -> NotchViewModel {
        let model = NotchViewModel()
        model.edge = edge
        model.snapshots = (0..<3).map {
            ProviderSnapshot(id: "p\($0)", displayName: "Provider", glyph: .claude,
                             fidelity: .official, status: .ok, windows: [])
        }
        model.adopt(screen: Screen())
        model.isExpanded = expanded
        return model
    }

    private func geometry(_ model: NotchViewModel, size: CGSize? = nil) -> CursorGeometry {
        CursorGeometry(model: model,
                       placement: NotchPlacement(edge: model.edge, panelSize: size ?? model.panelSize))
    }

    // The previous uncached regions are the reference, including AppKit's
    // actual (rounded) panel size rather than the model's requested size.
    private func originalNotch(_ m: NotchViewModel, _ p: NotchPlacement) -> CGRect {
        p.rect(along: m.wings.first?.lead ?? m.slack, across: 0,
               length: m.drawnAlongExtent, depth: m.notchDepth * m.sizeScale)
    }

    private func originalPill(_ m: NotchViewModel, _ p: NotchPlacement) -> CGRect {
        // Joined, the hole and whatever is drawn either side of it — folded,
        // nothing is, and the hole is the whole target.
        if m.mergesWithCutout, let cutout = m.cutout {
            let middle = (m.cutoutSpan(cellCount: m.snapshots.count) + 2 * m.slack) / 2
            var lead = middle - cutout.width / 2, end = middle + cutout.width / 2
            for wing in m.wings where wing.length > 0 {
                lead = min(lead, wing.lead)
                end = max(end, wing.lead + wing.length)
            }
            return p.rect(along: lead, across: 0, length: end - lead, depth: m.wakeDepth)
        }
        let lead = m.restingAlongLead + (m.restingLength * m.sizeScale - m.wakeLength) / 2
        return p.rect(along: lead, across: 0, length: m.wakeLength, depth: m.wakeDepth)
    }

    private func originalHandle(_ m: NotchViewModel, _ p: NotchPlacement, grip: Bool) -> CGRect {
        let side = m.orbHotZone
        let points = m.orbHandlePoints + (grip ? [m.gripPoint] : [])
        let boxes = points.map { point -> CGRect in
            let centre = p.point(along: m.handleWing.lead + point.x * m.sizeScale,
                                 across: point.y * m.sizeScale)
            return CGRect(x: centre.x - side / 2, y: centre.y - side / 2,
                          width: side, height: side)
        }
        return boxes.dropFirst().reduce(boxes.first ?? .zero) { $0.union($1) }
    }

    func testRegionsMatchOnEveryEdgeFoldScaleAndCutoutState() {
        for edge in NotchEdge.allCases {
            for expanded in [false, true] {
                for scale in [CGFloat(0.6), 1.4] {
                    for cutout in [nil,
                                   CutoutProximity(depth: 38, overlap: 12, width: 220),
                                   CutoutProximity(depth: 38, overlap: 20, atTrailingEnd: true, width: 220),
                                   CutoutProximity(depth: 38, overlap: -5, width: 220, joined: false)] as [CutoutProximity?] {
                        let m = model(edge: edge, expanded: expanded)
                        m.requestedScale = scale
                        m.cutout = edge == .top ? cutout : nil
                        let requested = m.panelSize
                        let size = CGSize(width: requested.width.rounded(.up) + 1,
                                          height: requested.height.rounded(.up) + 1)
                        let g = geometry(m, size: size)
                        XCTAssertEqual(g.notchRect, originalNotch(m, g.placement))
                        XCTAssertEqual(g.pillRect, originalPill(m, g.placement))
                        for grip in [false, true] {
                            let handle = originalHandle(m, g.placement, grip: grip)
                            XCTAssertEqual(g.handleRect(gripRevealed: grip), handle)
                            XCTAssertEqual(g.liveRect(gripRevealed: grip), expanded
                                           ? originalNotch(m, g.placement).union(handle)
                                           : originalPill(m, g.placement))
                        }
                    }
                }
            }
        }
    }

    func testCellsAndRoundHandlesMatchTheModelOnEveryEdge() {
        for edge in NotchEdge.allCases {
            let m = model(edge: edge)
            m.requestedScale = 0.7
            if edge == .top {
                m.cutout = CutoutProximity(depth: 38, overlap: 20, atTrailingEnd: true, width: 220)
            }
            let g = geometry(m)
            for index in m.snapshots.indices {
                let along = m.ringAlong(index: index, in: m.cellWing)
                XCTAssertEqual(g.cellIndex(along: along), index)
            }
            XCTAssertNil(g.cellIndex(along: m.cellWing.lead - 100))
            for point in m.orbHandlePoints {
                let local = g.placement.point(along: m.handleWing.lead + point.x * m.sizeScale,
                                              across: point.y * m.sizeScale)
                XCTAssertTrue(g.isOverHandle(local))
            }
            let grip = g.placement.point(along: m.handleWing.lead + m.gripPoint.x * m.sizeScale,
                                         across: m.gripPoint.y * m.sizeScale)
            XCTAssertTrue(g.isOverGrip(grip))
            let outside = g.placement.point(along: m.handleWing.lead - 1000, across: 1000)
            XCTAssertFalse(g.isOverHandle(outside))
            XCTAssertFalse(g.isOverGrip(outside))
        }
    }

    func testRenderedSecondCellWinsWhenTheLayoutAndHitBandsDisagree() {
        let m = model(edge: .top)
        let g = geometry(m)
        let first = g.placement.point(along: m.ringAlong(index: 0, in: m.cellWing), across: 12)
        XCTAssertEqual(g.cellIndex(at: first), 0)
        m.renderedCellFrames[m.snapshots[1].id] =
            CGRect(x: first.x - 5, y: first.y - 5, width: 10, height: 10)
        XCTAssertEqual(g.cellIndex(at: first), 1)
        XCTAssertNil(g.cellIndex(at: CGPoint(x: -1000, y: -1000)))
        XCTAssertEqual(g.cellIndex(at: first), 1)
    }

    func testCompactHoverIgnoresStaleRenderedFrames() throws {
        let m = model()
        m.compactAIHover = true
        let g = geometry(m)
        let first = g.placement.point(along: m.ringAlong(index: 0, in: m.cellWing), across: 12)
        let middle = try XCTUnwrap(g.compactHoverRect(index: 1))
        m.renderedCellFrames[m.snapshots[1].id] =
            CGRect(x: first.x - 5, y: first.y - 5, width: 10, height: 10)
        XCTAssertEqual(g.cellIndex(at: first), 0)
        XCTAssertEqual(g.compactHoverRect(index: 1), middle)
        let outside = CGPoint(x: -100, y: -100)
        m.renderedCellFrames[m.snapshots[1].id] =
            CGRect(x: outside.x - 5, y: outside.y - 5, width: 10, height: 10)
        XCTAssertNil(g.cellIndex(at: outside))
    }

    func testGripCanBeRevealedAndHiddenWithinTheSameEvaluation() {
        let m = model()
        let g = geometry(m)
        let withoutGrip = g.liveRect(gripRevealed: false)
        let withGrip = g.liveRect(gripRevealed: true)
        XCTAssertNotEqual(withoutGrip, withGrip)
        XCTAssertEqual(g.liveRect(gripRevealed: false), withoutGrip)
        XCTAssertEqual(withGrip, originalNotch(m, g.placement)
                       .union(originalHandle(m, g.placement, grip: true)))
    }

    func testNextEvaluationSeesContentTimeScaleAndSameIdentityScreenChanges() throws {
        let m = model()
        let first = geometry(m)
        let original = try XCTUnwrap(first.tooltipRect(index: 0))
        let originalNotch = first.notchRect
        m.snapshots[0].status = .error("More detail that changes the tooltip height")
        m.sessions["p0"] = (0..<4).map {
            AgentSession(id: "s\($0)", name: "Session", detail: "Task", state: .busy,
                         waitingFor: nil, since: m.now)
        }
        m.now = m.now.addingTimeInterval(60)
        m.requestedScale = 1.3
        m.adopt(screen: Screen(frameValue: CGRect(x: 0, y: -200, width: 2560, height: 1440)))
        let next = geometry(m)
        XCTAssertNotEqual(next.notchRect, originalNotch)
        XCTAssertNotEqual(try XCTUnwrap(next.tooltipRect(index: 0)), original)
        XCTAssertEqual(next.cellWing, m.cellWing)
        XCTAssertEqual(next.notchRect, self.originalNotch(m, next.placement))
        XCTAssertNil(next.tooltipRect(index: -1))
        XCTAssertNil(next.tooltipRect(index: m.snapshots.count))
        m.edge = .top
        m.adopt(screen: Screen(hardwareNotch: HardwareNotch(width: 230, height: 40)))
        m.isExpanded = false
        let folded = geometry(m)
        XCTAssertEqual(folded.liveRect(gripRevealed: false), originalPill(m, folded.placement))
    }

    func testTooltipKeepsItsCardAndGapOnEveryEdge() throws {
        for edge in NotchEdge.allCases {
            let m = model(edge: edge)
            m.visibleAlongRange = 200...800
            let g = geometry(m)
            let height = NotchLayout.cardHeight(windowCount: 0, sessionCap: m.sessionCap)
            let along = edge.isVertical ? height : NotchLayout.cardWidth
            let across = edge.isVertical ? NotchLayout.cardWidth : height
            let centre = m.tooltipAlong(index: 0, length: along)
            let expected = g.placement.rect(along: centre - along / 2, across: m.notchDrawnDepth,
                                            length: along,
                                            depth: NotchLayout.tailGap + NotchLayout.tailLength + across)
            XCTAssertEqual(try XCTUnwrap(g.tooltipRect(index: 0)), expected)
            XCTAssertEqual(g.tooltipRect(index: 0), expected)
        }
    }

    func testHoverExtensionChangesTheNotchSilhouetteItself() {
        let bounds = CGRect(x: 0, y: 0, width: 50, height: 240)
        var shape = SideNotchShape(edge: .right)
        shape.hoverCentre = 120
        shape.hoverSpan = 74
        shape.hoverFullSpan = 74
        XCTAssertFalse(shape.path(in: bounds).contains(CGPoint(x: -60, y: 120)))

        shape.hoverDepth = 170
        let extended = shape.path(in: bounds)
        XCTAssertTrue(extended.contains(CGPoint(x: -60, y: 120)))
        XCTAssertFalse(extended.contains(CGPoint(x: -60, y: 61)))
        XCTAssertTrue(extended.contains(CGPoint(x: 25, y: 79)))

        shape.hoverCentre = 150
        let moved = shape.path(in: bounds)
        XCTAssertTrue(moved.contains(CGPoint(x: -100, y: 150)))
        XCTAssertFalse(moved.contains(CGPoint(x: -100, y: 90)))
    }

    func testHoverContourCoversTextNearBothNotchEnds() {
        let bounds = CGRect(x: 0, y: 0, width: 50, height: 310)
        for centre in [CGFloat(74), CGFloat(155), CGFloat(236)] {
            var shape = SideNotchShape(edge: .right)
            shape.hoverCentre = centre
            shape.hoverSpan = CompactAIHoverCard.size.height
            shape.hoverFullSpan = CompactAIHoverCard.size.height
            shape.hoverDepth = 170
            let outline = shape.path(in: bounds)
            for y in [centre - 27, centre + 27] {
                XCTAssertTrue(outline.contains(CGPoint(x: -85, y: y)),
                              "The notch must cover the label at \(centre), \(y)")
            }
        }
    }

    func testCompactDollarAllowanceAndWidth() throws {
        let spend = CompactSpendBreakdown(usd: 1_200, pricedTokens: 100, totalTokens: 100)
        XCTAssertEqual(try XCTUnwrap(CompactAllowanceEstimate.calculate(spend: spend, fraction: 0.4, history: [], now: 0).remainingUSD),
                       1_800, accuracy: 0.01)
        XCTAssertNil(CompactAllowanceEstimate.calculate(spend: .init(), fraction: 0, history: [], now: 0).remainingUSD)
        XCTAssertEqual(CompactAllowanceEstimate.calculate(spend: spend, fraction: 1, history: [], now: 0).remainingUSD, 0)
        let snapshot = ProviderSnapshot(id: "fixture", displayName: "Large balance", glyph: .openai,
                                        fidelity: .official, status: .ok, windows: [
            LimitWindow(id: "weekly", label: "Weekly limit", usedFraction: 0.4,
                        money: UsageMoneyBreakdown(currency: "USD", spent: 18_789, remaining: 27_034))
        ])
        XCTAssertGreaterThan(CompactAIHoverCard.size(for: snapshot, edge: .right).width,
                             CompactAIHoverCard.size.width)
    }

    func testCompactHoverRendersFullHeightLabelsInsideTheContour() throws {
        for edge in NotchEdge.allCases {
            let m = model(edge: edge)
            m.compactAIHover = true
            m.surfaceStyle = .solid
            m.snapshots = ["Account One", "Account Two", "Account Three"].map { name in
                ProviderSnapshot(id: "fixture-\(name)", displayName: name, glyph: .openai,
                                 fidelity: .official, status: .ok, windows: [
                                    LimitWindow(id: "weekly", label: "Weekly limit", usedFraction: 0.39,
                                                money: UsageMoneyBreakdown(currency: "USD", spent: 1_234, remaining: 2_345),
                                                resetsAt: m.now.addingTimeInterval(3 * 86_400 + 4 * 3_600))
                                 ])
            }
            let size = m.panelSize
            let scale: CGFloat = 2
            let directory = URL(fileURLWithPath: "/tmp/codenotch-label-preview", isDirectory: true)
            for index in m.snapshots.indices {
                m.hoveredIndex = index
                let g = geometry(m, size: size)
                let card = try XCTUnwrap(g.compactHoverRect(index: index))
                XCTAssertEqual(card.height, CompactAIHoverCard.size.height + 28)
                let renderer = ImageRenderer(content: NotchRootView(model: m)
                    .frame(width: size.width, height: size.height)
                    .environment(\.colorScheme, .dark))
                renderer.scale = scale
                let image = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
                let expectedRenderer = ImageRenderer(content: CompactAIHoverCard(
                    snapshot: m.snapshots[index], edge: edge, drawsBackground: false, now: m.now)
                    .environment(\.colorScheme, .dark))
                expectedRenderer.scale = scale
                let expected = NSBitmapImageRep(cgImage: try XCTUnwrap(expectedRenderer.cgImage))

                func brightPixels(_ bitmap: NSBitmapImageRep, in rect: CGRect) -> Int {
                    let x0 = max(0, Int(rect.minX.rounded(.down)))
                    let y0 = max(0, Int(rect.minY.rounded(.down)))
                    let x1 = min(bitmap.pixelsWide, Int(rect.maxX.rounded(.up)))
                    let y1 = min(bitmap.pixelsHigh, Int(rect.maxY.rounded(.up)))
                    var count = 0
                    guard x0 < x1, y0 < y1 else { return 0 }
                    for y in y0..<y1 {
                        for x in x0..<x1 {
                            if let c = bitmap.colorAt(x: x, y: y),
                               let rgb = c.usingColorSpace(.deviceRGB),
                               rgb.alphaComponent > 0.7,
                               rgb.redComponent + rgb.greenComponent + rgb.blueComponent > 2.0 {
                                count += 1
                            }
                        }
                    }
                    return count
                }
                let textRegion = CGRect(x: 0, y: 0, width: card.width, height: card.height)
                let expectedCount = brightPixels(expected, in: textRegion.applying(CGAffineTransform(scaleX: scale, y: scale)))
                let drawnRegion = textRegion.offsetBy(dx: card.minX, dy: card.minY)
                    .applying(CGAffineTransform(scaleX: scale, y: scale))
                let drawnCount = brightPixels(image, in: drawnRegion)
                XCTAssertGreaterThan(expectedCount, 100)
                XCTAssertGreaterThanOrEqual(Double(drawnCount), Double(expectedCount) * 0.95,
                                            "The complete label should be visible on \(edge) ring \(index)")
                if FileManager.default.fileExists(atPath: directory.path) {
                    try XCTUnwrap(image.representation(using: .png, properties: [:]))
                        .write(to: directory.appendingPathComponent("ring-\(edge)-\(index).png"))
                }
            }
        }
    }

    func testHoverContourStartsAsABulgeAndKeepsItsShapeBetweenRings() {
        let bounds = CGRect(x: 0, y: 0, width: 50, height: 300)
        var shape = SideNotchShape(edge: .right)
        shape.hoverCentre = 150
        shape.hoverFullSpan = 74
        shape.hoverSpan = 18
        shape.hoverDepth = 58
        let shallow = shape.path(in: bounds)
        let thickness = (90...210).filter { shallow.contains(CGPoint(x: -12, y: CGFloat($0))) }.count
        XCTAssertGreaterThan(thickness, 24, "thickness should lead the growing extension")

        shape.hoverSpan = 74
        shape.hoverDepth = 170
        let stationary = shape.path(in: bounds)
        let stationarySpan = (75...225).filter { stationary.contains(CGPoint(x: -60, y: CGFloat($0))) }.count
        shape.hoverCentre = 180
        let travelling = shape.path(in: bounds)
        let travellingSpan = (105...255).filter { travelling.contains(CGPoint(x: -60, y: CGFloat($0))) }.count
        XCTAssertEqual(travellingSpan, stationarySpan, "travel should keep the lobe thickness steady")
    }

    func testCompactLobeWidthInterpolatesWithoutOvershootingBetweenProviders() {
        let bounds = CGRect(x: 0, y: 0, width: 60, height: 330)
        let centres: [CGFloat] = [75, 165, 255]
        let widths: [CGFloat] = [164, 211, 258]
        for source in centres.indices {
            for destination in centres.indices where source != destination {
                var start = SideNotchShape(edge: .right)
                start.hoverSpan = 98
                start.hoverFullSpan = 98
                start.hoverCentre = centres[source]
                start.hoverDepth = widths[source]
                var end = start
                end.hoverCentre = centres[destination]
                end.hoverDepth = widths[destination]
                let initial = start.animatableData
                let delta = end.animatableData - initial
                let growing = widths[destination] > widths[source]
                var lastWidth = widths[source]
                for step in 0...60 {
                    var sample = end
                    var offset = delta
                    offset.scale(by: Double(step) / 60)
                    sample.animatableData = initial + offset
                    let width = -sample.path(in: bounds).boundingRect.minX
                    XCTAssertEqual(width, sample.hoverDepth, accuracy: 0.8)
                    XCTAssertTrue(growing ? width >= lastWidth - 0.8 : width <= lastWidth + 0.8,
                                  "Width should change monotonically on every frame")
                    lastWidth = width
                }
                XCTAssertEqual(lastWidth, widths[destination], accuracy: 0.8)
            }
        }
    }

    func testCompactLobeKeepsCornerProfileDuringTravel() {
        let bounds = CGRect(x: 0, y: 0, width: 60, height: 330)
        let centres: [CGFloat] = [93, 165, 237]
        let widths: [CGFloat] = [164, 211, 258]
        let heights: [CGFloat] = [126, 98, 126]
        let distances: [CGFloat] = [2, 10, 20]
        func cornerProfile(_ shape: SideNotchShape) -> [CGFloat] {
            let path = shape.path(in: bounds)
            let left = path.boundingRect.minX
            let top = shape.hoverCentre - shape.hoverSpan / 2
            let bottom = shape.hoverCentre + shape.hoverSpan / 2
            return distances.flatMap { distance -> [CGFloat] in
                let ys = (0...660).map { CGFloat($0) / 2 }.filter {
                    path.contains(CGPoint(x: left + distance, y: $0))
                }
                guard let first = ys.first, let last = ys.last else {
                    XCTFail("Missing rounded corner"); return [0, 0]
                }
                return [first - top, bottom - last]
            }
        }
        var reference = SideNotchShape(edge: .right)
        reference.hoverCentre = 165
        reference.hoverSpan = 126
        reference.hoverFullSpan = 126
        // Exercise the same direct vertical outline the actual notch uses.
        reference.hoverCornerSpan = CompactAIHoverCard.contourCornerSpan
        reference.bezelJoinRadius = CompactAIHoverCard.bezelJoinRadius
        reference.hoverDepth = 211
        XCTAssertEqual(CompactAIHoverCard.contourCornerSpan, 98)
        XCTAssertEqual(CompactAIHoverCard.bezelJoinRadius, NotchLayout.curlRadius, accuracy: 0.001)
        let expected = cornerProfile(reference)
        for start in centres.indices {
            for end in centres.indices where start != end {
                for step in 0...20 {
                    let progress = CGFloat(step) / 20
                    var shape = reference
                    shape.hoverSpan = heights[start] + (heights[end] - heights[start]) * progress
                    shape.hoverFullSpan = shape.hoverSpan
                    shape.hoverCentre = centres[start] + (centres[end] - centres[start]) * progress
                    shape.hoverDepth = widths[start] + (widths[end] - widths[start]) * progress
                    let actual = cornerProfile(shape)
                    for (value, target) in zip(actual, expected) {
                        XCTAssertEqual(value, target, accuracy: 1,
                                       "Corner changed as the lobe travelled from \(start) to \(end) at step \(step)")
                    }
                }
            }
        }
    }

    func testVerticalLobeNoseRetainsEqualAxisCornerProfile() throws {
        let bounds = CGRect(x: 0, y: 0, width: 80, height: 330)
        // The nose has equal 23.5-point horizontal and vertical turns.
        // Verify the same profile at every position.
        let offsets: [(CGFloat, CGFloat)] = [(1, 12.25), (5, 5), (10, 1.75), (15, 0.5), (24, 0.125)]
        for centre in [CGFloat(102), 165, 228] {
            var shape = SideNotchShape(edge: .right)
            shape.bezelJoinRadius = CompactAIHoverCard.bezelJoinRadius
            shape.hoverCornerSpan = CompactAIHoverCard.contourCornerSpan
            shape.hoverCentre = centre
            shape.hoverFullSpan = 126
            shape.hoverSpan = 126
            shape.hoverDepth = 200
            let path = shape.path(in: bounds)
            let left = path.boundingRect.minX
            for (distance, expected) in offsets {
                let ys = (0...1320).map { CGFloat($0) / 4 }.filter {
                    path.contains(CGPoint(x: left + distance, y: $0))
                }
                let first = try XCTUnwrap(ys.first)
                let last = try XCTUnwrap(ys.last)
                let inset = ((first - (centre - 63)) + ((centre + 63) - last)) / 2
                XCTAssertEqual(inset, expected, accuracy: 1,
                               "Compact corner profile at centre \(centre), distance \(distance)")
            }
        }
    }

    func testCompactLobeEndTransitionsRetainOriginalRailCurveReach() throws {
        let bounds = CGRect(x: 0, y: 0, width: 80, height: 330)
        let gap: CGFloat = 8
        let span: CGFloat = 98
        var shape = SideNotchShape(edge: .right)
        shape.bezelJoinRadius = CompactAIHoverCard.bezelJoinRadius
        shape.hoverCornerSpan = CompactAIHoverCard.contourCornerSpan
        shape.hoverFullSpan = span
        shape.hoverSpan = span
        shape.hoverDepth = 170
        let lead = shape.curlRadius
        let trail = bounds.height - shape.curlRadius
        let corner = min(shape.cornerRadius, bounds.width / 2)
        let shoulder = NotchLayout.ringDiameter * 0.75

        func boundary(_ path: Path, y: CGFloat) throws -> CGFloat {
            try XCTUnwrap((-1700...600).map { CGFloat($0) / 10 }.first {
                path.contains(CGPoint(x: $0, y: y))
            })
        }
        // Close to either end, the old implementation squeezed both axes
        // of the rail corner to only a few points and produced a square step.
        shape.hoverCentre = lead + gap + span / 2
        let upper = shape.path(in: bounds)
        XCTAssertGreaterThan(try boundary(upper, y: lead + gap * 0.02), corner * 0.45)
        XCTAssertLessThan(try boundary(upper, y: lead + gap * 0.98), -shoulder * 0.45)

        shape.hoverCentre = trail - gap - span / 2
        let lower = shape.path(in: bounds)
        XCTAssertGreaterThan(try boundary(lower, y: trail - gap * 0.02), corner * 0.45)
        XCTAssertLessThan(try boundary(lower, y: trail - gap * 0.98), -shoulder * 0.45)
    }

    func testCompactRailEndBridgeDoesNotFormAVerticalStep() throws {
        let bounds = CGRect(x: 0, y: 0, width: 80, height: 330)
        var shape = SideNotchShape(edge: .right)
        shape.bezelJoinRadius = CompactAIHoverCard.bezelJoinRadius
        shape.hoverCornerSpan = CompactAIHoverCard.contourCornerSpan
        shape.hoverFullSpan = 98
        shape.hoverSpan = 98
        shape.hoverDepth = 170
        let rail = shape.railMetrics(depth: bounds.width, length: bounds.height)
        for gap: CGFloat in [2, 4, 8, 12] {
            shape.hoverCentre = rail.leading + gap + 49
            let upper = shape.path(in: bounds)
            func top(_ x: CGFloat) throws -> CGFloat {
                try XCTUnwrap((0...Int(bounds.height * 20)).map { CGFloat($0) / 20 }.first {
                    upper.contains(CGPoint(x: x, y: $0))
                })
            }
            XCTAssertLessThan(abs(try top(-1) - top(1)), 1.2, "Upper end step with gap \(gap)")

            shape.hoverCentre = bounds.height - rail.trailing - gap - 49
            let lower = shape.path(in: bounds)
            func bottom(_ x: CGFloat) throws -> CGFloat {
                try XCTUnwrap((0...Int(bounds.height * 20)).reversed().map { CGFloat($0) / 20 }.first {
                    lower.contains(CGPoint(x: x, y: $0))
                })
            }
            XCTAssertLessThan(abs(try bottom(-1) - bottom(1)), 1.2, "Lower end step with gap \(gap)")
        }
    }

    func testOriginalRailBezelEndsStayFixedThroughHoverTravelAndRetraction() {
        let bounds = CGRect(x: 0, y: 0, width: 68, height: 330)
        var base = SideNotchShape(edge: .right)
        base.bezelHidden = 2
        base.bezelJoinRadius = CompactAIHoverCard.bezelJoinRadius
        base.hoverCornerSpan = CompactAIHoverCard.contourCornerSpan
        let rail = base.railMetrics(depth: bounds.width, length: bounds.height)
        let original = base.path(in: bounds)
        // The bezel-side turn must be exactly the original curve for every
        // position, including intermediate spans during a partial retraction.
        let points = stride(from: rail.corner + 2, to: bounds.width, by: 3).flatMap { x in
            (stride(from: 0.5, to: rail.leading + 2, by: 2).map { CGPoint(x: x, y: $0) }
             + stride(from: bounds.height - rail.trailing - 2, to: bounds.height, by: 2).map { CGPoint(x: x, y: $0) })
        }
        for span: CGFloat in [126, 98, 40, 10, 1] {
            for centre in stride(from: rail.leading + 63, through: bounds.height - rail.trailing - 63, by: 12) {
                var shape = base
                shape.hoverCentre = centre
                shape.hoverFullSpan = 126
                shape.hoverSpan = span
                shape.hoverDepth = span * 1.5
                let path = shape.path(in: bounds)
                XCTAssertTrue(points.allSatisfy { original.contains($0) == path.contains($0) },
                              "Bezel end changed at centre \(centre), span \(span)")
            }
        }
    }

    func testInterruptedCompactLobeRetainsItsContourOnTheFirstFrame() {
        let bounds = CGRect(x: 0, y: 0, width: 60, height: 330)
        var contracting = SideNotchShape(edge: .right)
        contracting.bezelJoinRadius = CompactAIHoverCard.bezelJoinRadius
        contracting.hoverCornerSpan = CompactAIHoverCard.contourCornerSpan
        contracting.hoverCentre = 150
        contracting.hoverFullSpan = 126
        contracting.hoverSpan = 60
        contracting.hoverDepth = 90

        // A new ring has a different position, width and height. SwiftUI
        // supplies the interrupted presentation values as its first frame.
        var reopened = contracting
        reopened.hoverCentre = 237
        reopened.hoverFullSpan = 98
        reopened.hoverSpan = 98
        reopened.hoverDepth = 220
        reopened.animatableData = contracting.animatableData

        XCTAssertEqual(reopened.path(in: bounds), contracting.path(in: bounds))
    }

    func testCompactHoverCardAttachesToTheActiveRingOnEveryEdge() throws {
        for edge in NotchEdge.allCases {
            let m = model(edge: edge)
            let g = geometry(m)
            XCTAssertNil(g.compactHoverRect(index: 0))
            m.compactAIHover = true

            let first = try XCTUnwrap(g.compactHoverRect(index: 0))
            let second = try XCTUnwrap(g.compactHoverRect(index: 1))
            XCTAssertEqual(first.size, CompactAIHoverCard.size)
            XCTAssertEqual(g.tooltipRect(index: 0), first)
            XCTAssertTrue(first.intersects(g.notchRect))
            XCTAssertNotEqual(g.placement.along(of: CGPoint(x: first.midX, y: first.midY)),
                              g.placement.along(of: CGPoint(x: second.midX, y: second.midY)))
        }
    }

    func testHorizontalEndLobesFitTheExistingRail() throws {
        for edge in [NotchEdge.top, .bottom] {
            let m = model(edge: edge)
            m.snapshots.append(ProviderSnapshot(id: "fourth", displayName: "Provider", glyph: .claude,
                                                fidelity: .official, status: .ok, windows: []))
            m.compactAIHover = true
            m.surfaceStyle = .solid
            let g = geometry(m)
            let rail = m.notchShape(for: m.cellWing).railMetrics(
                depth: m.cellWing.depth, length: m.cellWing.length / m.sizeScale)
            let leading = m.cellWing.lead + rail.leading * m.sizeScale
            let trailing = m.cellWing.lead + m.cellWing.length - rail.trailing * m.sizeScale
            for index in m.snapshots.indices {
                let card = try XCTUnwrap(g.compactHoverRect(index: index))
                XCTAssertGreaterThanOrEqual(card.minX, leading - 0.01)
                XCTAssertLessThanOrEqual(card.maxX, trailing + 0.01)
                let ring = m.ringAlong(index: index, in: m.cellWing)
                XCTAssertTrue((card.minX...card.maxX).contains(ring))
            }
        }
    }

    func testEndLobesAlignWithTheOuterBodyEdges() throws {
        let m = model()
        m.compactAIHover = true
        m.surfaceStyle = .solid
        let g = geometry(m)
        let top = try XCTUnwrap(g.compactHoverRect(index: 0))
        let bottom = try XCTUnwrap(g.compactHoverRect(index: m.snapshots.count - 1))
        let rail = m.notchShape(for: m.cellWing).railMetrics(
            depth: m.cellWing.depth, length: m.cellWing.length / m.sizeScale)
        XCTAssertEqual(top.minY, m.cellWing.lead + rail.leading * m.sizeScale, accuracy: 0.01)
        XCTAssertEqual(bottom.maxY, m.cellWing.lead + m.cellWing.length - rail.trailing * m.sizeScale, accuracy: 0.01)
    }

    func testClickTogglesDetailedCardAndAllowsItsInteraction() throws {
        let (controller, _) = try foldedController()
        defer { controller.stop() }
        controller.apply(.edgeHover)
        controller.model.compactAIHover = true
        controller.model.isExpanded = true
        let frame = try XCTUnwrap(controller.panelFrameForTesting)
        let m = controller.model
        let initial = geometry(m, size: frame.size)
        let ring = initial.placement.point(along: m.ringAlong(index: 0, in: m.cellWing),
                                           across: m.notchDrawnDepth / 2)
        let click = CGPoint(x: ring.x, y: frame.height - ring.y)
        let panel = try XCTUnwrap(controller.panelContentViewForTesting?.window as? NotchPanel)
        func press(clickCount: Int) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: click, modifierFlags: [],
                timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 1,
                clickCount: clickCount, pressure: 1))
            panel.sendEvent(event)
        }
        controller.cursorMoved(at: ring)
        XCTAssertEqual(m.hoveredIndex, 0)
        XCTAssertNotNil(initial.compactHoverRect(index: 0))

        try press(clickCount: 1)
        XCTAssertTrue(m.showsDetailedHover(at: 0))
        let detailedGeometry = geometry(m, size: frame.size)
        XCTAssertNil(detailedGeometry.compactHoverRect(index: 0))
        let details = try XCTUnwrap(detailedGeometry.tooltipRect(index: 0))
        controller.cursorMoved(at: CGPoint(x: details.midX, y: details.midY))
        XCTAssertFalse(controller.foldScheduledForTesting)
        XCTAssertEqual(m.hoveredIndex, 0)

        controller.cursorMoved(at: ring)
        try press(clickCount: 2)
        XCTAssertFalse(m.showsDetailedHover(at: 0))
        XCTAssertNotNil(geometry(m, size: frame.size).compactHoverRect(index: 0))
    }

    func testOpeningRefreshesGeometryAfterSynchronousOnLook() throws {
        let controller = NotchWindowController()
        controller.show()
        defer { controller.stop() }
        let frame = try XCTUnwrap(controller.panelFrameForTesting)
        let before = geometry(controller.model, size: frame.size)
        let wake = before.restingRect
        var looks = 0
        controller.onLook = {
            looks += 1
            controller.model.requestedScale = 1.4
            controller.model.snapshots = self.model().snapshots
            controller.relocate()
        }
        controller.cursorMoved(at: CGPoint(x: wake.midX, y: wake.midY))
        XCTAssertTrue(controller.model.isExpanded)
        XCTAssertGreaterThan(looks, 0)
        try assertPublishedLiveRectIsCurrent(controller)
    }

    func testHoverRefreshesGeometryAfterSynchronousOnLook() throws {
        let controller = NotchWindowController()
        controller.model.snapshots = model().snapshots
        controller.model.isExpanded = true
        controller.foldsForFullScreen = false
        controller.show()
        defer { controller.stop() }
        let frame = try XCTUnwrap(controller.panelFrameForTesting)
        let m = controller.model
        let p = NotchPlacement(edge: m.edge, panelSize: frame.size)
        let local = p.point(along: m.ringAlong(index: 0, in: m.cellWing),
                            across: m.notchDepth * m.sizeScale / 2)
        var looks = 0
        controller.onLook = {
            looks += 1
            m.requestedScale = 0.6
            controller.relocate()
        }
        controller.cursorMoved(at: local)
        XCTAssertEqual(looks, 1)
        XCTAssertEqual(m.hoveredIndex, 0)
        try assertPublishedLiveRectIsCurrent(controller)
    }

    // The band around the folded pill reaches past it into other windows, so
    // passing through it on the way to a button there must not open the notch
    // on top of that button. Resting in it still does.
    private func foldedController() throws -> (NotchWindowController, CursorGeometry) {
        let controller = NotchWindowController()
        controller.model.snapshots = model().snapshots
        controller.foldsForFullScreen = false
        controller.mouseButtonHeld = { false }
        controller.show()
        let frame = try XCTUnwrap(controller.panelFrameForTesting)
        XCTAssertFalse(controller.model.isExpanded)
        return (controller, geometry(controller.model, size: frame.size))
    }

    private func bandPoint(_ g: CursorGeometry, _ m: NotchViewModel) -> CGPoint {
        // On the pill's middle, halfway between its far side and the far side
        // of the wake region: in the band, off the pill.
        let along = g.placement.along(of: CGPoint(x: g.restingRect.midX, y: g.restingRect.midY))
        let pillDepth = m.restingDepth * m.sizeScale + m.edgeGap
        return g.placement.point(along: along, across: (pillDepth + m.wakeDepth) / 2)
    }

    func testFreshEdgeContactReanchorsAnAlreadyOpenNotch() throws {
        let previous = UserDefaults.standard.object(forKey: "notchRevealAtCursor")
        UserDefaults.standard.set(true, forKey: "notchRevealAtCursor")
        defer { UserDefaults.standard.set(previous, forKey: "notchRevealAtCursor") }
        let (controller, _) = try foldedController()
        defer { controller.stop() }
        controller.apply(edge: .right)
        controller.apply(.edgeHover)
        controller.usesCaptureAgent = false
        controller.screenshotIsActive = { false }
        let screen = try XCTUnwrap(controller.currentScreen()).frame
        var pointer = CGPoint(x: screen.maxX - 1, y: screen.midY + screen.height * 0.2)
        controller.mouseLocation = { pointer }
        func assertFirstRingAtPointer(file: StaticString = #filePath, line: UInt = #line) throws {
            let frame = try XCTUnwrap(controller.panelFrameForTesting)
            let m = controller.model
            let ring = m.ringAlong(index: 0, in: m.cellWing(in: m.wings), spacing: m.cellSpacing)
            XCTAssertEqual(frame.maxY - ring, pointer.y, accuracy: 1, file: file, line: line)
        }
        controller.cursorMoved()
        XCTAssertTrue(controller.model.isExpanded)
        try assertFirstRingAtPointer()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        let anchor = controller.model.alongOffset
        pointer.y -= 20
        controller.cursorMoved()
        XCTAssertEqual(controller.model.alongOffset, anchor, "Sliding along the rings must keep them still")
        pointer.x -= 100
        controller.cursorMoved()
        pointer = CGPoint(x: screen.maxX - 1, y: screen.midY)
        let oldFrame = controller.panelFrameForTesting
        controller.cursorMoved()
        XCTAssertFalse(controller.model.isExpanded, "Close before relocation")
        XCTAssertEqual(controller.panelFrameForTesting, oldFrame, "A visible body must never jump")
        pointer.y += screen.height * 0.1
        controller.cursorMoved()
        controller.cursorMoved(at: .zero)
        XCTAssertEqual(controller.panelFrameForTesting, oldFrame)
        XCTAssertFalse(controller.model.isExpanded)
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        XCTAssertTrue(controller.model.isExpanded)
        try assertFirstRingAtPointer()
        pointer.x -= 200
        controller.cursorMoved()
        RunLoop.main.run(until: Date().addingTimeInterval(NotchRootView.edgeHoverArcReturn + 0.03))
        XCTAssertFalse(controller.model.isExpanded)
        let closingFrame = controller.panelFrameForTesting
        pointer = CGPoint(x: screen.maxX - 1, y: screen.midY + screen.height * 0.15)
        controller.cursorMoved()
        XCTAssertEqual(controller.panelFrameForTesting, closingFrame)
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        XCTAssertTrue(controller.model.isExpanded)
        try assertFirstRingAtPointer()
    }

    /// Exercise the real controller at display cadence without moving the
    /// system pointer. Capture the hosted view, including intermediate shapes.
    func testRapidRightEdgeContactsRemainAnimatedAndResponsive() throws {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: "notchRevealAtCursor")
        defaults.set(true, forKey: "notchRevealAtCursor")
        defer { defaults.set(previous, forKey: "notchRevealAtCursor") }
        let controller = NotchWindowController()
        defer { controller.stop() }
        controller.assignedScreen = try XCTUnwrap(NSScreen.screens.first)
        let m = controller.model
        m.edge = .right
        m.surfaceStyle = .solid
        m.snapshots = model().snapshots
        controller.mouseButtonHeld = { false }
        controller.foldsForFullScreen = false
        controller.usesCaptureAgent = false
        controller.screenshotIsActive = { false }
        var pointer = CGPoint(x: -100_000, y: -100_000)
        controller.mouseLocation = { pointer }
        controller.apply(.edgeHover)
        controller.show()
        let screen = try XCTUnwrap(controller.currentScreen()).frame
        let view = try XCTUnwrap(controller.panelContentViewForTesting)
        let directory = ProcessInfo.processInfo.environment["CODENOTCH_EDGE_RECORDING_DIRECTORY"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let directory { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        var sequence = 0
        var rows = ["frame,time,phase,pointerY,frameY,expanded,depth"]
        var closingFrame: CGRect?
        let start = ProcessInfo.processInfo.systemUptime
        func sample(_ phase: String) throws -> Int {
            RunLoop.main.run(until: Date().addingTimeInterval(1.0 / 60))
            view.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let bytes = try XCTUnwrap(bitmap.bitmapData)
            let alpha = bitmap.bitmapFormat.contains(.alphaFirst) ? 0 : 3
            let rgb = alpha == 0 ? 1 : 0
            let stride = bitmap.bitsPerPixel / 8
            var depth = 0
            // The fixture uses a black rail and light rings. Ignore the
            // detached handles by sampling the body around its middle.
            let centre = m.slack + m.shapeLength * m.sizeScale / 2
            let ratio = CGFloat(bitmap.pixelsHigh) / view.bounds.height
            let low = max(0, Int((centre - 10) * ratio))
            let high = min(bitmap.pixelsHigh - 1, Int((centre + 10) * ratio))
            if low <= high {
                for x in 0..<bitmap.pixelsWide {
                    var found = false
                    for y in low...high {
                        let pixel = bytes + y * bitmap.bytesPerRow + x * stride
                        if pixel[alpha] > 128 && max(pixel[rgb], pixel[rgb + 1], pixel[rgb + 2]) < 60 {
                            depth = bitmap.pixelsWide - x
                            found = true
                            break
                        }
                    }
                    if found { break }
                }
            }
            let frame = try XCTUnwrap(controller.panelFrameForTesting)
            if !m.isExpanded, let closingFrame {
                XCTAssertEqual(frame, closingFrame, "The panel must stay still throughout its close")
            }
            rows.append("\(sequence),\(ProcessInfo.processInfo.systemUptime - start),\(phase),\(pointer.y),\(frame.minY),\(m.isExpanded),\(depth)")
            if let directory, ProcessInfo.processInfo.environment["CODENOTCH_EDGE_SKIP_IMAGES"] == nil,
               let data = bitmap.representation(using: .png, properties: [:]) {
                try data.write(to: directory.appendingPathComponent(String(format: "%04d.png", sequence)))
            }
            sequence += 1
            return depth
        }
        func contact(_ fraction: CGFloat) {
            pointer.x = screen.maxX - 100
            controller.cursorMoved()
            pointer = CGPoint(x: screen.maxX - 1, y: screen.minY + screen.height * fraction)
            controller.cursorMoved()
            if !m.isExpanded { closingFrame = controller.panelFrameForTesting }
        }
        func waitForReveal(_ phase: String) throws -> TimeInterval {
            let began = ProcessInfo.processInfo.systemUptime
            while !m.isExpanded && ProcessInfo.processInfo.systemUptime - began < 1 {
                _ = try sample(phase)
            }
            return ProcessInfo.processInfo.systemUptime - began
        }
        contact(0.72)
        for _ in 0..<30 { _ = try sample("initial") }
        var latencies: [TimeInterval] = []
        // The first contact starts closing; a second and third arrive before
        // it finishes. They must update the destination without restarting it.
        contact(0.42)
        let oldFrame = controller.panelFrameForTesting
        for fraction: CGFloat in [0.63, 0.48] {
            _ = try sample("burst")
            XCTAssertEqual(controller.panelFrameForTesting, oldFrame)
            contact(fraction)
        }
        latencies.append(try waitForReveal("burst-reveal"))
        for _ in 0..<20 { _ = try sample("settle") }
        for fraction: CGFloat in [0.68, 0.4, 0.6, 0.45, 0.7, 0.5, 0.38, 0.62, 0.46, 0.66, 0.41, 0.58] {
            contact(fraction)
            latencies.append(try waitForReveal("hop"))
            var depths: [Int] = []
            for _ in 0..<16 { depths.append(try sample("open")) }
            XCTAssertGreaterThan(Set(depths).count, 2, "Opening must render intermediate shapes")
            let frame = try XCTUnwrap(controller.panelFrameForTesting)
            let ring = m.ringAlong(index: 0, in: m.cellWing(in: m.wings), spacing: m.cellSpacing)
            XCTAssertEqual(frame.maxY - ring, pointer.y, accuracy: 1)
        }
        // Leaving during a queued move must not produce a delayed ghost reveal.
        contact(0.65)
        pointer.x = screen.maxX - 150
        controller.cursorMoved()
        for _ in 0..<25 { _ = try sample("abandoned") }
        XCTAssertFalse(m.isExpanded)
        if let directory {
            try rows.joined(separator: "\n").write(to: directory.appendingPathComponent("frames.csv"), atomically: true, encoding: .utf8)
            try latencies.map { String(format: "%.4f", $0) }.joined(separator: "\n")
                .write(to: directory.appendingPathComponent("latencies.txt"), atomically: true, encoding: .utf8)
        }
        XCTAssertLessThan(latencies.max() ?? 1, 0.25, "Recontact should not wait for a long spring tail")
    }

    func testEdgeHoverRevealsImmediatelyAcrossTheWiderStrip() throws {
        let (controller, g) = try foldedController()
        defer { controller.stop() }
        controller.apply(.edgeHover)
        controller.apply(sessionActive: true)
        controller.peek(for: 5, focusing: nil)
        XCTAssertTrue(controller.model.isConcealed)

        controller.mouseButtonHeld = { false }
        let center = CGPoint(x: g.restingRect.midX, y: g.restingRect.midY)
        let along = g.placement.along(of: center)
        controller.cursorMoved(at: g.placement.point(along: along, across: 19))
        XCTAssertFalse(controller.model.isExpanded)

        let edge = g.placement.point(along: along, across: 17)
        controller.cursorMoved(at: edge)
        XCTAssertTrue(controller.model.isExpanded)
        XCTAssertFalse(controller.model.isConcealed)

        controller.foldForFullScreen()
        XCTAssertTrue(controller.model.isConcealed)
        if !controller.model.mergesWithCutout {
            XCTAssertEqual(controller.model.notchDepth, 0)
        }
        controller.apply(.onHover)
        XCTAssertFalse(controller.model.isConcealed)
        XCTAssertGreaterThan(controller.model.notchDepth, 0)
    }

    func testQuickSettingsKeepsTheNotchOpenAndUsesTheExistingSettingsAction() throws {
        let (controller, _) = try foldedController()
        defer { controller.stop() }
        let suite = "quick-settings-test-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        controller.model.quickSettingsPreferences = Preferences(defaults: defaults)
        controller.model.surfaceStyle = .solid
        controller.model.onCloseQuickSettings = { [weak controller] in controller?.closeQuickSettings() }
        controller.apply(.edgeHover)
        controller.model.isExpanded = true
        controller.model.hoveredIndex = 0
        controller.toggleQuickSettings()
        XCTAssertTrue(controller.model.quickSettingsOpen)
        XCTAssertNil(controller.model.hoveredIndex)
        let frame = try XCTUnwrap(controller.panelFrameForTesting)
        let g = geometry(controller.model, size: frame.size)
        XCTAssertTrue(CGRect(origin: .zero, size: frame.size).contains(g.quickSettingsRect))
        controller.cursorMoved(at: CGPoint(x: -100, y: -100))
        XCTAssertTrue(controller.model.quickSettingsOpen)
        XCTAssertTrue(controller.model.isExpanded)
        XCTAssertFalse(controller.foldScheduledForTesting)

        let renderer = ImageRenderer(content: NotchRootView(model: controller.model)
            .frame(width: frame.width, height: frame.height)
            .environment(\.colorScheme, .dark))
        renderer.scale = 2
        let image = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
        if FileManager.default.fileExists(atPath: "/tmp/codenotch-label-preview") {
            try XCTUnwrap(image.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: "/tmp/codenotch-label-preview/quick-settings.png"))
        }
        let cashAccounts = ["Account One", "Account Two", "Account Three"].map { name in
            ProviderSnapshot(id: "fixture-\(name)", displayName: name, glyph: .openai,
                             fidelity: .official, status: .ok, windows: [
                LimitWindow(id: "weekly", label: "Weekly", usedFraction: 0.4,
                            money: UsageMoneyBreakdown(currency: "USD", spent: 1234, remaining: 2345))
            ])
        }
        let costsRenderer = ImageRenderer(content: QuickSettingsCard(
            preferences: try XCTUnwrap(controller.model.quickSettingsPreferences),
            snapshots: cashAccounts, onClose: {}, onAdvanced: {}, initialTab: .costs)
            .frame(width: QuickSettingsCard.size.width, height: QuickSettingsCard.size.height)
            .background(.black))
        costsRenderer.scale = 2
        let costsImage = NSBitmapImageRep(cgImage: try XCTUnwrap(costsRenderer.cgImage))
        if FileManager.default.fileExists(atPath: "/tmp/codenotch-label-preview") {
            try XCTUnwrap(costsImage.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: "/tmp/codenotch-label-preview/quick-costs.png"))
        }
        var openedAdvanced = false
        controller.onOpenSettings = { openedAdvanced = true }
        controller.openAdvancedSettings()
        XCTAssertTrue(openedAdvanced)
        XCTAssertFalse(controller.model.quickSettingsOpen)

        let preferences = try XCTUnwrap(controller.model.quickSettingsPreferences)
        QuickSettingsCard.Reading.left.select(in: preferences)
        QuickSettingsCard.selectSize(.small, in: preferences)
        XCTAssertTrue(preferences.showsNotchReadings)
        XCTAssertTrue(preferences.showsRemainingInNotch)
        XCTAssertEqual(preferences.notchSize, .small)
        QuickSettingsCard.Reading.hidden.select(in: preferences)
        XCTAssertFalse(preferences.showsNotchReadings)
        XCTAssertEqual(QuickSettingsCard.Reading.selected(in: preferences), .hidden)
        QuickSettingsCard.Reading.used.select(in: preferences)
        XCTAssertTrue(preferences.showsNotchReadings)
        XCTAssertFalse(preferences.showsRemainingInNotch)

    }

    func testQuickSettingsClearsTextBeforeRetractingAndRevealingRings() async throws {
        let (controller, _) = try foldedController()
        // This test drives the phase transitions itself; outside clicks on
        // the developer's desktop must not close the fixture panel.
        controller.stop()
        defer { controller.stop() }
        let suite = "quick-settings-motion-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        controller.model.quickSettingsPreferences = preferences
        controller.model.surfaceStyle = .solid
        controller.apply(.edgeHover)
        controller.toggleQuickSettings()
        let newSize: NotchSize = preferences.notchSize == .small ? .large : .small
        QuickSettingsCard.selectSize(newSize, in: preferences)
        XCTAssertEqual(preferences.notchSize, newSize)
        XCTAssertTrue(controller.model.quickSettingsOpen)
        controller.apply(.onHover)
        XCTAssertTrue(controller.model.quickSettingsOpen)
        XCTAssertTrue(controller.model.isExpanded)
        controller.apply(.edgeHover)
        XCTAssertTrue(controller.model.quickSettingsOpen)
        XCTAssertTrue(controller.model.isExpanded)
        controller.closeQuickSettings()

        XCTAssertEqual(controller.model.quickSettingsPhase, .clearingText)
        XCTAssertTrue(controller.model.quickSettingsPhase.isExpanded)
        XCTAssertTrue(controller.model.quickSettingsPhase.showsSurface)
        XCTAssertFalse(controller.model.quickSettingsOpen)
        XCTAssertEqual(preferences.notchSize, newSize)
        controller.cursorMoved(at: CGPoint(x: -100, y: -100))
        XCTAssertFalse(controller.foldScheduledForTesting)

        let frame = try XCTUnwrap(controller.panelFrameForTesting)
        let rect = geometry(controller.model, size: frame.size).quickSettingsRect
        let renderer = ImageRenderer(content: NotchRootView(model: controller.model)
            .frame(width: frame.width, height: frame.height)
            .environment(\.colorScheme, .dark))
        renderer.scale = 2
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
        // The formerly text-filled centre is now opaque black before the
        // outline moves; no part of the settings card can float over desktop.
        let pixel = try XCTUnwrap(bitmap.colorAt(x: Int(rect.midX * 2), y: Int(rect.midY * 2)))
        let rgb = try XCTUnwrap(pixel.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(rgb.alphaComponent, 0.99)
        XCTAssertLessThan(rgb.redComponent + rgb.greenComponent + rgb.blueComponent, 0.03)

        try await Task.sleep(for: .milliseconds(130))
        XCTAssertEqual(controller.model.quickSettingsPhase, .retracting)
        XCTAssertFalse(controller.model.quickSettingsPhase.isExpanded)
        XCTAssertTrue(controller.model.quickSettingsPhase.showsSurface)
        XCTAssertEqual(preferences.notchSize, newSize)
        try await Task.sleep(for: .milliseconds(220))
        XCTAssertTrue(controller.model.quickSettingsActive)
        try await Task.sleep(for: .milliseconds(220))
        XCTAssertEqual(controller.model.quickSettingsPhase, .closed)
        XCTAssertFalse(controller.model.quickSettingsPhase.showsSurface)
        XCTAssertEqual(preferences.notchSize, newSize)

        // A quick second gear press during closing should cancel that close.
        controller.toggleQuickSettings()
        controller.closeQuickSettings()
        controller.toggleQuickSettings()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(controller.model.quickSettingsOpen)
    }

    func testScreenshotSelectionDoesNotRequireToolbarOrCursorShape() {
        let screens = [CGSize(width: 1800, height: 1182)]
        XCTAssertTrue(CaptureUIVisibility.isCaptureSurface(layer: 24, size: screens[0], screens: screens))
        XCTAssertTrue(CaptureUIVisibility.isCaptureSurface(layer: 1499, size: CGSize(width: 800, height: 90), screens: screens))
        XCTAssertFalse(CaptureUIVisibility.isCaptureSurface(layer: 0, size: screens[0], screens: screens))
        XCTAssertFalse(CaptureUIVisibility.isCaptureSurface(layer: 24, size: CGSize(width: 200, height: 100), screens: screens))
    }

    func testScreenshotRetainsHoverOnlyUntilCaptureUICloses() throws {
        let (controller, _) = try foldedController()
        defer { controller.stop() }
        controller.apply(.edgeHover)
        controller.model.compactAIHover = true
        controller.model.isExpanded = true
        controller.model.hoveredIndex = 0
        var capturing = true
        var time: TimeInterval = 100
        controller.captureClock = { time }
        controller.usesCaptureAgent = false
        controller.screenshotIsActive = { capturing }
        controller.mouseLocation = { CGPoint(x: -500, y: -500) }
        controller.cursorMoved()
        XCTAssertEqual(controller.model.hoveredIndex, 0)
        XCTAssertTrue(controller.model.isExpanded)
        XCTAssertFalse(controller.foldScheduledForTesting)
        XCTAssertTrue(try XCTUnwrap(controller.panelContentViewForTesting?.window).ignoresMouseEvents)

        capturing = false
        time += 1
        controller.cursorMoved()
        XCTAssertNil(controller.model.hoveredIndex)
        XCTAssertTrue(controller.foldScheduledForTesting)
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        XCTAssertFalse(controller.model.isExpanded, "Capture ending must fold without another click")
    }

    func testPanelPointerTrackingRecoversFromLostMouseUp() throws {
        let panel = NotchPanel(contentRect: CGRect(x: 0, y: 0, width: 100, height: 100))
        panel.contentView = NSView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        panel.startsDrag = { _ in true }
        var clicks = 0
        panel.onClick = { _ in clicks += 1 }
        panel.onDrag = { _, _ in }
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: 20, y: 20),
                modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1))
        }
        panel.sendEvent(try event(.leftMouseDown))
        XCTAssertEqual(clicks, 0)
        panel.resetPointerTracking()
        panel.sendEvent(try event(.leftMouseDown))
        panel.sendEvent(try event(.leftMouseUp))
        XCTAssertEqual(clicks, 1)
    }

    func testCaptureAgentCanBeRecognisedWithoutRunningApplicationRegistration() {
        XCTAssertTrue(CaptureUIVisibility.isCaptureOwner(pid: 42, name: "screencaptureui", registered: []))
        XCTAssertTrue(CaptureUIVisibility.isCaptureOwner(pid: 42, name: nil, registered: [42]))
        XCTAssertFalse(CaptureUIVisibility.isCaptureOwner(pid: 43, name: "Finder", registered: [42]))
    }

    func testSelectionStaysOpenWhenCaptureAgentPublishesNoWindow() throws {
        let (controller, _) = try foldedController()
        defer { controller.stop() }
        controller.apply(.edgeHover)
        controller.model.compactAIHover = true
        controller.model.isExpanded = true
        controller.model.hoveredIndex = 0
        var time: TimeInterval = 100
        controller.captureClock = { time }
        controller.usesCaptureAgent = false
        controller.screenshotIsActive = { false }
        controller.mouseLocation = { CGPoint(x: -500, y: -500) }

        controller.screenshotShortcutStarted()
        time += 15
        controller.cursorMoved()
        XCTAssertEqual(controller.model.hoveredIndex, 0)
        XCTAssertTrue(controller.model.isExpanded)
        XCTAssertFalse(controller.foldScheduledForTesting)

        controller.screenshotSelectionEnded()
        XCTAssertNil(controller.model.hoveredIndex)
        XCTAssertTrue(controller.foldScheduledForTesting)
    }

    func testScreenshotShortcutAndTemporarySurfaceGapsKeepHoverOpen() throws {
        let (controller, _) = try foldedController()
        defer { controller.stop() }
        controller.apply(.edgeHover)
        controller.model.compactAIHover = true
        controller.model.isExpanded = true
        controller.model.hoveredIndex = 0
        var time: TimeInterval = 100
        var capturing = false
        controller.captureClock = { time }
        controller.usesCaptureAgent = false
        controller.screenshotIsActive = { capturing }
        controller.mouseLocation = { CGPoint(x: -500, y: -500) }

        controller.screenshotShortcutStarted()
        time += 1
        controller.cursorMoved()
        XCTAssertEqual(controller.model.hoveredIndex, 0, "The capture UI may not have appeared yet")
        capturing = true
        controller.cursorMoved()
        capturing = false
        time += 0.3
        controller.cursorMoved()
        XCTAssertEqual(controller.model.hoveredIndex, 0, "A brief surface gap must not close the card")
        time += 1
        controller.cursorMoved()
        XCTAssertNil(controller.model.hoveredIndex, "The card must close after capture ends")
    }

    func testCompletedScreenshotRechecksPointerEvenWithLingeringOverlay() throws {
        let (controller, _) = try foldedController()
        defer { controller.stop() }
        controller.apply(.edgeHover)
        controller.model.compactAIHover = true
        controller.model.isExpanded = true
        controller.model.hoveredIndex = 0
        controller.usesCaptureAgent = false
        controller.screenshotIsActive = { true }
        controller.mouseLocation = { CGPoint(x: -500, y: -500) }
        controller.cursorMoved()
        XCTAssertFalse(controller.foldScheduledForTesting)

        controller.screenshotSelectionEnded()
        XCTAssertTrue(controller.foldScheduledForTesting)
        XCTAssertNil(controller.model.hoveredIndex)

        let frame = try XCTUnwrap(controller.panelFrameForTesting)
        let g = geometry(controller.model, size: frame.size)
        let ring = g.placement.point(along: controller.model.ringAlong(index: 0, in: controller.model.cellWing),
                                     across: controller.model.notchDrawnDepth / 2)
        controller.cursorMoved(at: ring)
        XCTAssertFalse(controller.foldScheduledForTesting)
        XCTAssertTrue(controller.model.isExpanded)
    }

    /// Drives the actual controller and captures its hosted SwiftUI view
    /// without touching the system pointer or bringing a window forward.
    func testRecordSimulatedHoverRetractions() throws {
        // This recording uses a fixed panel frame for its simulated points.
        let previousReveal = UserDefaults.standard.object(forKey: "notchRevealAtCursor")
        UserDefaults.standard.set(false, forKey: "notchRevealAtCursor")
        defer { UserDefaults.standard.set(previousReveal, forKey: "notchRevealAtCursor") }
        let controller = NotchWindowController()
        defer { controller.stop() }
        let m = controller.model
        m.edge = .right
        m.compactAIHover = true
        m.surfaceStyle = .solid
        m.snapshots = [123, 12_345, 0].enumerated().map { index, amount in
            ProviderSnapshot(id: "fixture-\(index)", displayName: "Account \(index + 1)", glyph: .openai,
                fidelity: .official, status: .ok, windows: [
                    LimitWindow(id: "weekly", label: "Weekly", usedFraction: 0.4,
                        money: .init(currency: "USD", spent: Double(amount), remaining: Double(amount * 2)),
                        resetsAt: m.now.addingTimeInterval(86_400))
                ])
        }
        controller.mouseButtonHeld = { false }
        controller.foldsForFullScreen = false
        var pointer = CGPoint(x: -100_000, y: -100_000)
        controller.mouseLocation = { pointer }
        controller.apply(.edgeHover)
        controller.show()
        let window = try XCTUnwrap(controller.panelContentViewForTesting)
        let frame = try XCTUnwrap(controller.panelFrameForTesting)
        let directory = ProcessInfo.processInfo.environment["CODENOTCH_HOVER_RECORDING_DIRECTORY"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
        let recordingPhases = ProcessInfo.processInfo.environment["CODENOTCH_HOVER_RECORDING_PHASES"]
            .map { Set($0.split(separator: ",")) }


        func move(to local: CGPoint) {
            pointer = CGPoint(x: frame.minX + local.x, y: frame.maxY - local.y)
            controller.cursorMoved()
        }
        func ring(_ index: Int) -> CGPoint {
            let g = geometry(m, size: frame.size)
            return g.placement.point(along: m.ringAlong(index: index, in: m.cellWing),
                                     across: m.notchDrawnDepth / 2)
        }
        let outside = CGPoint(x: -1000, y: -1000)
        var records: [(String, NSBitmapImageRep)] = []
        var exitDepths: [String: [Int]] = [:]
        var returnSamples: [String: [(depth: Int, centre: Int?)]] = [:]

        // The capture is an 8-bit RGBA bitmap. Read its bytes directly rather
        // than allocating an NSColor for every sampled pixel.
        func silhouette(_ bitmap: NSBitmapImageRep) throws -> (depth: Int, centre: Int?) {
            XCTAssertEqual(bitmap.bitsPerSample, 8)
            XCTAssertEqual(bitmap.samplesPerPixel, 4)
            XCTAssertFalse(bitmap.isPlanar)
            let bytes = try XCTUnwrap(bitmap.bitmapData)
            let alphaFirst = bitmap.bitmapFormat.contains(.alphaFirst)
            let alphaIndex = alphaFirst ? 0 : 3
            let rgbIndex = alphaFirst ? 1 : 0
            let premultiplied = !bitmap.bitmapFormat.contains(.alphaNonpremultiplied)
            let rowBytes = bitmap.bytesPerRow
            let pixelBytes = bitmap.bitsPerPixel / 8
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 4) {
                for y in stride(from: 0, to: bitmap.pixelsHigh, by: 4) {
                    let pixel = bytes + y * rowBytes + x * pixelBytes
                    let alpha = Int(pixel[alphaIndex])
                    guard alpha > 64 else { continue }
                    let limit = (premultiplied ? alpha : 255) * 2 / 5
                    if max(Int(pixel[rgbIndex]), Int(pixel[rgbIndex + 1]), Int(pixel[rgbIndex + 2])) < limit {
                        // Measure the lobe at its nose, a few pixels inside
                        // the contour, so the gear and ring stack do not
                        // influence the along-axis reading.
                        let noseX = min(bitmap.pixelsWide - 1, x + 8)
                        var first: Int?
                        var last: Int?
                        for row in stride(from: 0, to: bitmap.pixelsHigh, by: 4) {
                            let nose = bytes + row * rowBytes + noseX * pixelBytes
                            let opacity = Int(nose[alphaIndex])
                            let threshold = (premultiplied ? opacity : 255) * 2 / 5
                            if opacity > 64,
                               max(Int(nose[rgbIndex]), Int(nose[rgbIndex + 1]), Int(nose[rgbIndex + 2])) < threshold {
                                if first == nil { first = row }
                                last = row
                            }
                        }
                        let centre = first.flatMap { start in last.map { (start + $0) / 2 } }
                        return (bitmap.pixelsWide - x, centre)
                    }
                }
            }
            return (0, nil)
        }

        func capture(_ phase: String, frames: Int) throws {
            for index in 0..<frames {
                RunLoop.main.run(until: Date().addingTimeInterval(1.0 / 60.0))
                window.layoutSubtreeIfNeeded()
                let bitmap = try XCTUnwrap(window.bitmapImageRepForCachingDisplay(in: window.bounds))
                window.cacheDisplay(in: window.bounds, to: bitmap)
                if phase == "05-rapid-exit" || phase == "07-steady-exit" {
                    exitDepths[phase, default: []].append(try silhouette(bitmap).depth)
                }
                if ["12-interrupted-lobe-fold", "13-return-bottom", "17-return-top"].contains(phase) {
                    returnSamples[phase, default: []].append(try silhouette(bitmap))
                }
                if directory != nil,
                   recordingPhases.map({ $0.contains(phase.prefix(2)) }) ?? true {
                    records.append((String(format: "%@-%03d", phase, index), bitmap))
                }
            }
        }
        let folded = geometry(m, size: frame.size)
        let wake = folded.placement.point(along: folded.pillRect.midY, across: 1)
        move(to: wake)
        XCTAssertTrue(m.isExpanded)
        move(to: ring(0))
        XCTAssertEqual(m.hoveredIndex, 0)
        try capture("01-open-top", frames: 36)
        move(to: ring(1))
        XCTAssertEqual(m.hoveredIndex, 1)
        try capture("02-travel-middle", frames: 5)
        move(to: ring(2))
        XCTAssertEqual(m.hoveredIndex, 2)
        try capture("03-travel-bottom", frames: 5)
        move(to: ring(0))
        XCTAssertEqual(m.hoveredIndex, 0)
        try capture("04-travel-top", frames: 5)
        move(to: outside)
        XCTAssertNil(m.hoveredIndex)
        XCTAssertTrue(m.isExpanded)
        try capture("05-rapid-exit", frames: 48)
        XCTAssertTrue(m.isConcealed)

        move(to: wake)
        move(to: ring(2))
        XCTAssertEqual(m.hoveredIndex, 2)
        try capture("06-open-bottom", frames: 36)
        move(to: outside)
        try capture("07-steady-exit", frames: 48)
        XCTAssertTrue(m.isConcealed)
        // Interrupt a fast sweep while the lobe is still retracting, then
        // repeat with a return during the body fold itself.
        move(to: wake)
        move(to: ring(1))
        try capture("08-reentry-start-middle", frames: 36)
        move(to: ring(2))
        try capture("09-quick-bottom", frames: 3)
        move(to: ring(0))
        try capture("10-quick-top", frames: 3)
        move(to: ring(1))
        try capture("11-quick-middle", frames: 3)
        move(to: outside)
        try capture("12-interrupted-lobe-fold", frames: 4)
        XCTAssertTrue(m.isExpanded)
        move(to: ring(2))
        XCTAssertEqual(m.hoveredIndex, 2)
        try capture("13-return-bottom", frames: 20)
        move(to: ring(0))
        try capture("14-quick-top", frames: 3)
        move(to: ring(1))
        try capture("15-quick-middle", frames: 3)
        move(to: outside)
        try capture("16-interrupted-body-fold", frames: 15)
        // Reenter the wake strip before the spring has finished folding.
        move(to: wake)
        if m.isExpanded {
            move(to: ring(0))
            XCTAssertEqual(m.hoveredIndex, 0)
        }
        try capture("17-return-top", frames: 36)
        XCTAssertTrue(m.isExpanded)
        move(to: outside)
        try capture("18-final-exit", frames: 48)
        XCTAssertTrue(m.isConcealed)

        // A full end-to-end sweep in both directions, including the frames
        // immediately before the lobe merges into the rail's end.
        move(to: wake)
        move(to: ring(0))
        try capture("19-top-settled", frames: 30)
        move(to: ring(2))
        try capture("20-top-to-bottom", frames: 25)
        XCTAssertEqual(m.hoveredIndex, 2)
        move(to: ring(0))
        try capture("21-bottom-to-top", frames: 25)
        XCTAssertEqual(m.hoveredIndex, 0)
        move(to: outside)
        try capture("22-settled-exit", frames: 48)
        XCTAssertTrue(m.isConcealed)

        // The final samples must be empty and the depth must only decrease.
        for phase in ["05-rapid-exit", "07-steady-exit"] {
            let depths = try XCTUnwrap(exitDepths[phase])
            XCTAssertGreaterThan(depths.first ?? 0, 0, phase)
            XCTAssertGreaterThan(Set(depths.filter { $0 > 0 }).count, 4, phase)
            XCTAssertEqual(depths.last, 0, phase)
            for (previous, next) in zip(depths, depths.dropFirst()) {
                XCTAssertLessThanOrEqual(next, previous + 4, "\(phase): retraction must not grow again")
            }
        }

        let before = try XCTUnwrap(returnSamples["12-interrupted-lobe-fold"]?.last?.centre)
        let returned = try XCTUnwrap(returnSamples["13-return-bottom"])
        let after = try XCTUnwrap(returned.first?.centre)
        let pixelScale = CGFloat(try XCTUnwrap(window.bitmapImageRepForCachingDisplay(in: window.bounds)).pixelsHigh) / window.bounds.height
        XCTAssertLessThan(abs(CGFloat(after - before)), m.cellPitch * m.sizeScale * pixelScale / 2,
                          "Reentry must resume from the contracting lobe rather than jump rings")
        for phase in ["13-return-bottom", "17-return-top"] {
            let samples = try XCTUnwrap(returnSamples[phase])
            let widths = samples.map(\.depth)
            let low = try XCTUnwrap(widths.indices.min { widths[$0] < widths[$1] })
            for (previous, next) in zip(widths[low...], widths[low...].dropFirst()) {
                XCTAssertGreaterThanOrEqual(next, previous - 4, "\(phase): opening must not oscillate")
            }
            let final = try XCTUnwrap(widths.last)
            XCTAssertLessThanOrEqual(widths.max() ?? 0, final + 4, "\(phase): opening must not overshoot")
        }
        let centres = returned.compactMap(\.centre)
        let destination = try XCTUnwrap(centres.last)
        let first = try XCTUnwrap(centres.first)
        XCTAssertTrue(centres.allSatisfy { $0 >= min(first, destination) - 4 && $0 <= max(first, destination) + 4 },
                      "Reentry must not overshoot the destination ring")

        if let directory {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for (name, bitmap) in records {
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    .write(to: directory.appendingPathComponent(name + ".png"))
            }
        }
    }

    func testFullScreenFoldLetsCompactLobeRetractFirst() throws {
        let (controller, _) = try foldedController()
        defer { controller.stop() }
        controller.apply(.edgeHover)
        controller.model.compactAIHover = true
        controller.model.isExpanded = true
        controller.model.hoveredIndex = 1

        controller.foldForFullScreen()
        XCTAssertTrue(controller.model.isExpanded)
        XCTAssertNil(controller.model.hoveredIndex)
        XCTAssertEqual(controller.model.lastHoveredIndex, 1)
        XCTAssertTrue(controller.foldScheduledForTesting)

        // A repeated app/space notification during the same animation must
        // neither cancel the pending fold nor collapse the body early.
        controller.foldForFullScreen()
        XCTAssertTrue(controller.model.isExpanded)
        XCTAssertTrue(controller.foldScheduledForTesting)
    }

    func testExpandedEdgeHoverTargetsRingAtTheBezel() throws {
        let (controller, _) = try foldedController()
        defer { controller.stop() }
        controller.apply(.edgeHover)
        controller.model.isExpanded = true
        let frame = try XCTUnwrap(controller.panelFrameForTesting)
        let g = geometry(controller.model, size: frame.size)
        let along = controller.model.ringAlong(index: 0, in: controller.model.cellWing)
        let bezel = g.placement.point(along: along, across: 0)
        XCTAssertEqual(g.cellIndex(at: bezel), 0)
        controller.cursorMoved(at: bezel)
        XCTAssertEqual(controller.model.hoveredIndex, 0)
    }

    func testUsageCardHoverSchedulesFoldInRevealAtEdgeMode() throws {
        let (controller, _) = try foldedController()
        defer { controller.stop() }
        controller.apply(.edgeHover)
        controller.model.isExpanded = true
        controller.model.hoveredIndex = 0

        let frame = try XCTUnwrap(controller.panelFrameForTesting)
        let g = geometry(controller.model, size: frame.size)
        let notch = CGPoint(x: g.notchRect.midX, y: g.notchRect.midY)
        let card = try XCTUnwrap(g.tooltipRect(index: 0))
        let cardCenter = CGPoint(x: card.midX, y: card.midY)
        XCTAssertFalse(g.liveRect(gripRevealed: false).contains(cardCenter))

        controller.cursorMoved(at: cardCenter)
        XCTAssertTrue(controller.foldScheduledForTesting)

        controller.cursorMoved(at: notch)
        XCTAssertFalse(controller.foldScheduledForTesting)
    }

    func testFoldedPillOpensOnContact() throws {
        let (controller, g) = try foldedController()
        defer { controller.stop() }
        controller.cursorMoved(at: CGPoint(x: g.restingRect.midX, y: g.restingRect.midY))
        XCTAssertTrue(controller.model.isExpanded)
    }

    func testBandAroundFoldedPillOpensOnlyAfterTheDwell() throws {
        let (controller, g) = try foldedController()
        defer { controller.stop() }
        var now = Date(timeIntervalSinceReferenceDate: 0)
        controller.bandClock = { now }
        let point = bandPoint(g, controller.model)
        XCTAssertTrue(g.pillRect.contains(point))
        XCTAssertFalse(g.restingRect.contains(point))

        controller.cursorMoved(at: point)
        XCTAssertFalse(controller.model.isExpanded, "passing through the band opened the notch")
        now += NotchWindowController.bandDwell / 2
        controller.cursorMoved(at: point)
        XCTAssertFalse(controller.model.isExpanded)
        now += NotchWindowController.bandDwell
        controller.cursorMoved(at: point)
        XCTAssertTrue(controller.model.isExpanded, "resting in the band no longer opens the notch")
    }

    func testLeavingTheBandStartsTheDwellOver() throws {
        let (controller, g) = try foldedController()
        defer { controller.stop() }
        var now = Date(timeIntervalSinceReferenceDate: 0)
        controller.bandClock = { now }
        let point = bandPoint(g, controller.model)
        controller.cursorMoved(at: point)
        controller.cursorMoved(at: CGPoint(x: -500, y: -500))
        now += NotchWindowController.bandDwell * 2
        controller.cursorMoved(at: point)
        XCTAssertFalse(controller.model.isExpanded)
    }

    func testClickInTheBandKeepsTheNotchFoldedUntilThePointerLeaves() throws {
        let (controller, g) = try foldedController()
        defer { controller.stop() }
        var now = Date(timeIntervalSinceReferenceDate: 0)
        controller.bandClock = { now }
        let point = bandPoint(g, controller.model)
        controller.cursorMoved(at: point)
        controller.pointerPressed()
        now += NotchWindowController.bandDwell * 2
        controller.cursorMoved(at: point)
        XCTAssertFalse(controller.model.isExpanded, "a click in the band still opened the notch")

        controller.cursorMoved(at: CGPoint(x: -500, y: -500))
        controller.cursorMoved(at: point)
        now += NotchWindowController.bandDwell * 2
        controller.cursorMoved(at: point)
        XCTAssertTrue(controller.model.isExpanded)
    }

    func testDraggingIntoTheBandKeepsTheNotchFolded() throws {
        let (controller, g) = try foldedController()
        defer { controller.stop() }
        var now = Date(timeIntervalSinceReferenceDate: 0)
        controller.bandClock = { now }
        controller.mouseButtonHeld = { true }
        let point = bandPoint(g, controller.model)
        controller.cursorMoved(at: point)
        now += NotchWindowController.bandDwell * 2
        controller.cursorMoved(at: point)
        XCTAssertFalse(controller.model.isExpanded, "a drag into the band opened the notch over its target")
    }

    // The pill that opens at once and takes clicks is the pill as drawn, on
    // every edge, floating or not; joined to the hardware notch there is no
    // band, so the whole notch is both.
    func testRestingRectIsTheDrawnPillOnEveryEdgeAndStyle() {
        for edge in NotchEdge.allCases {
            for style in [NotchSurfaceStyle.solid, .dock] {
                for joined in [false, true] where !joined || edge == .top {
                    let m = model(edge: edge, expanded: false)
                    m.surfaceStyle = style
                    m.cutout = joined ? CutoutProximity(depth: 38, overlap: 12, width: 220) : nil
                    let g = geometry(m)
                    if m.mergesWithCutout {
                        XCTAssertEqual(g.restingRect, g.pillRect, "\(edge) \(style)")
                    } else {
                        assertSameRect(g.restingRect, g.notchRect, "\(edge) \(style)")
                        XCTAssertTrue(g.pillRect.contains(g.restingRect), "\(edge) \(style)")
                    }
                    XCTAssertEqual(g.clickRect(gripRevealed: false), g.restingRect)
                    m.isExpanded = true
                    let open = geometry(m)
                    XCTAssertEqual(open.clickRect(gripRevealed: true), open.liveRect(gripRevealed: true))
                }
            }
        }
    }

    // The two are built from the same lengths along different paths, so they
    // can differ in the last bits of a CGFloat.
    private func assertSameRect(_ a: CGRect, _ b: CGRect, _ message: String,
                                file: StaticString = #filePath, line: UInt = #line) {
        for (x, y) in [(a.minX, b.minX), (a.minY, b.minY), (a.width, b.width), (a.height, b.height)] {
            XCTAssertEqual(x, y, accuracy: 0.001, message, file: file, line: line)
        }
    }

    func testFoldedNotchTakesClicksOnlyOnThePill() throws {
        let (controller, g) = try foldedController()
        defer { controller.stop() }
        let hosting = try XCTUnwrap(controller.panelContentViewForTesting?.subviews.first
                                   as? NotchHostingView<NotchRootView>)
        controller.cursorMoved(at: bandPoint(g, controller.model))
        XCTAssertEqual(hosting.interactiveRects.first, g.restingRect)
        XCTAssertFalse(g.clickRect(gripRevealed: false).contains(bandPoint(g, controller.model)))
    }

    private func assertPublishedLiveRectIsCurrent(_ controller: NotchWindowController,
                                                 file: StaticString = #filePath, line: UInt = #line) throws {
        let frame = try XCTUnwrap(controller.panelFrameForTesting)
        let hosting = try XCTUnwrap(controller.panelContentViewForTesting?.subviews.first
                                   as? NotchHostingView<NotchRootView>)
        let m = controller.model
        let p = NotchPlacement(edge: m.edge, panelSize: frame.size)
        let expected = originalNotch(m, p).union(originalHandle(m, p, grip: false))
        XCTAssertEqual(hosting.interactiveRects.first, expected, file: file, line: line)
    }

    #if DEBUG
    func testOneEvaluationReusesWingsAndReducesCardBudgetTraversals() {
        let m = model()
        let p = NotchPlacement(edge: m.edge, panelSize: m.panelSize)
        let outside = CGPoint(x: -1000, y: -1000)
        let oldWings = m.wingEvaluationCount
        let oldCards = m.cardHeightEvaluationCount
        // An expanded, unhovered outside-pointer callback: live check, handle
        // check, then the same live region for AppKit's event mask.
        _ = originalNotch(m, p).union(originalHandle(m, p, grip: false))
        _ = m.isOnOrbHandle(along: (p.along(of: outside) - m.handleWing.lead) / m.sizeScale,
                           across: p.across(of: outside) / m.sizeScale)
        _ = originalNotch(m, p).union(originalHandle(m, p, grip: false))
        let legacyWings = m.wingEvaluationCount - oldWings
        let legacyCards = m.cardHeightEvaluationCount - oldCards
        let newWings = m.wingEvaluationCount
        let newCards = m.cardHeightEvaluationCount
        let g = CursorGeometry(model: m, placement: p)
        _ = g.liveRect(gripRevealed: false)
        _ = g.isOverHandle(outside)
        _ = g.liveRect(gripRevealed: false)
        let reusedWings = m.wingEvaluationCount - newWings
        let reusedCards = m.cardHeightEvaluationCount - newCards
        XCTAssertEqual(reusedWings, 1)
        XCTAssertLessThan(reusedWings, legacyWings)
        XCTAssertLessThan(reusedCards, legacyCards)
    }

    // The evaluation was thrown away and rebuilt whenever the notch had been
    // folded, so a pointer passing near a notch that stayed folded measured
    // it twice per event. Only opening calls onLook; staying folded changes
    // nothing the first evaluation read.
    func testPointerNearTheFoldedNotchMeasuresItOnce() throws {
        let (controller, g) = try foldedController()
        defer { controller.stop() }
        let frame = try XCTUnwrap(controller.panelFrameForTesting)
        // Inside the panel, in its far corner: clear of everything that wakes it.
        let near = CGPoint(x: frame.width - 2, y: frame.height - 2)
        XCTAssertFalse(g.pillRect.contains(near))
        controller.cursorMoved(at: near)
        let before = controller.model.wingEvaluationCount
        controller.cursorMoved(at: near)
        XCTAssertFalse(controller.model.isExpanded)
        XCTAssertEqual(controller.model.wingEvaluationCount - before, 1)
    }

    // Out past the panel the pointer cannot reach anything the folded notch
    // wakes on, so there is nothing to measure — and with a notch on every
    // display, every mouse event is out past all of them but one.
    func testPointerAwayFromTheFoldedNotchDoesNotMeasureIt() throws {
        let (controller, _) = try foldedController()
        defer { controller.stop() }
        let frame = try XCTUnwrap(controller.panelFrameForTesting)
        controller.cursorMoved(at: CGPoint(x: frame.width + 300, y: frame.height + 300))
        // Establish the folded, click-through precondition independently of
        // the actual pointer position on the developer's desktop.
        controller.panelContentViewForTesting?.window?.ignoresMouseEvents = true
        let before = controller.model.wingEvaluationCount
        controller.cursorMoved(at: CGPoint(x: frame.width + 400, y: frame.height + 400))
        controller.cursorMoved(at: CGPoint(x: -400, y: -400))
        XCTAssertFalse(controller.model.isExpanded)
        XCTAssertEqual(controller.model.wingEvaluationCount - before, 0)
    }
    #endif

    // What lets an event out past the panel skip measuring a folded notch:
    // nothing the folded notch wakes on or takes clicks on reaches past it.
    func testFoldedHitRegionsStayInsideThePanel() {
        let cutouts: [CutoutProximity?] = [nil,
                                           CutoutProximity(depth: 38, overlap: 12, width: 220),
                                           CutoutProximity(depth: 38, overlap: 20, atTrailingEnd: true, width: 220),
                                           CutoutProximity(depth: 38, overlap: -5, width: 220, joined: false)]
        for edge in NotchEdge.allCases {
            for style in [NotchSurfaceStyle.solid, .dock] {
                for scale in [CGFloat(0.6), 1, 1.4] {
                    for cutout in cutouts where cutout == nil || edge == .top {
                        let m = model(edge: edge, expanded: false)
                        m.surfaceStyle = style
                        m.requestedScale = scale
                        m.cutout = cutout
                        let g = geometry(m)
                        let panel = CGRect(origin: .zero, size: m.panelSize)
                        let label = "\(edge) \(style) \(scale) \(String(describing: cutout))"
                        XCTAssertTrue(panel.contains(g.pillRect), label)
                        XCTAssertTrue(panel.contains(g.restingRect), label)
                    }
                }
            }
        }
    }
}
