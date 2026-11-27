import AberrantCore
import Foundation
import SwiftUI

/// The pixel-art night sky at the top of the expanded sidebar. The scene is `backdrop.json`: a grid of palette
/// indexes whose colours are mixes of chrome-theme tokens, plus stars that blink on their own schedules.
struct PixelBackdrop: View {
    static let height: CGFloat = 72

    private static let art = Art.bundled

    @Environment(\.chromeTheme) private var chrome
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var controlActiveState
    @State private var sky = Self.art.comets.map { CometSky(rules: $0) }

    var body: some View {
        let art = Self.art
        let palette = art.palette.map { $0.color(in: chrome).swiftUIColor }
        let animating = !reduceMotion && controlActiveState == .key
        TimelineView(SkySchedule(stars: art.stars, comets: animating ? sky : nil, paused: !animating)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            let comets = animating ? sky?.comets(at: time) ?? [] : []
            Canvas { context, _ in
                let crisp = FillStyle(antialiased: false)
                func fill(_ x: Int, _ y: Int, _ index: Int) {
                    context.fill(Path(CGRect(x: x, y: y, width: 1, height: 1)), with: .color(palette[index]), style: crisp)
                }
                for (index, path) in art.layers.enumerated() {
                    context.fill(path, with: .color(palette[index]), style: crisp)
                }
                for star in art.stars {
                    for pixel in star.pixels(in: animating ? star.state(at: time) : .rest) {
                        fill(pixel.x, pixel.y, pixel.dim ? art.starDim : art.starBright)
                    }
                }
                guard let inks = art.cometInks else { return }
                for pixel in comets.flatMap({ $0.pixels(at: time) }) {
                    let (x, y) = (pixel.point.x, pixel.point.y)
                    guard inks.hidden.indices.contains(y), inks.hidden[y].indices.contains(x), !inks.hidden[y][x]
                    else { continue }
                    switch pixel.ink {
                    case .head: fill(x, y, inks.head)
                    case .tail(let step): fill(x, y, inks.tail[step])
                    }
                }
            }
        }
        .frame(width: SidebarView.width, height: Self.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension PixelBackdrop {
    /// `backdrop.json`, decoded: one fill path per palette entry, built once from the run-length rows.
    struct Art: Decodable {
        struct CometInks {
            let head: Int
            let tail: [Int]
            /// Grid cells a comet passes behind, such as the pines.
            let hidden: [[Bool]]
        }

        let palette: [Swatch]
        let stars: [Star]
        let layers: [Path]
        let starDim: Int
        let starBright: Int
        let comets: CometRules?
        let cometInks: CometInks?

        static let bundled: Art = {
            guard let url = Bundle.module.url(forResource: "backdrop", withExtension: "json"),
                  let data = try? Data(contentsOf: url) else { fatalError("backdrop.json is missing from the bundle") }
            do { return try JSONDecoder().decode(Art.self, from: data) } catch { fatalError("backdrop.json: \(error)") }
        }()

        private enum CodingKeys: String, CodingKey { case palette, stars, rows, comets }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let palette = try container.decode([Swatch].self, forKey: .palette)
            let rows = try container.decode([String].self, forKey: .rows)
            func index(named name: String) throws -> Int {
                guard let index = palette.firstIndex(where: { $0.name == name }) else {
                    throw DecodingError.dataCorruptedError(forKey: .palette, in: container, debugDescription: "no \(name)")
                }
                return index
            }
            var grid: [[Int]] = []
            var layers = Array(repeating: Path(), count: palette.count)
            for (y, row) in rows.enumerated() {
                let indexes = row.compactMap { Int(String($0), radix: 36) }
                guard !indexes.isEmpty, indexes.count == row.count, indexes.allSatisfy({ $0 < palette.count }) else {
                    throw DecodingError.dataCorruptedError(forKey: .rows, in: container, debugDescription: "row \(y)")
                }
                var runStart = 0
                for x in 1...indexes.count where x == indexes.count || indexes[x] != indexes[runStart] {
                    layers[indexes[runStart]].addRect(CGRect(x: runStart, y: y, width: x - runStart, height: 1))
                    runStart = x
                }
                grid.append(indexes)
            }
            let comets = try container.decodeIfPresent(CometRules.self, forKey: .comets)
            if let comets {
                let occluders = Set(try comets.occluders.map(index(named:)))
                cometInks = CometInks(head: try index(named: comets.tail.head),
                                      tail: try comets.tail.inks.map(index(named:)),
                                      hidden: grid.map { $0.map(occluders.contains) })
            } else {
                cometInks = nil
            }
            self.comets = comets
            self.palette = palette
            self.layers = layers
            stars = try container.decode([Star].self, forKey: .stars)
            starDim = try index(named: "starDim")
            starBright = try index(named: "starBright")
        }
    }

    /// A palette entry: a per-channel sRGB weighted sum of theme tokens whose weights sum to 1.
    struct Swatch: Decodable {
        enum Token: String, Decodable, CodingKeyRepresentable {
            case sidebar, accent, magenta, fgStrong = "fg-strong", fg, fg3 = "fg-3"
        }

        let name: String
        let mix: [Token: Double]

        func color(in chrome: ChromeTheme) -> ThemeColor {
            func channel(_ value: (ThemeColor) -> UInt8) -> UInt8 {
                let sum = mix.reduce(0.0) { $0 + Double(value(chrome[$1.key])) * $1.value }
                return UInt8(min(max(sum.rounded(), 0), 255))
            }
            return ThemeColor(red: channel(\.red), green: channel(\.green), blue: channel(\.blue))
        }
    }

    struct Star: Decodable {
        enum Level: String, Decodable { case dim, bright }
        enum Kind: String, Decodable { case dot, sparkle }
        /// `rest` is the star as listed; `dim`/`bright` keep its kind at that level; `sparkle` is a bright sparkle.
        enum State: String, Decodable { case rest, off, dim, bright, sparkle }

        struct Blink: Decodable {
            struct Frame: Decodable {
                let t: TimeInterval
                let state: State
            }

            let period: TimeInterval
            let offset: TimeInterval
            /// Sorted by `t`, the first at 0; each holds until the next, the last until the cycle ends.
            let frames: [Frame]

            func cycleTime(at time: TimeInterval) -> TimeInterval {
                let cycle = (time + offset).truncatingRemainder(dividingBy: period)
                return cycle < 0 ? cycle + period : cycle
            }
        }

        struct Pixel {
            let x: Int
            let y: Int
            let dim: Bool
        }

        let x: Int
        let y: Int
        let level: Level
        let kind: Kind
        /// `nil` is a steady star.
        let blink: Blink?

        func state(at time: TimeInterval) -> State {
            guard let blink else { return .rest }
            let cycle = blink.cycleTime(at: time)
            return blink.frames.last(where: { $0.t <= cycle })?.state ?? .rest
        }

        /// A sparkle is the centre and its 4 neighbours at its level, plus the 4 pixels two steps out in dim.
        func pixels(in state: State) -> [Pixel] {
            let (kind, level): (Kind, Level)
            switch state {
            case .off: return []
            case .rest: (kind, level) = (self.kind, self.level)
            case .dim: (kind, level) = (self.kind, .dim)
            case .bright: (kind, level) = (self.kind, .bright)
            case .sparkle: (kind, level) = (.sparkle, .bright)
            }
            let dim = level == .dim
            let centre = Pixel(x: x, y: y, dim: dim)
            guard kind == .sparkle else { return [centre] }
            let arms = [(1, 0), (-1, 0), (0, 1), (0, -1)]
            return [centre] + arms.map { Pixel(x: x + $0.0, y: y + $0.1, dim: dim) }
                + arms.map { Pixel(x: x + 2 * $0.0, y: y + 2 * $0.1, dim: true) }
        }
    }
}

private extension ChromeTheme {
    subscript(token: PixelBackdrop.Swatch.Token) -> ThemeColor {
        switch token {
        case .sidebar: surface
        case .accent: accent
        case .magenta: merged
        case .fgStrong: strongForeground
        case .fg: foreground
        case .fg3: faintForeground
        }
    }
}

/// Ticks only when a star changes state or a comet moves, so a still sky costs no redraws.
private struct SkySchedule: TimelineSchedule {
    let stars: [PixelBackdrop.Star]
    let comets: PixelBackdrop.CometSky?
    let paused: Bool

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
        let blinks = stars.compactMap(\.blink)
        guard !paused, !blinks.isEmpty || comets != nil else { return AnySequence([startDate]) }
        return AnySequence(sequence(first: startDate) { date in
            let time = date.timeIntervalSinceReferenceDate
            let blinkChanges = blinks.map { blink in
                let cycle = blink.cycleTime(at: time)
                return time + (blink.frames.first(where: { $0.t > cycle })?.t ?? blink.period) - cycle
            }
            let next = (blinkChanges + [comets?.nextChange(after: time)].compactMap { $0 }).min() ?? time + 1
            // Lands just past the boundary so the redraw reads the new frame.
            return Date(timeIntervalSinceReferenceDate: next + 0.001)
        })
    }
}
