import Foundation

extension PixelBackdrop {
    /// `cruisers` or `fighters` in `backdrop.json`. Both share the flight model in their `note`.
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

        struct Escort: Decodable {
            struct Slot: Decodable {
                let lag: Int
                let dy: Int
            }

            let frames: [Frame]
            let slots: [Slot]
        }

        struct ShipClass: Decodable {
            let name: String
            let wingChance: Double
            let frames: [Frame]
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
        /// Cruisers: one class, with escorts.
        let frames: [Frame]?
        let escortChance: Double?
        let escortCount: [Int]?
        let escort: Escort?
        /// Fighters: several classes, each with a chance of a wingman.
        let classes: [ShipClass]?
        let wingman: Wingman?
    }

    /// A frame as drawn: rows of legend keys facing ltr, with the engine glow and the streak behind it filled in.
    typealias Sprite = [[Character]]

    /// One ship kind, resolved against the scene: its sprites, inks and flight ranges.
    struct Squadron {
        enum Followers {
            case escorts(chance: Double, count: ClosedRange<Int>, sprites: [Sprite], slots: [(lag: Int, dy: Int)])
            case wingman(chance: Double, gap: ClosedRange<Int>, dy: ClosedRange<Int>)
        }

        struct Craft {
            let name: String
            let sprites: [Sprite]
            let followers: Followers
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
        let nav: Nav?
        let width: Int
        private let legend: [Character: Int]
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
            var legend: [Character: Int] = [:]
            for (key, name) in rules.legend {
                guard let key = key.first, key.unicodeScalars.count == 1 else { throw SceneError(message: "legend \(key)") }
                legend[key] = try scene.index(name)
            }
            self.legend = legend
            hidden = try scene.mask(rules.occluders)
            bright = try scene.mask(rules.onBright.over)
            brightInk = try Dictionary(uniqueKeysWithValues: rules.onBright.replace.map { try (scene.index($0), scene.index($1)) })
            nav = try rules.nav.map { nav in
                guard let key = nav.key.first, nav.period > 0 else { throw SceneError(message: "bad nav") }
                return Nav(key: key, off: nav.off?.first ?? ".", period: nav.period, on: nav.on)
            }
            func sprites(_ frames: [ShipRules.Frame]) throws -> [Sprite] {
                let sprites = try frames.map(Self.sprite)
                guard !sprites.isEmpty, sprites.count == rules.shrink.count, sprites.allSatisfy({ !$0.isEmpty && !$0[0].isEmpty }),
                      sprites.joined().joined().allSatisfy({ $0 == "." || legend[$0] != nil || $0 == rules.nav?.key.first }),
                      legend["G"] != nil
                else { throw SceneError(message: "bad ship frames") }
                return sprites
            }
            if let classes = rules.classes, let wingman = rules.wingman {
                let gap = try PixelBackdrop.range(wingman.gap, "wingman.gap")
                let dy = try PixelBackdrop.range(wingman.dy, "wingman.dy")
                crafts = try classes.map {
                    Craft(name: $0.name, sprites: try sprites($0.frames),
                          followers: .wingman(chance: $0.wingChance, gap: gap, dy: dy))
                }
            } else if let frames = rules.frames, let escort = rules.escort {
                let count = try PixelBackdrop.range(rules.escortCount ?? [0, 0], "escortCount")
                guard count.lowerBound >= 0 else { throw SceneError(message: "bad escortCount") }
                crafts = [Craft(name: "cruiser", sprites: try sprites(frames),
                                followers: .escorts(chance: rules.escortChance ?? 0, count: count,
                                                    sprites: try sprites(escort.frames),
                                                    slots: escort.slots.map { (lag: $0.lag, dy: $0.dy) }))]
            } else {
                throw SceneError(message: "ship block has neither classes nor frames")
            }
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

        /// The flight's pixels at `time`, minus the cells the pines hide, with the lit inks darkened over the moon.
        func dots(of flight: Flight, at time: TimeInterval) -> [Dot] {
            let navLit = nav.map { (time - flight.start).truncatingRemainder(dividingBy: $0.period) < $0.on } ?? false
            return flight.cells(at: time).compactMap { cell in
                var key = cell.key
                if let nav, key == nav.key, !navLit { key = nav.off }
                guard key != ".", hidden.indices.contains(cell.y), hidden[cell.y].indices.contains(cell.x),
                      !hidden[cell.y][cell.x], let ink = legend[key]
                else { return nil }
                return Dot(x: cell.x, y: cell.y, ink: bright[cell.y][cell.x] ? brightInk[ink] ?? ink : ink)
            }
        }
    }

    /// One ship event: a leader and its followers on one climbing path. The centre moves one column per step from just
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
        }

        let craft: String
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

