import Foundation

extension PixelBackdrop {
    /// A grid cell and the palette index painted on it.
    struct Dot: Equatable {
        let x: Int
        let y: Int
        let ink: Int
    }

    struct SceneError: Error {
        let message: String
    }

    /// The base grid and palette names, which the ambient blocks resolve their ink names and "draw only over" rules against.
    struct SceneInks {
        let names: [String]
        let grid: [[Int]]

        var width: Int { grid.first?.count ?? 0 }

        func index(_ name: String) throws -> Int {
            guard let index = names.firstIndex(of: name) else { throw SceneError(message: "no ink \(name)") }
            return index
        }

        /// `mask[y][x]` is true where the base ink is one of `names`.
        func mask(_ names: [String]) throws -> [[Bool]] {
            let inks = Set(try names.map(index))
            return grid.map { $0.map(inks.contains) }
        }

        func contains(_ x: Int, _ y: Int) -> Bool { grid.indices.contains(y) && grid[y].indices.contains(x) }
    }

    /// The shortest wait the lazy skies accept, so a bad scene can't spin their catch-up loops.
    nonisolated static let minimumInterval: TimeInterval = 0.05

    /// `[min, max]` from the scene; anything else is a bad scene.
    nonisolated static func range<T: Comparable>(_ values: [T], _ name: String) throws -> ClosedRange<T> {
        guard values.count == 2, values[0] <= values[1] else { throw SceneError(message: "bad range \(name)") }
        return values[0]...values[1]
    }

    /// `clouds.drift`: moon wisps that step one column at a time and wrap. Their ink comes from where they are, so they
    /// brighten as they pass the moon.
    struct Drift {
        struct Rules: Decodable {
            struct Wisp: Decodable {
                let row: Int
                let from: Int
                let mask: String
            }

            let stepSeconds: [TimeInterval]
            let direction: String
            let wisps: [Wisp]
            let inkByRow: [String: String]
            let occluders: [String]
        }

        private struct Cell {
            let row: Int
            let column: Int
        }

        let stepSeconds: ClosedRange<TimeInterval>
        /// +1 for ltr, -1 for rtl.
        let step: Int
        let width: Int
        private let cells: [Cell]
        /// `inks[row][x]`; `nil` leaves the cell alone, which is the see-through veil over the moon disc.
        private let inks: [Int: [Int?]]
        private let hidden: [[Bool]]

        init(rules: Rules, scene: SceneInks) throws {
            stepSeconds = try PixelBackdrop.range(rules.stepSeconds, "clouds.drift.stepSeconds")
            guard stepSeconds.lowerBound >= PixelBackdrop.minimumInterval, scene.width > 0, ["ltr", "rtl"].contains(rules.direction) else {
                throw SceneError(message: "bad clouds.drift")
            }
            step = rules.direction == "ltr" ? 1 : -1
            width = scene.width
            hidden = try scene.mask(rules.occluders)
            var inks: [Int: [Int?]] = [:]
            for (key, row) in rules.inkByRow {
                guard let y = Int(key), scene.grid.indices.contains(y), row.count == width else {
                    throw SceneError(message: "bad clouds.drift.inkByRow \(key)")
                }
                inks[y] = try row.map { digit in
                    guard digit != "." else { return nil }
                    guard let ink = Int(String(digit), radix: 36), ink < scene.names.count else {
                        throw SceneError(message: "bad ink in clouds.drift row \(key)")
                    }
                    return ink
                }
            }
            self.inks = inks
            cells = try rules.wisps.flatMap { wisp in
                guard inks[wisp.row] != nil else { throw SceneError(message: "no inks for wisp row \(wisp.row)") }
                return wisp.mask.enumerated().filter { $0.element == "1" }.map { Cell(row: wisp.row, column: wisp.from + $0.offset) }
            }
        }

        func dots(shift: Int) -> [Dot] {
            cells.compactMap { cell in
                let x = ((cell.column + shift) % width + width) % width
                guard !hidden[cell.row][x], let ink = inks[cell.row]?[x] else { return nil }
                return Dot(x: x, y: cell.row, ink: ink)
            }
        }
    }

    /// The wisps' shift, stepped lazily as the timeline asks. A paused sky keeps its shift and steps nothing.
    final class DriftSky {
        let drift: Drift
        private(set) var shift = 0
        private var random: AnyRandom
        private var nextStep: TimeInterval?

        init(drift: Drift, random: any RandomNumberGenerator = SystemRandomNumberGenerator()) {
            self.drift = drift
            self.random = AnyRandom(base: random)
        }

        func shift(at time: TimeInterval) -> Int {
            roll(through: time)
            return shift
        }

        func nextChange(after time: TimeInterval) -> TimeInterval {
            roll(through: time)
            return nextStep ?? time + drift.stepSeconds.lowerBound
        }

