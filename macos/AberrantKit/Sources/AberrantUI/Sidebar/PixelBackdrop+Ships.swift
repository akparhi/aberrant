import Foundation

extension PixelBackdrop {
    /// `fighters` in `backdrop.json`; the flight model is in its `note`.
    struct ShipRules: Decodable {
        struct Frame: Decodable {
            let cells: [String]
            let engine: [[Int]]
            let streak: Int
        }

        struct Nav: Decodable {
            let key: String
            let period: TimeInterval
            let on: TimeInterval
            let off: String?
        }

        struct Directions: Decodable {
            let ltr: Double
            let rtl: Double
        }

        struct OnBright: Decodable {
            let over: [String]
            let replace: [String: String]
        }

        struct ShipClass: Decodable {
            let name: String
            let wingChance: Double
            /// Replaces the shared legend entries for this class.
            let legend: [String: String]?
            let frames: [Frame]
        }

        struct Lighting: Decodable {
            struct Step: Decodable {
                let within: Int?
                let ink: String
            }

            let moonCol: Int
            let roles: [String: Squadron.Lighting.Role]
            let unlit: String
            let steps: [Step]
            let overhead: Int
        }

        struct Wingman: Decodable {
            let gap: [Int]
            let dy: [Int]
        }

        let minGap: TimeInterval
        let maxGap: TimeInterval
        let duration: [TimeInterval]
        let rows: [Int]
        let enterRows: [Int]
        let angle: [Double]
        let travel: [Int]
        let shrink: [Double]
        let direction: Directions
        let legend: [String: String]
        let nav: Nav?
        let occluders: [String]
        let onBright: OnBright
        /// Several classes, each with a chance of a wingman.
        let classes: [ShipClass]
        let wingman: Wingman
        let lighting: Lighting
    }

    /// A frame as drawn: rows of legend keys facing ltr, with the engine glow and the streak behind it filled in.
    typealias Sprite = [[Character]]

    /// One ship kind, resolved against the scene: its sprites, inks and flight ranges.
    struct Squadron {
        struct Craft {
            let name: String
            let sprites: [Sprite]
            let wingChance: Double
            let legend: [Character: Int]
        }

        /// Lighting by position, from `lighting.note`: role cells take a moon ink stepped by the ship's distance to the moon.
        struct Lighting {
            enum Role: String, Decodable {
                case facet
                case rimFore = "rim-fore"
                case rimAft = "rim-aft"
            }

            let moonColumn: Int
            let roles: [Character: Role]
            let unlit: Character
            /// Nearest first; the last entry has no `within` and covers every farther column.
            let steps: [(within: Int?, ink: Int)]
            let overhead: Int

            /// The ink of a role cell on a ship centred at `column`, or `nil` when `key` is not a role.
            func ink(of key: Character, column: Int, ltr: Bool, legend: [Character: Int]) -> Int? {
                guard let role = roles[key] else { return nil }
                let offset = moonColumn - column
                let distance = abs(offset)
                let lit = (steps.first { $0.within.map { distance <= $0 } ?? true } ?? steps[steps.count - 1]).ink
                let isOverhead = distance <= overhead
                let ahead = ltr ? offset > 0 : offset < 0
                switch role {
                case .facet: return lit
                case .rimFore: return ahead || isOverhead ? lit : legend[unlit]
                case .rimAft: return !ahead || isOverhead ? lit : legend[unlit]
                }
            }
        }

        struct Nav {
            let key: Character
            let off: Character
            let period: TimeInterval
            let on: TimeInterval
        }

        let gap: ClosedRange<TimeInterval>
        let duration: ClosedRange<TimeInterval>
        let rows: ClosedRange<Int>
        let enterRows: ClosedRange<Int>
        let angle: ClosedRange<Double>
        let travel: ClosedRange<Int>
        let shrink: [Double]
        let ltrChance: Double
        let crafts: [Craft]
        let wingmanGap: ClosedRange<Int>
        let wingmanDy: ClosedRange<Int>
        let nav: Nav?
        let lighting: Lighting
        let width: Int
        private let hidden: [[Bool]]
        private let bright: [[Bool]]
        private let brightInk: [Int: Int]

