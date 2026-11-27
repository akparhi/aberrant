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