        private func roll(through time: TimeInterval) {
            // A sky that was paused resumes with a fresh wait instead of replaying missed steps.
            if nextStep.map({ $0 < time - drift.stepSeconds.upperBound }) ?? true {
                nextStep = time + .random(in: drift.stepSeconds, using: &random)
            }
            while let step = nextStep, step <= time {
                shift = ((shift + drift.step) % drift.width + drift.width) % drift.width
                nextStep = step + .random(in: drift.stepSeconds, using: &random)
            }
        }
    }

    /// `cabin`: a static sprite with a lit window, and a chimney smoke column that swaps between frames.
    struct Cabin {
        struct Rules: Decodable {
            struct Smoke: Decodable {
                let from: [Int]
                let frameSeconds: TimeInterval
                let frames: [[[Int]]]
                let ink: String
                let over: [String]
            }

            let at: [Int]
            let sprite: [String]
            let legend: [String: String]
            let occluders: [String]
            let smoke: Smoke
        }

        let sprite: [Dot]
        let smoke: [[Dot]]
        let frameSeconds: TimeInterval
        /// The cells under the sprite, which fireflies stay off.
        let covers: (x: Range<Int>, y: Range<Int>)

        init(rules: Rules, scene: SceneInks) throws {
            guard rules.at.count == 2, rules.smoke.from.count == 2, rules.smoke.frameSeconds >= PixelBackdrop.minimumInterval, !rules.smoke.frames.isEmpty
            else { throw SceneError(message: "bad cabin") }
            let (left, top) = (rules.at[0], rules.at[1])
            let hidden = try scene.mask(rules.occluders)
            let legend = try rules.legend.mapValues(scene.index)
            sprite = try rules.sprite.enumerated().flatMap { dy, line in
                try line.enumerated().compactMap { dx, key -> Dot? in
                    guard key != "." else { return nil }
                    guard let ink = legend[String(key)] else { throw SceneError(message: "cabin key \(key)") }
                    let (x, y) = (left + dx, top + dy)
                    guard scene.contains(x, y), !hidden[y][x] else { return nil }
                    return Dot(x: x, y: y, ink: ink)
                }
            }
            covers = (left..<left + (rules.sprite.first?.count ?? 0), top..<top + rules.sprite.count)
            let over = try scene.mask(rules.smoke.over)
            let ink = try scene.index(rules.smoke.ink)
            smoke = try rules.smoke.frames.map { frame in
                try frame.compactMap { offset in
                    guard offset.count == 2 else { throw SceneError(message: "bad smoke offset") }
                    let (x, y) = (rules.smoke.from[0] + offset[0], rules.smoke.from[1] + offset[1])
                    return scene.contains(x, y) && over[y][x] ? Dot(x: x, y: y, ink: ink) : nil
                }
            }
            frameSeconds = rules.smoke.frameSeconds
        }

        /// `nil` time is the resting cabin: smoke frame 0.
        func dots(at time: TimeInterval?) -> [Dot] {
            guard let time else { return sprite + smoke[0] }
            let cycle = frameSeconds * Double(smoke.count)
            let phase = time.truncatingRemainder(dividingBy: cycle)
            return sprite + smoke[min(Int((phase < 0 ? phase + cycle : phase) / frameSeconds), smoke.count - 1)]
        }

        func nextChange(after time: TimeInterval) -> TimeInterval {
            ((time / frameSeconds).rounded(.down) + 1) * frameSeconds
        }
    }

    /// `fireflies`: single pixels that light a random pine cell for a moment, then go dark and move.
    struct Fireflies {
        struct Rules: Decodable {
            let count: Int
            let on: [TimeInterval]
            let off: [TimeInterval]
            let rows: [Int]
            let onInks: [String]
            let ink: String
            let fadeInk: String
            let fadeShare: Double
        }

        let count: Int
        let on: ClosedRange<TimeInterval>
        let off: ClosedRange<TimeInterval>
        let ink: Int
        let fadeInk: Int
        let fadeShare: Double
        /// Pine cells inside `rows` and outside the cabin.
        let spots: [(x: Int, y: Int)]

        init(rules: Rules, scene: SceneInks, cabin: Cabin?) throws {
            count = rules.count
            on = try PixelBackdrop.range(rules.on, "fireflies.on")
            off = try PixelBackdrop.range(rules.off, "fireflies.off")
            guard on.lowerBound >= PixelBackdrop.minimumInterval, off.lowerBound >= 0, (0...0.5).contains(rules.fadeShare) else {
                throw SceneError(message: "bad fireflies")
            }
            ink = try scene.index(rules.ink)
            fadeInk = try scene.index(rules.fadeInk)
            fadeShare = rules.fadeShare
            let lit = try scene.mask(rules.onInks)
            let rows = try PixelBackdrop.range(rules.rows, "fireflies.rows").clamped(to: 0...max(scene.grid.count - 1, 0))
            spots = rows.flatMap { y in
                (0..<scene.width).filter { x in
                    lit[y][x] && !(cabin.map { $0.covers.x.contains(x) && $0.covers.y.contains(y) } ?? false)
                }.map { (x: $0, y: y) }
            }
        }
    }