        init(rules: ShipRules, scene: SceneInks) throws {
            gap = try PixelBackdrop.range([rules.minGap, rules.maxGap], "gap")
            duration = try PixelBackdrop.range(rules.duration, "duration")
            rows = try PixelBackdrop.range(rules.rows, "rows")
            enterRows = try PixelBackdrop.range(rules.enterRows, "enterRows")
            angle = try PixelBackdrop.range(rules.angle, "angle")
            travel = try PixelBackdrop.range(rules.travel, "travel")
            guard gap.lowerBound >= PixelBackdrop.minimumInterval, duration.lowerBound >= PixelBackdrop.minimumInterval, angle.lowerBound > 0, angle.upperBound < 90,
                  rules.direction.ltr + rules.direction.rtl > 0, scene.width > 0
            else { throw SceneError(message: "bad ship ranges") }
            shrink = rules.shrink
            ltrChance = rules.direction.ltr / (rules.direction.ltr + rules.direction.rtl)
            width = scene.width
            func key(_ text: String) throws -> Character {
                guard let key = text.first, text.unicodeScalars.count == 1 else { throw SceneError(message: "bad key \(text)") }
                return key
            }
            func legend(_ entries: [String: String]) throws -> [Character: Int] {
                try Dictionary(uniqueKeysWithValues: entries.map { try (key($0), scene.index($1)) })
            }
            let shared = try legend(rules.legend)
            let light = rules.lighting
            let lighting = Lighting(moonColumn: light.moonCol,
                                    roles: try Dictionary(uniqueKeysWithValues: light.roles.map { try (key($0), $1) }),
                                    unlit: try key(light.unlit),
                                    steps: try light.steps.map { (within: $0.within, ink: try scene.index($0.ink)) },
                                    overhead: light.overhead)
            guard lighting.steps.last?.within == nil, shared[lighting.unlit] != nil else { throw SceneError(message: "bad lighting") }
            self.lighting = lighting
            hidden = try scene.mask(rules.occluders)
            bright = try scene.mask(rules.onBright.over)
            brightInk = try Dictionary(uniqueKeysWithValues: rules.onBright.replace.map { try (scene.index($0), scene.index($1)) })
            nav = try rules.nav.map { nav in
                guard let key = nav.key.first, nav.period > 0 else { throw SceneError(message: "bad nav") }
                return Nav(key: key, off: nav.off?.first ?? ".", period: nav.period, on: nav.on)
            }
            crafts = try rules.classes.map { shipClass in
                let legend = try shared.merging(legend(shipClass.legend ?? [:])) { $1 }
                let sprites = try shipClass.frames.map(Self.sprite)
                guard !sprites.isEmpty, sprites.count == rules.shrink.count, sprites.allSatisfy({ !$0.isEmpty && !$0[0].isEmpty }),
                      sprites.joined().joined().allSatisfy({
                          $0 == "." || legend[$0] != nil || lighting.roles[$0] != nil || $0 == rules.nav?.key.first
                      }),
                      legend["G"] != nil
                else { throw SceneError(message: "bad frames in \(shipClass.name)") }
                return Craft(name: shipClass.name, sprites: sprites, wingChance: shipClass.wingChance, legend: legend)
            }
            wingmanGap = try PixelBackdrop.range(rules.wingman.gap, "wingman.gap")
            wingmanDy = try PixelBackdrop.range(rules.wingman.dy, "wingman.dy")
            guard !crafts.isEmpty else { throw SceneError(message: "no ship classes") }
        }