        /// When the last follower has gone past its final step.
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
                let row = centre(of: member, at: step).y - sprite.count / 2
                return sprite.enumerated().flatMap { dy, line in
                    line.enumerated().compactMap { dx, key -> Cell? in
                        let flown = flownCentre - line.count / 2 + dx
                        return Cell(x: ltr ? flown : width - 1 - flown, y: row + dy, key: key)
                    }
                }
            }
        }

        func nextChange(after time: TimeInterval) -> TimeInterval {
            guard time >= start else { return start }
            return start + Double(step(at: time) + 1) * stepSeconds
        }
    }

    /// The ships in the sky. One event at a time across every kind: a launch that falls due while another kind is
    /// flying waits until it has gone. Rolled lazily as the timeline asks, so a paused sky rolls nothing.
    final class ShipSky {
        /// Earlier squadrons launch first when two fall due together.
        let squadrons: [Squadron]
        private var random: AnyRandom
        private(set) var flight: (squadron: Int, flight: Flight)?
        private var nextLaunch: [TimeInterval]?
        private var clearSince = -TimeInterval.infinity

        init(squadrons: [Squadron], random: any RandomNumberGenerator = SystemRandomNumberGenerator()) {
            self.squadrons = squadrons
            self.random = AnyRandom(base: random)
        }

        func flight(at time: TimeInterval) -> (squadron: Int, flight: Flight)? {
            roll(through: time)
            guard let flight, flight.flight.start <= time else { return nil }
            return flight
        }

        func dots(at time: TimeInterval) -> [Dot] {
            guard let current = flight(at: time) else { return [] }
            return squadrons[current.squadron].dots(of: current.flight, at: time)
        }

        func nextChange(after time: TimeInterval) -> TimeInterval? {
            roll(through: time)
            if let current = flight {
                let (index, flight) = current
                let step = flight.nextChange(after: time)
                guard time >= flight.start, let nav = squadrons[index].nav,
                      flight.members.contains(where: { $0.sprites.joined().joined().contains(nav.key) })
                else { return step }
                let phase = (time - flight.start).truncatingRemainder(dividingBy: nav.period)
                return min(step, time - phase + (phase < nav.on ? nav.on : nav.period))
            }
            return nextLaunch?.indices.map(launchTime).min()
        }

        private func gap(_ index: Int) -> TimeInterval { .random(in: squadrons[index].gap, using: &random) }

        private func launchTime(_ index: Int) -> TimeInterval { max(nextLaunch?[index] ?? .infinity, clearSince) }

        private func roll(through time: TimeInterval) {
            guard !squadrons.isEmpty else { return }
            if nextLaunch == nil { nextLaunch = squadrons.indices.map { time + gap($0) } }
            while true {
                if let current = flight {
                    guard current.flight.end <= time else { return }
                    nextLaunch?[current.squadron] = current.flight.end + gap(current.squadron)
                    clearSince = current.flight.end
                    flight = nil
                }
                // A sky that was paused resumes with a fresh wait instead of replaying missed launches.
                for index in squadrons.indices where launchTime(index) < time - squadrons[index].gap.upperBound {
                    nextLaunch?[index] = time + gap(index)
                }
                guard let index = squadrons.indices.min(by: { launchTime($0) < launchTime($1) }) else { return }
                let start = launchTime(index)
                guard start <= time else { return }
                if let launched = launch(squadrons[index], at: start) {
                    flight = (index, launched)
                } else {
                    nextLaunch?[index] = start + gap(index)
                }
            }
        }

        /// Rolls one event: a class, its followers, a direction, a climb angle, a start row, a path length and a visible time.
        /// `nil` when the band leaves the ship no room to climb.
        func launch(_ squadron: Squadron, at start: TimeInterval) -> Flight? {
            let craft = squadron.crafts[Int.random(in: squadron.crafts.indices, using: &random)]
            var members = [Flight.Member(sprites: craft.sprites, lag: 0, dy: 0)]
            switch craft.followers {
            case let .escorts(chance, count, sprites, slots):
                let escorts = Double.random(in: 0..<1, using: &random) < chance ? Int.random(in: count, using: &random) : 0
                members += slots.prefix(escorts).map { Flight.Member(sprites: sprites, lag: $0.lag, dy: $0.dy) }
            case let .wingman(chance, gap, dy):
                if Double.random(in: 0..<1, using: &random) < chance {
                    members.append(Flight.Member(sprites: craft.sprites,
                                                 lag: craft.sprites[0][0].count + Int.random(in: gap, using: &random),
                                                 dy: Int.random(in: dy, using: &random)))
                }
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
            return Flight(craft: craft.name, members: members, ltr: ltr, angle: angle, startRow: startRow, steps: steps,
                          stepSeconds: duration / Double(steps), start: start, shrink: squadron.shrink,
                          width: squadron.width)
        }
    }
}
