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

    @Test func fightersClimbShrinkAndVanishInsideTheGridBehindThePines() throws {
        let squadron = try #require(PixelBackdrop.art?.fighters)
        let scene = try Scene()
        let sky = PixelBackdrop.ShipSky(squadron: squadron, random: SplitMix(seed: 11))
        for craft in squadron.crafts {
            let areas = craft.sprites.map { $0.count * $0[0].count }
            #expect(zip(areas, areas.dropFirst()).allSatisfy { $1 <= $0 }, "\(craft.name)")
        }
        for _ in 0..<80 {
            let flight = try #require(sky.launch(squadron, at: 0))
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

    @Test func everyClassFliesWithinAnHourAndAWingmanFliesItsLeadersClass() throws {
        let squadron = try #require(PixelBackdrop.art?.fighters)
        let sky = PixelBackdrop.ShipSky(squadron: squadron, random: SplitMix(seed: 9))
        var flights: [TimeInterval: PixelBackdrop.Flight] = [:]
        for time in stride(from: 0.0, to: 3600, by: 0.25) {
            if let flight = sky.flight(at: time) { flights[flight.start] = flight }
        }
        #expect(Set(flights.values.map(\.craft.name)) == Set(squadron.crafts.map(\.name)))
        #expect(flights.values.contains { $0.members.count == 2 })
        #expect(flights.values.allSatisfy { flight in flight.members.allSatisfy { $0.sprites == flight.craft.sprites } })
    }

    /// The rims lit on a ship left of the moon sit right of the ones lit once it has passed, whichever way it flies.
    @Test func litRimsFaceTheMoonAndSwitchSidesAsAShipPassesIt() throws {
        let squadron = try #require(PixelBackdrop.art?.fighters)
        let moon = squadron.lighting.moonColumn
        for craft in squadron.crafts {
            for ltr in [true, false] {
                let left = litCells(squadron, craft, ltr: ltr, column: moon - 100)
                let right = litCells(squadron, craft, ltr: ltr, column: moon + 50)
                let leftOnly = left.subtracting(right), rightOnly = right.subtracting(left)
                func meanColumn(_ cells: Set<[Int]>) -> Double { Double(cells.map { $0[0] }.reduce(0, +)) / Double(cells.count) }
                #expect(!leftOnly.isEmpty && !rightOnly.isEmpty, "\(craft.name) ltr \(ltr)")
                #expect(meanColumn(leftOnly) > meanColumn(rightOnly), "\(craft.name) ltr \(ltr)")
            }
        }
    }

    @Test func litInkStepsBrighterAsAShipNearsTheMoon() throws {
        let art = try #require(PixelBackdrop.art)
        let squadron = try #require(art.fighters)
        let dimToBright = ["moonMid", "moonSoft", "moonGlow"].compactMap { name in art.palette.firstIndex { $0.name == name } }
        #expect(dimToBright.count == 3)
        let litInks = Set(squadron.lighting.steps.map(\.ink))
        for craft in squadron.crafts {
            let inks = [120, 60, 30].map { distance in
                Set(levelDots(squadron, craft, ltr: true, column: squadron.lighting.moonColumn - distance)
                    .map(\.ink).filter(litInks.contains))
            }
            #expect(inks == dimToBright.map { [$0] }, "\(craft.name)")
        }
    }

    /// The sky pauses whenever its window leaves the screen. Ten minutes of animated time in half-minute glances, a
    /// minute and a half paused between them, must fly fighters where the sidebar shows them: in the titlebar and the
    /// padding above the first project card.
    @Test func fightersFlyInViewAcrossShortSpellsOnScreen() throws {
        let squadron = try #require(PixelBackdrop.art?.fighters)
        let shownRows = 0..<Int(SidebarView.titlebarHeight + SidebarView.cardsTop)
        for seed: UInt64 in 1...5 {
            let sky = PixelBackdrop.ShipSky(squadron: squadron, random: SplitMix(seed: seed))
            var fighters = Set<TimeInterval>()
            for spell in 0..<20 {
                let start = Double(spell) * 120
                for time in stride(from: start, to: start + 30, by: 0.05) {
                    let dots = sky.dots(at: time)
                    guard let flight = sky.flight(at: time),
                          dots.contains(where: { shownRows.contains($0.y) && (0..<Int(SidebarView.width)).contains($0.x) })
                    else { continue }
                    fighters.insert(flight.start)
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

    @Test func moonHaloShimmersOneLadderStepFromItsBaseInk() throws {
        let scene = try Scene()
        let rules = try #require(scene.moonlight)
        let light = try #require(PixelBackdrop.art?.moonlight)
        let sky = PixelBackdrop.MoonlightSky(light: light, random: SplitMix(seed: 5))
        let haloInks = Set(rules.haloInks)
        let shimmer = stride(from: 0.0, to: 10, by: 0.05).flatMap { sky.dots(at: $0) }
            .filter { haloInks.contains(scene.ink($0.x, $0.y)) }
        #expect(Set(shimmer.map { [$0.x, $0.y] }).count > 1)
        for dot in shimmer {
            let base = try #require(rules.shimmer.ladder.firstIndex(of: scene.ink(dot.x, dot.y)))
            let drawn = try #require(rules.shimmer.ladder.firstIndex(of: scene.names[dot.ink]))
            #expect(abs(drawn - base) == 1)
        }
    }

    @Test func pineTipsNearTheMoonCatchItsLightAsTheReachSteps() throws {
        let scene = try Scene()
        let rules = try #require(scene.moonlight)
        let light = try #require(PixelBackdrop.art?.moonlight)
        let sky = PixelBackdrop.MoonlightSky(light: light, random: SplitMix(seed: 9))
        let tipInks = Set(rules.tips.tipInks)
        let tops = (0..<scene.width).compactMap { x in scene.rows.indices.first { tipInks.contains(scene.ink(x, $0)) }.map { [x, $0] } }
        let moon = rules.moon[0]
        for (step, reach) in rules.tips.reach.enumerated() {
            let time = (Double(step) + 0.5) * rules.tips.stepSeconds
            let lit = sky.dots(at: time).filter { tipInks.contains(scene.ink($0.x, $0.y)) }
            let expected = tops.filter { abs($0[0] - moon) <= reach && $0[1] <= rules.tips.maxRow }
            #expect(Set(lit.map { [$0.x, $0.y] }) == Set(expected), "step \(step)")
            for dot in lit {
                let ink = abs(dot.x - moon) <= rules.tips.nearCols ? rules.tips.nearInk : rules.tips.farInk
                #expect(scene.names[dot.ink] == ink)
            }
        }
    }

    @Test func restingMoonlightLeavesTheBaseScene() throws {
        let light = try #require(PixelBackdrop.art?.moonlight)
        let sky = PixelBackdrop.MoonlightSky(light: light, random: SplitMix(seed: 2))
        #expect(!sky.dots(at: 30).isEmpty)
        #expect(sky.dots(at: nil).isEmpty)
    }
}

/// A full-size `craft` flying level on row 15, clear of the moon disc and the pines, with its path centre on `column`.
@MainActor
private func levelDots(_ squadron: PixelBackdrop.Squadron, _ craft: PixelBackdrop.Squadron.Craft, ltr: Bool, column: Int) -> [PixelBackdrop.Dot] {
    let leader = PixelBackdrop.Flight.Member(sprites: craft.sprites, lag: 0, dy: 0)
    let flight = PixelBackdrop.Flight(craft: craft, members: [leader], ltr: ltr, angle: 0.001, startRow: 15,
                                      steps: squadron.width + 20, stepSeconds: 1, start: 0, shrink: [1, 1, 1],
                                      width: squadron.width)
    guard let step = (0...flight.steps).first(where: { flight.centre(of: leader, at: $0).x == column }) else { return [] }
    return squadron.dots(of: flight, at: Double(step) + 0.5)
}

/// The cells of `levelDots` that take a lit moon ink, as `[dx, dy]` from the path centre.
@MainActor
private func litCells(_ squadron: PixelBackdrop.Squadron, _ craft: PixelBackdrop.Squadron.Craft, ltr: Bool, column: Int) -> Set<[Int]> {
    let lit = Set(squadron.lighting.steps.map(\.ink))
    return Set(levelDots(squadron, craft, ltr: ltr, column: column).filter { lit.contains($0.ink) }.map { [$0.x - column, $0.y] })
}

/// The compiled-in scene's base grid, read straight from its JSON.
@MainActor
private struct Scene {
    let rows: [[Int]]
    let names: [String]
    let pines: Set<Int>
    let moonlight: PixelBackdrop.Moonlight.Rules?

    var width: Int { rows[0].count }

    init() throws {
        struct Raw: Decodable {
            struct Swatch: Decodable { let name: String }
            let palette: [Swatch]
            let rows: [String]
            let moonlight: PixelBackdrop.Moonlight.Rules?
        }
        let raw = try JSONDecoder().decode(Raw.self, from: Data(PixelBackdrop.sceneJSON.utf8))
        rows = raw.rows.map { $0.compactMap { Int(String($0), radix: 36) } }
        names = raw.palette.map(\.name)
        pines = Set(raw.palette.indices.filter { ["pineBack", "pineFront"].contains(raw.palette[$0].name) })
        moonlight = raw.moonlight
    }

    func ink(_ x: Int, _ y: Int) -> String { names[rows[y][x]] }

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