        /// Shifts the hull right by the streak, marks the engine cells `E`, and lays `streak` `S` cells behind each.
        private static func sprite(_ frame: ShipRules.Frame) throws -> Sprite {
            var rows = frame.cells.map { Array(String(repeating: ".", count: max(frame.streak, 0)) + $0) }
            for engine in frame.engine {
                guard engine.count == 2, rows.indices.contains(engine[1]),
                      rows[engine[1]].indices.contains(frame.streak + engine[0])
                else { throw SceneError(message: "engine off the sprite") }
                rows[engine[1]][frame.streak + engine[0]] = "E"
                for k in 0..<max(frame.streak, 0) { rows[engine[1]][k] = "S" }
            }
            return rows
        }

        /// The flight's pixels at `time`, minus the cells the pines hide, lit by position and darkened over the moon.
        func dots(of flight: Flight, at time: TimeInterval) -> [Dot] {
            let navLit = nav.map { (time - flight.start).truncatingRemainder(dividingBy: $0.period) < $0.on } ?? false
            let legend = flight.craft.legend
            return flight.cells(at: time).compactMap { cell in
                var key = cell.key
                if let nav, key == nav.key, !navLit { key = nav.off }
                guard key != ".", hidden.indices.contains(cell.y), hidden[cell.y].indices.contains(cell.x),
                      !hidden[cell.y][cell.x],
                      let ink = lighting.ink(of: key, column: cell.centre, ltr: flight.ltr, legend: legend) ?? legend[key]
                else { return nil }
                return Dot(x: cell.x, y: cell.y, ink: bright[cell.y][cell.x] ? brightInk[ink] ?? ink : ink)
            }
        }
    }

    /// One ship event: a leader and its wingman on one climbing path. The centre moves one column per step from just
    /// off the entry edge; the row only ever climbs. Each member recedes by its own progress: full, mid, tiny, glint, gone.
    struct Flight {
        struct Member {
            let sprites: [Sprite]
            /// Columns behind the leader.
            let lag: Int
            /// Rows below the leader.
            let dy: Int
        }

        struct Cell {
            let x: Int
            let y: Int
            let key: Character
            /// The column of its member's path centre.
            let centre: Int
        }

        let craft: Squadron.Craft
        let members: [Member]
        let ltr: Bool
        let angle: Double
        let startRow: Int
        let steps: Int
        let stepSeconds: TimeInterval
        let start: TimeInterval
        let shrink: [Double]
        let width: Int

        private var slope: Double { tan(angle * .pi / 180) }
        private var half: Int { (members[0].sprites[0][0].count + 1) / 2 }
        private var lastLag: Int { members.map(\.lag).max() ?? 0 }

        /// When the wingman has gone past its final step.
        var end: TimeInterval { start + Double(steps + lastLag + 1) * stepSeconds }

        func step(at time: TimeInterval) -> Int { Int(((time - start) / stepSeconds).rounded(.down)) }

        /// 0 full, 1 mid, 2 tiny, 3 the one-pixel glint: one stage further per shrink threshold passed.
        func stage(at step: Int) -> Int { shrink.filter { Double(step) / Double(steps) >= $0 }.count }

        /// The member's path centre on the grid, mirrored for rtl.
        func centre(of member: Member, at step: Int) -> (x: Int, y: Int) {
            let flown = step - half - 1
            return (ltr ? flown : width - 1 - flown, startRow + member.dy - Int((Double(step) * slope).rounded()))
        }

        func cells(at time: TimeInterval) -> [Cell] {
            members.flatMap { member -> [Cell] in
                let step = step(at: time) - member.lag
                guard step >= 0, step <= steps else { return [] }
                let stage = stage(at: step)
                let sprite: Sprite = stage < member.sprites.count ? member.sprites[stage] : [["G"]]
                let flownCentre = step - half - 1
                let path = centre(of: member, at: step)
                let row = path.y - sprite.count / 2
                return sprite.enumerated().flatMap { dy, line in
                    line.enumerated().compactMap { dx, key -> Cell? in
                        let flown = flownCentre - line.count / 2 + dx
                        return Cell(x: ltr ? flown : width - 1 - flown, y: row + dy, key: key, centre: path.x)
                    }
                }
            }
        }

