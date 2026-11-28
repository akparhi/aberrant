import AberrantCore
@testable import AberrantUI
import Foundation
import Testing

@MainActor
struct PixelBackdropTests {
    private func decode<T: Decodable>(_: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    @Test func swatchMixesTheLiveThemeTokensPerChannel() throws {
        let swatch = try decode(PixelBackdrop.Swatch.self, #"{"name": "sky", "mix": {"accent": 0.5, "sidebar": 0.25, "fg-strong": 0.25}}"#)
        // oldestHouse: accent E8823F, surface 171411, strongForeground EFE2CF.
        #expect(swatch.color(in: .oldestHouse) == ThemeColor(hex: 0xB67F58))
        // noctis: accent 40D4E7, surface 031B1E, strongForeground E4F1F2.
        #expect(swatch.color(in: .noctis) == ThemeColor(hex: 0x5AADB8))
    }

    @Test func blinkingStarSwitchesStatesAtItsFrameTimes() throws {
        let star = try decode(PixelBackdrop.Star.self, """
        {"x": 4, "y": 4, "level": "dim", "kind": "dot", "blink": {"period": 10, "offset": 2, "frames": [
          {"t": 0, "state": "bright"}, {"t": 0.1, "state": "off"}, {"t": 0.2, "state": "sparkle"}, {"t": 0.3, "state": "rest"}]}}
        """)
        let states = [8.05, 8.15, 8.25, 8.5, 17.99, 18.05].map { star.state(at: $0) }
        #expect(states == [.bright, .off, .sparkle, .rest, .rest, .bright])
        #expect(star.pixels(in: .off).isEmpty)
        #expect(star.pixels(in: .sparkle).count == 9)
    }

    @Test func cometHeadStepsOneColumnAtATimeAndItsTailDrainsAlongThePath() throws {
        let rules = try #require(PixelBackdrop.art?.comets)
        let sky = PixelBackdrop.CometSky(rules: rules, random: SplitMix(seed: 7))
        let comet = try #require(stride(from: 0.0, to: 60, by: 0.05).lazy.compactMap { sky.comets(at: $0).first }.first)
        let path = comet.path
        let column = path[1].x - path[0].x
        #expect(abs(column) == 1)
        #expect(zip(path, path.dropFirst()).allSatisfy { $1.x - $0.x == column && (0...1).contains($1.y - $0.y) })
        let last = try #require(path.last)
        #expect(last.y <= rules.maxRow)
        let moon = (x: Double(rules.avoid.col), y: Double(rules.avoid.row))
        #expect(path.allSatisfy { hypot(Double($0.x) - moon.x, Double($0.y) - moon.y) > rules.avoid.radius })

        let step = comet.tailLength + 2
        let midFlight = comet.pixels(at: comet.start + (Double(step) + 0.5) * comet.stepSeconds)
        #expect(midFlight.map(\.ink) == [.head] + (1...comet.tailLength).map { .tail(($0 - 1) * 3 / comet.tailLength) })
        #expect(midFlight.map(\.point) == (0...comet.tailLength).map { path[step - $0] })

        #expect(comet.pixels(at: comet.end - comet.stepSeconds / 2).map(\.point) == [last])
        #expect(comet.pixels(at: comet.end).isEmpty)
    }

    @Test func shipsClimbShrinkAndVanishInsideTheGridBehindThePines() throws {
        let art = try #require(PixelBackdrop.art)
        let scene = try Scene()
        #expect(art.squadrons.count == 2)
        let sky = PixelBackdrop.ShipSky(squadrons: art.squadrons, random: SplitMix(seed: 11))
        var crafts = Set<String>()
        for squadron in art.squadrons {
            for _ in 0..<40 {
                let flight = try #require(sky.launch(squadron, at: 0))
                crafts.insert(flight.craft)
                let leader = flight.members[0]
                let rows = (0...flight.steps).map { flight.centre(of: leader, at: $0).y }
                #expect(zip(rows, rows.dropFirst()).allSatisfy { $1 <= $0 })
                let stages = (0...flight.steps).map(flight.stage)
                #expect(zip(stages, stages.dropFirst()).allSatisfy { $1 >= $0 })
                #expect((0..<scene.width).contains(flight.centre(of: leader, at: flight.steps).x))

                let times = stride(from: flight.start, to: flight.end, by: flight.stepSeconds).map { $0 + flight.stepSeconds / 2 }
                let dots = times.flatMap { squadron.dots(of: flight, at: $0) }
                #expect(!dots.isEmpty)
                #expect(dots.allSatisfy { !scene.isPine($0.x, $0.y) })
                #expect(squadron.dots(of: flight, at: flight.end + flight.stepSeconds / 2).isEmpty)
            }
        }
        #expect(crafts == ["cruiser", "interceptor", "heavy"])
    }

    @Test func aCruiserAndAFighterNeverFlyTogether() throws {
        let art = try #require(PixelBackdrop.art)
        let sky = PixelBackdrop.ShipSky(squadrons: art.squadrons, random: SplitMix(seed: 5))
        var flights: [(squadron: Int, start: TimeInterval, end: TimeInterval)] = []
        for time in stride(from: 0.0, to: 3600, by: 0.25) {
            guard let current = sky.flight(at: time), flights.last?.start != current.flight.start else { continue }
            flights.append((current.squadron, current.flight.start, current.flight.end))
        }
        #expect(Set(flights.map(\.squadron)) == [0, 1])
        #expect(zip(flights, flights.dropFirst()).allSatisfy { $1.start >= $0.end })
    }

    /// The sky pauses whenever its window leaves the screen. Ten minutes of animated time in half-minute glances, a
    /// minute and a half paused between them, must fly fighters where the sidebar shows them: in the titlebar and the
    /// padding above the first project card.
    @Test func fightersFlyInViewAcrossShortSpellsOnScreen() throws {
        let art = try #require(PixelBackdrop.art)
        let shownRows = 0..<44
        for seed: UInt64 in 1...5 {
            let sky = PixelBackdrop.ShipSky(squadrons: art.squadrons, random: SplitMix(seed: seed))
            var fighters = Set<TimeInterval>()
            for spell in 0..<20 {
                let start = Double(spell) * 120
                for time in stride(from: start, to: start + 30, by: 0.05) {
                    let dots = sky.dots(at: time)
                    guard let current = sky.flight(at: time), current.squadron == 0,
                          dots.contains(where: { shownRows.contains($0.y) && (0..<Int(SidebarView.width)).contains($0.x) })
                    else { continue }
                    fighters.insert(current.flight.start)
                }
            }
            #expect(!fighters.isEmpty, "seed \(seed)")
        }
    }

    @Test func firefliesLightOnlyPineCells() throws {
        let rules = try #require(PixelBackdrop.art?.fireflies)
        let scene = try Scene()
        let sky = PixelBackdrop.FireflySky(flies: rules, random: SplitMix(seed: 3))
        let dots = stride(from: 0.0, to: 600, by: 0.1).flatMap { sky.dots(at: $0) }
        #expect(!dots.isEmpty)
        #expect(dots.allSatisfy { scene.isPine($0.x, $0.y) })
    }
}

/// The compiled-in scene's base grid, read straight from its JSON.
@MainActor
private struct Scene {
    let rows: [[Int]]
    let pines: Set<Int>

    var width: Int { rows[0].count }

    init() throws {
        struct Raw: Decodable {
            struct Swatch: Decodable { let name: String }
            let palette: [Swatch]
            let rows: [String]
        }
        let raw = try JSONDecoder().decode(Raw.self, from: Data(PixelBackdrop.sceneJSON.utf8))
        rows = raw.rows.map { $0.compactMap { Int(String($0), radix: 36) } }
        pines = Set(raw.palette.indices.filter { ["pineBack", "pineFront"].contains(raw.palette[$0].name) })
    }

    func isPine(_ x: Int, _ y: Int) -> Bool { rows.indices.contains(y) && rows[y].indices.contains(x) && pines.contains(rows[y][x]) }
}

/// A seeded generator so the comet test rolls the same sky every run.
private struct SplitMix: RandomNumberGenerator {
    var seed: UInt64

    mutating func next() -> UInt64 {
        seed &+= 0x9E37_79B9_7F4A_7C15
        var z = seed
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