    /// The fireflies' lit spells, rolled lazily as the timeline asks, so a paused sky rolls nothing.
    final class FireflySky {
        private struct Spell {
            let on: TimeInterval
            let off: TimeInterval
            let x: Int
            let y: Int
        }

        let flies: Fireflies
        private var random: AnyRandom
        private var spells: [Spell?]

        init(flies: Fireflies, random: any RandomNumberGenerator = SystemRandomNumberGenerator()) {
            self.flies = flies
            self.random = AnyRandom(base: random)
            spells = Array(repeating: nil, count: flies.spots.isEmpty ? 0 : max(flies.count, 0))
        }

        func dots(at time: TimeInterval) -> [Dot] {
            roll(through: time)
            return spells.compactMap { spell in
                guard let spell, spell.on <= time, time < spell.off else { return nil }
                let share = (time - spell.on) / (spell.off - spell.on)
                let fading = share < flies.fadeShare || share >= 1 - flies.fadeShare
                return Dot(x: spell.x, y: spell.y, ink: fading ? flies.fadeInk : flies.ink)
            }
        }

        func nextChange(after time: TimeInterval) -> TimeInterval? {
            roll(through: time)
            return spells.compactMap { spell -> TimeInterval? in
                guard let spell else { return nil }
                let fade = (spell.off - spell.on) * flies.fadeShare
                return [spell.on, spell.on + fade, spell.off - fade, spell.off].first { $0 > time }
            }.min()
        }

        private func roll(through time: TimeInterval) {
            for index in spells.indices {
                // First wait, or back from a pause: start from a random point so the flies stay out of step.
                if spells[index].map({ $0.off < time - flies.off.upperBound - flies.on.upperBound }) ?? true {
                    spells[index] = spell(from: time, wait: .random(in: 0...flies.off.upperBound, using: &random))
                }
                while let spell = spells[index], spell.off <= time {
                    spells[index] = self.spell(from: spell.off, wait: .random(in: flies.off, using: &random))
                }
            }
        }

        private func spell(from time: TimeInterval, wait: TimeInterval) -> Spell {
            let on = time + wait
            let spot = flies.spots[Int.random(in: flies.spots.indices, using: &random)]
            return Spell(on: on, off: on + .random(in: flies.on, using: &random), x: spot.x, y: spot.y)
        }
    }
}

extension PixelBackdrop {
    /// `moonlight`: the moon's light repaints halo and pine-tip cells one whole ink step at a time; the model is in its `note`.
    struct Moonlight {
        struct Rules: Decodable {
            struct Shimmer: Decodable {
                let count: Int
                let wait: [TimeInterval]
                let hold: [TimeInterval]
                let ladder: [String]
            }

            struct Tips: Decodable {
                let tipInks: [String]
                let maxRow: Int
                let stepSeconds: TimeInterval
                let reach: [Int]
                let nearCols: Int
                let nearInk: String
                let farInk: String
            }

            let modes: [Mode]
            let moon: [Int]
            let haloInks: [String]
            let shimmer: Shimmer
            let tips: Tips

            private enum CodingKeys: String, CodingKey {
                case modes, moon, haloInks
                case shimmer = "B", tips = "D"
            }
        }

        enum Mode: String, Decodable {
            case shimmer = "B"
            case tips = "D"
        }

        /// A halo cell and the ladder ink a twinkle draws there for each direction; `nil` falls off the ladder.
        struct HaloCell {
            let x: Int
            let y: Int
            let brighter: Int?
            let dimmer: Int?
        }

        let modes: [Mode]
        let twinkles: Int
        let wait: ClosedRange<TimeInterval>
        let hold: ClosedRange<TimeInterval>
        let halo: [HaloCell]
        /// The topmost pine cell of each column, down to `maxRow`.
        let tips: [(x: Int, y: Int)]
        let moonColumn: Int
        let stepSeconds: TimeInterval
        let reach: [Int]
        let nearCols: Int
        let nearInk: Int
        let farInk: Int