        func nextChange(after time: TimeInterval) -> TimeInterval {
            guard time >= start else { return start }
            return start + Double(step(at: time) + 1) * stepSeconds
        }
    }

    /// The fighters in the sky, one event at a time: the next waits a gap after the last has gone. Rolled lazily as the
    /// timeline asks, so a paused sky rolls nothing.
    final class ShipSky {
        let squadron: Squadron
        private var random: AnyRandom
        private(set) var flight: Flight?
        private var nextLaunch: TimeInterval?

        init(squadron: Squadron, random: any RandomNumberGenerator = SystemRandomNumberGenerator()) {
            self.squadron = squadron
            self.random = AnyRandom(base: random)
        }

        func flight(at time: TimeInterval) -> Flight? {
            roll(through: time)
            guard let flight, flight.start <= time else { return nil }
            return flight
        }

        func dots(at time: TimeInterval) -> [Dot] {
            guard let flight = flight(at: time) else { return [] }
            return squadron.dots(of: flight, at: time)
        }

        func nextChange(after time: TimeInterval) -> TimeInterval? {
            roll(through: time)
            guard let flight else { return nextLaunch }
            let step = flight.nextChange(after: time)
            guard time >= flight.start, let nav = squadron.nav,
                  flight.members.contains(where: { $0.sprites.joined().joined().contains(nav.key) })
            else { return step }
            let phase = (time - flight.start).truncatingRemainder(dividingBy: nav.period)
            return min(step, time - phase + (phase < nav.on ? nav.on : nav.period))
        }

        private func gap() -> TimeInterval { .random(in: squadron.gap, using: &random) }

        private func roll(through time: TimeInterval) {
            var next = nextLaunch ?? time + gap()
            while true {
                if let current = flight {
                    guard current.end <= time else { break }
                    next = current.end + gap()
                    flight = nil
                }
                // A sky that was paused resumes with a fresh wait instead of replaying missed launches.
                if next < time - squadron.gap.upperBound { next = time + gap() }
                guard next <= time else { break }
                if let launched = launch(squadron, at: next) {
                    flight = launched
                } else {
                    next += gap()
                }
            }
            nextLaunch = next
        }

        /// Rolls one event: a class, maybe a wingman, a direction, a climb angle, a start row, a path length and a visible time.
        /// `nil` when the band leaves the ship no room to climb.
        func launch(_ squadron: Squadron, at start: TimeInterval) -> Flight? {
            let craft = squadron.crafts[Int.random(in: squadron.crafts.indices, using: &random)]
            var members = [Flight.Member(sprites: craft.sprites, lag: 0, dy: 0)]
            if Double.random(in: 0..<1, using: &random) < craft.wingChance {
                members.append(Flight.Member(sprites: craft.sprites,
                                             lag: craft.sprites[0][0].count + Int.random(in: squadron.wingmanGap, using: &random),
                                             dy: Int.random(in: squadron.wingmanDy, using: &random)))
            }
            let angle = Double.random(in: squadron.angle, using: &random)
            let slope = tan(angle * .pi / 180)
            let clearance = members.map { abs($0.dy) + ($0.sprites[0].count + 1) / 2 }.max() ?? 0
            let startRow = min(Int.random(in: squadron.enterRows, using: &random), squadron.rows.upperBound - clearance)
            let room = Int((Double(startRow - squadron.rows.lowerBound - clearance) / slope).rounded(.down))
            let steps = min(Int.random(in: squadron.travel, using: &random), room)
            let ltr = Double.random(in: 0..<1, using: &random) < squadron.ltrChance
            let duration = Double.random(in: squadron.duration, using: &random)
            guard steps > 0, duration / Double(steps) >= PixelBackdrop.minimumInterval / 100 else { return nil }
            return Flight(craft: craft, members: members, ltr: ltr, angle: angle, startRow: startRow, steps: steps,
                          stepSeconds: duration / Double(steps), start: start, shrink: squadron.shrink,
                          width: squadron.width)
        }
    }
}
