import CoreGraphics

struct Coverage {
    let width: Double
    let height: Double

    var area: Double { width * height }

    var label: String {
        "\(width.formatted(.percent.precision(.fractionLength(0)))) W · \(height.formatted(.percent.precision(.fractionLength(0)))) H"
    }

    init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    // Coordinates are normalized within the actual frame, including in portrait modes.
    init?(reference: [CGPoint], candidate: [CGPoint]) {
        guard reference.count == 2, candidate.count == 2 else { return nil }
        let rx = reference[1].x - reference[0].x, ry = reference[1].y - reference[0].y
        let cx = candidate[1].x - candidate[0].x, cy = candidate[1].y - candidate[0].y
        guard abs(rx) >= 0.1, abs(ry) >= 0.1, abs(cx) >= 0.06, abs(cy) >= 0.06,
              rx * cx > 0, ry * cy > 0 else { return nil }
        self.init(width: rx / cx, height: ry / cy)
    }
}

// Register two fixed-camera views with a scale and translation on each axis.
// Desk View uses a different projection and must be compared visually.
enum SceneRegistration {
    private struct Luma {
        static let side = 96
        let values: [UInt8]

        init?(_ image: CGImage) {
            let side = Self.side
            guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue),
                  let data = context.data else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            values = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: side * side))
        }

        func sample(_ x: Double, _ y: Double) -> Double {
            let px = x * Double(Self.side - 1), py = y * Double(Self.side - 1)
            let ix = Int(px), iy = Int(py), dx = px - Double(ix), dy = py - Double(iy)
            let index = iy * Self.side + ix
            let first = Double(values[index]) * (1 - dx) + Double(values[index + 1]) * dx
            let second = Double(values[index + Self.side]) * (1 - dx) + Double(values[index + Self.side + 1]) * dx
            return first * (1 - dy) + second * dy
        }
    }

    private struct Transform {
        var x: Double
        var y: Double
        var dx: Double
        var dy: Double
        var score = -1.0
    }

    static func estimate(reference: CGImage, candidate: CGImage) -> Coverage? {
        guard let first = Luma(reference), let second = Luma(candidate),
              let forward = align(first, to: second), let reverse = align(second, to: first),
              abs(forward.x * reverse.x - 1) < 0.07, abs(forward.y * reverse.y - 1) < 0.07,
              abs(forward.dx * reverse.x + reverse.dx) < 0.035,
              abs(forward.dy * reverse.y + reverse.dy) < 0.035 else { return nil }
        return Coverage(width: (1 / forward.x + reverse.x) / 2,
                        height: (1 / forward.y + reverse.y) / 2)
    }

    private static func align(_ first: Luma, to second: Luma) -> Transform? {
        let coordinates = (-5...5).map { Double($0) * 0.030 }
        let points = coordinates.flatMap { y in
            coordinates.map { x in (x, y, first.sample(x + 0.5, y + 0.5)) }
        }

        func similarity(_ t: Transform, samples: [(Double, Double, Double)]) -> Double {
            var sumA = 0.0, sumB = 0.0, squareA = 0.0, squareB = 0.0, product = 0.0
            var count = 0.0
            for (x, y, a) in samples {
                let tx = 0.5 + x * t.x + t.dx
                let ty = 0.5 + y * t.y + t.dy
                guard (0.01...0.98).contains(tx), (0.01...0.98).contains(ty) else { continue }
                let b = second.sample(tx, ty)
                sumA += a
                sumB += b
                squareA += a * a
                squareB += b * b
                product += a * b
                count += 1
            }
            guard count >= Double(samples.count) * 0.8 else { return -1 }
            let varianceA = squareA - sumA * sumA / count
            let varianceB = squareB - sumB * sumB / count
            guard min(varianceA, varianceB) > count * 36 else { return -1 }
            return (product - sumA * sumB / count) / (varianceA * varianceB).squareRoot()
        }

        var best = Transform(x: 1, y: 1, dx: 0, dy: 0)
        let scales = stride(from: 0.5, through: 2.0, by: 0.125)
        let offsets = stride(from: -0.12, through: 0.12, by: 0.04)
        for x in scales {
            for y in scales {
                for dx in offsets {
                    for dy in offsets {
                        var trial = Transform(x: x, y: y, dx: dx, dy: dy)
                        trial.score = similarity(trial, samples: points)
                        if trial.score > best.score { best = trial }
                    }
                }
            }
        }

        for step in [1.0, 0.5, 0.25] {
            let center = best
            for x in -1...1 {
                for y in -1...1 {
                    for dx in -1...1 {
                        for dy in -1...1 {
                            var trial = Transform(x: center.x + Double(x) * 0.06 * step,
                                                  y: center.y + Double(y) * 0.06 * step,
                                                  dx: center.dx + Double(dx) * 0.02 * step,
                                                  dy: center.dy + Double(dy) * 0.02 * step)
                            trial.score = similarity(trial, samples: points)
                            if trial.score > best.score { best = trial }
                        }
                    }
                }
            }
        }

        // Require agreement away from the registration patch as well.
        let validation = (-10...10).flatMap { row in
            (-10...10).compactMap { col -> (Double, Double, Double)? in
                let x = Double(col) * 0.025, y = Double(row) * 0.025
                guard abs(x) > 0.15 || abs(y) > 0.15 else { return nil }
                return (x, y, first.sample(x + 0.5, y + 0.5))
            }
        }
        guard best.score > 0.86, similarity(best, samples: validation) > 0.80 else { return nil }
        return best
    }
}