        init(rules: Rules, scene: SceneInks) throws {
            guard rules.moon.count == 2, rules.tips.stepSeconds >= PixelBackdrop.minimumInterval, !rules.tips.reach.isEmpty else {
                throw SceneError(message: "bad moonlight")
            }
            modes = rules.modes
            twinkles = max(rules.shimmer.count, 0)
            wait = try PixelBackdrop.range(rules.shimmer.wait, "moonlight.B.wait")
            hold = try PixelBackdrop.range(rules.shimmer.hold, "moonlight.B.hold")
            guard wait.lowerBound >= 0, hold.lowerBound >= PixelBackdrop.minimumInterval else {
                throw SceneError(message: "bad moonlight.B")
            }
            let ladder = try rules.shimmer.ladder.map(scene.index)
            let isHalo = try scene.mask(rules.haloInks)
            halo = scene.grid.indices.flatMap { y in
                scene.grid[y].indices.filter { isHalo[y][$0] }.map { x in
                    let rung = ladder.firstIndex(of: scene.grid[y][x])
                    func ink(_ step: Int) -> Int? { rung.flatMap { ladder.indices.contains($0 + step) ? ladder[$0 + step] : nil } }
                    return HaloCell(x: x, y: y, brighter: ink(1), dimmer: ink(-1))
                }
            }
            let isTip = try scene.mask(rules.tips.tipInks)
            tips = (0..<scene.width).compactMap { x in
                scene.grid.indices.first { isTip[$0][x] }.flatMap { $0 <= rules.tips.maxRow ? (x: x, y: $0) : nil }
            }
            moonColumn = rules.moon[0]
            stepSeconds = rules.tips.stepSeconds
            reach = rules.tips.reach
            nearCols = rules.tips.nearCols
            nearInk = try scene.index(rules.tips.nearInk)
            farInk = try scene.index(rules.tips.farInk)
        }

        func tipDots(at time: TimeInterval) -> [Dot] {
            let step = Int((time / stepSeconds).rounded(.down)) % reach.count
            let reach = reach[step < 0 ? step + reach.count : step]
            return tips.compactMap { tip in
                let distance = abs(tip.x - moonColumn)
                guard distance <= reach else { return nil }
                return Dot(x: tip.x, y: tip.y, ink: distance <= nearCols ? nearInk : farInk)
            }
        }

        func nextTipStep(after time: TimeInterval) -> TimeInterval {
            ((time / stepSeconds).rounded(.down) + 1) * stepSeconds
        }
    }

    /// The moonlight's twinkles, rolled lazily as the timeline asks, so a paused sky rolls nothing.
    final class MoonlightSky {
        private struct Twinkle {
            let on: TimeInterval
            let off: TimeInterval
            let ink: Int?
            let x: Int
            let y: Int
        }

        let light: Moonlight
        private var random: AnyRandom
        private var twinkles: [Twinkle?]

        init(light: Moonlight, random: any RandomNumberGenerator = SystemRandomNumberGenerator()) {
            self.light = light
            self.random = AnyRandom(base: random)
            twinkles = Array(repeating: nil, count: light.modes.contains(.shimmer) && !light.halo.isEmpty ? light.twinkles : 0)
        }

        /// Painted in `modes` order, so on a shared cell the later mode wins. `nil` time is the resting scene: no light.
        func dots(at time: TimeInterval?) -> [Dot] {
            guard let time else { return [] }
            roll(through: time)
            return light.modes.flatMap { mode -> [Dot] in
                switch mode {
                case .shimmer:
                    twinkles.compactMap { twinkle in
                        guard let twinkle, twinkle.on <= time, time < twinkle.off, let ink = twinkle.ink else { return nil }
                        return Dot(x: twinkle.x, y: twinkle.y, ink: ink)
                    }
                case .tips: light.tipDots(at: time)
                }
            }
        }

        func nextChange(after time: TimeInterval) -> TimeInterval? {
            roll(through: time)
            let twinkleChanges = twinkles.compactMap { twinkle in twinkle.flatMap { [$0.on, $0.off].first { $0 > time } } }
            let tipChange = light.modes.contains(.tips) ? light.nextTipStep(after: time) : nil
            return (twinkleChanges + [tipChange].compactMap { $0 }).min()
        }

        private func roll(through time: TimeInterval) {
            for index in twinkles.indices {
                // First wait, or back from a pause: start from a random point so the twinkles stay out of step.
                if twinkles[index].map({ $0.off < time - light.wait.upperBound - light.hold.upperBound }) ?? true {
                    twinkles[index] = twinkle(from: time, wait: .random(in: 0...light.wait.upperBound, using: &random))
                }
                while let twinkle = twinkles[index], twinkle.off <= time {
                    twinkles[index] = self.twinkle(from: twinkle.off, wait: .random(in: light.wait, using: &random))
                }
            }
        }

        private func twinkle(from time: TimeInterval, wait: TimeInterval) -> Twinkle {
            let on = time + wait
            let cell = light.halo[Int.random(in: light.halo.indices, using: &random)]
            let ink = Bool.random(using: &random) ? cell.brighter : cell.dimmer
            return Twinkle(on: on, off: on + .random(in: light.hold, using: &random), ink: ink, x: cell.x, y: cell.y)
        }
    }
}
