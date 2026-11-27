import Foundation

extension PixelBackdrop {
    /// `backdrop.json`'s `comets`: the rules for shooting stars, which the app rolls at runtime.
    struct CometRules: Decodable {
        struct Directions: Decodable {
            let rtl: Double
            let ltr: Double
        }

        struct Tail: Decodable {
            let length: [Int]
            let head: String
            let inks: [String]
        }

        struct Spawn: Decodable {
            let cols: [Int]
            let rows: [Int]
        }

        struct Avoid: Decodable {
            let col: Int
            let row: Int
            let radius: Double
        }

        let minGap: TimeInterval
        let maxGap: TimeInterval
        let duration: [TimeInterval]
        let angle: [Double]
        let length: [Double]
        /// Weights: rtl falls down-left, ltr down-right.
        let direction: Directions
        let tail: Tail
        let spawn: Spawn
        let avoid: Avoid
        let maxRow: Int
        let occluders: [String]
        let pairChance: Double
        let pairDelay: [TimeInterval]
        let pairAngleJitter: Double
    }

    /// One shooting star. The head moves one column per step; tail pixel k sits where the head was k steps
    /// earlier, so when the head passes the last step the tail drains into it.
    struct Comet {
        enum Ink: Equatable { case head, tail(Int) }

        struct Point: Equatable {
            let x: Int
            let y: Int
        }

        struct Pixel {
            let point: Point
            let ink: Ink
        }

        let start: TimeInterval
        /// The head's cell at each step: one column per step, rows spread evenly (an x-major Bresenham line).
        let path: [Point]
        let stepSeconds: TimeInterval
        let tailLength: Int
        let tailInks: Int

        var end: TimeInterval { start + Double(path.count + tailLength) * stepSeconds }

        func pixels(at time: TimeInterval) -> [Pixel] {
            guard time >= start, time < end else { return [] }
            let current = Int((time - start) / stepSeconds)
            return (0...tailLength).compactMap { k in
                let index = current - k
                guard path.indices.contains(index) else { return nil }
                return Pixel(point: path[index], ink: k == 0 ? .head : .tail((k - 1) * tailInks / tailLength))
            }
        }

        func nextChange(after time: TimeInterval) -> TimeInterval {
            guard time >= start else { return start }
            return start + (((time - start) / stepSeconds).rounded(.down) + 1) * stepSeconds
        }
    }

    /// The comets in flight and the next spawn due, rolled lazily as the timeline asks, so a paused sky rolls nothing.
    /// Follows `cometNote` in `backdrop.json`.
    final class CometSky {
        private let rules: CometRules
        private var random: AnyRandom
        private var comets: [Comet] = []
        private var nextSpawn: TimeInterval?

        init(rules: CometRules, random: any RandomNumberGenerator = SystemRandomNumberGenerator()) {
            self.rules = rules
            self.random = AnyRandom(base: random)
        }

        func comets(at time: TimeInterval) -> [Comet] {
            roll(through: time)
            return comets
        }

        func nextChange(after time: TimeInterval) -> TimeInterval {
            roll(through: time)
            return comets.map { $0.nextChange(after: time) }.min() ?? nextSpawn ?? time + rules.minGap
        }

        private func gap() -> TimeInterval { .random(in: rules.minGap...rules.maxGap, using: &random) }

        private func roll(through time: TimeInterval) {
            comets.removeAll { $0.end <= time }
            // A sky that was paused or hidden resumes with a fresh wait instead of replaying missed comets.
            if nextSpawn.map({ $0 < time - rules.maxGap }) ?? true {
                nextSpawn = time + gap()
            }
            while let start = nextSpawn, start <= time {
                let spawned = spawn(at: start)
                comets += spawned
                nextSpawn = (spawned.map(\.end).max() ?? start) + gap()
                comets.removeAll { $0.end <= time }
            }
        }

        private func spawn(at start: TimeInterval) -> [Comet] {
            let rtl = Double.random(in: 0..<(rules.direction.rtl + rules.direction.ltr), using: &random) < rules.direction.rtl
            let angle = Double.random(in: rules.angle[0]...rules.angle[1], using: &random)
            guard let first = comet(at: start, rtl: rtl, angle: angle) else { return [] }
            guard Double.random(in: 0..<1, using: &random) < rules.pairChance else { return [first] }
            let jitter = Double.random(in: -rules.pairAngleJitter...rules.pairAngleJitter, using: &random)
            let pairAngle = min(max(angle + jitter, rules.angle[0]), rules.angle[1])
            let pairStart = start + TimeInterval.random(in: rules.pairDelay[0]...rules.pairDelay[1], using: &random)
            let second = comet(at: pairStart, rtl: rtl, angle: pairAngle, avoiding: first.path[0])
            return [first] + (second.map { [$0] } ?? [])
        }

        private func comet(at start: TimeInterval, rtl: Bool, angle degrees: Double,
                           avoiding taken: Comet.Point? = nil) -> Comet? {
            let angle = degrees * .pi / 180
            for _ in 0..<50 {
                let col = Int.random(in: rules.spawn.cols[0]...rules.spawn.cols[1], using: &random)
                let row = Int.random(in: rules.spawn.rows[0]...rules.spawn.rows[1], using: &random)
                let fullSteps = (Double.random(in: rules.length[0]...rules.length[1], using: &random) * cos(angle)).rounded()
                let duration = Double.random(in: rules.duration[0]...rules.duration[1], using: &random)
                let tailLength = Int.random(in: rules.tail.length[0]...rules.tail.length[1], using: &random)
                let steps = min(Int(fullSteps), Int((Double(rules.maxRow - row) / tan(angle)).rounded(.down)))
                guard steps > 0, taken != Comet.Point(x: col, y: row) else { continue }
                let path = (0...steps).map { i in
                    Comet.Point(x: col + (rtl ? -i : i), y: row + Int((Double(i) * tan(angle)).rounded()))
                }
                guard path.allSatisfy(clearsMoon) else { continue }
                return Comet(start: start, path: path, stepSeconds: duration / fullSteps, tailLength: tailLength,
                             tailInks: rules.tail.inks.count)
            }
            return nil
        }

        private func clearsMoon(_ point: Comet.Point) -> Bool {
            hypot(Double(point.x - rules.avoid.col), Double(point.y - rules.avoid.row)) > rules.avoid.radius
        }
    }
}

private struct AnyRandom: RandomNumberGenerator {
    var base: any RandomNumberGenerator

    mutating func next() -> UInt64 { base.next() }
}
