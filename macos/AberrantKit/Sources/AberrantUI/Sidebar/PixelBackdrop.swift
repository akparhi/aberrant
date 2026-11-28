import AberrantCore
import AppKit
import Foundation
import SwiftUI

/// The pixel-art night sky at the top of the expanded sidebar. The scene is `backdrop.json`: a grid of palette
/// indexes whose colours are mixes of chrome-theme tokens, plus stars that blink on their own schedules.
struct PixelBackdrop: View {
    /// `nil` when the scene fails to decode, which leaves the sky empty rather than trapping.
    static let art = try? JSONDecoder().decode(Art.self, from: Data(sceneJSON.utf8))
    /// One point per grid row.
    static let height = CGFloat(art?.rowCount ?? 0)

    @Environment(\.chromeTheme) private var chrome
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var windowIsVisible = false
    @State private var sky = Self.art?.comets.map { CometSky(rules: $0) }
    @State private var drift = Self.art?.drift.map { DriftSky(drift: $0) }
    @State private var flies = Self.art?.fireflies.map { FireflySky(flies: $0) }
    @State private var ships = Self.art?.fighters.map { ShipSky(squadron: $0) }
    @State private var moonlight = Self.art?.moonlight.map { MoonlightSky(light: $0) }

    var body: some View {
        Group {
            if let art = Self.art { scene(art) }
        }
        .frame(width: SidebarView.width, height: Self.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .background(WindowVisibilityReader(isVisible: $windowIsVisible))
    }

    private func scene(_ art: Art) -> some View {
        let palette = art.palette.map { $0.color(in: chrome).swiftUIColor }
        let animating = !reduceMotion && windowIsVisible
        let schedule = SkySchedule(stars: art.stars, comets: sky, drift: drift, flies: flies, ships: ships, cabin: art.cabin,
                                   moonlight: moonlight, paused: !animating)
        return TimelineView(schedule) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            let comets = animating ? sky?.comets(at: time) ?? [] : []
            let wisps = art.drift.map { $0.dots(shift: (animating ? drift?.shift(at: time) : drift?.shift) ?? 0) } ?? []
            let shipDots = animating ? ships?.dots(at: time) ?? [] : []
            let cabin = art.cabin?.dots(at: animating ? time : nil) ?? []
            let fireflies = animating ? flies?.dots(at: time) ?? [] : []
            let moonlit = moonlight?.dots(at: animating ? time : nil) ?? []
            Canvas { context, _ in
                let crisp = FillStyle(antialiased: false)
                func fill(_ x: Int, _ y: Int, _ index: Int) {
                    context.fill(Path(CGRect(x: x, y: y, width: 1, height: 1)), with: .color(palette[index]), style: crisp)
                }
                for (index, path) in art.layers.enumerated() {
                    context.fill(path, with: .color(palette[index]), style: crisp)
                }
                for dot in moonlit { fill(dot.x, dot.y, dot.ink) }
                for star in art.stars {
                    for pixel in star.pixels(in: animating ? star.state(at: time) : .rest) {
                        fill(pixel.x, pixel.y, pixel.dim ? art.starDim : art.starBright)
                    }
                }
                for dot in wisps + shipDots { fill(dot.x, dot.y, dot.ink) }
                if let inks = art.cometInks {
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
                for dot in cabin + fireflies { fill(dot.x, dot.y, dot.ink) }
            }
        }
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
        let rowCount: Int
        let stars: [Star]
        let layers: [Path]
        let starDim: Int
        let starBright: Int
        let comets: CometRules?
        let cometInks: CometInks?
        let drift: Drift?
        let cabin: Cabin?
        let fireflies: Fireflies?
        let fighters: Squadron?
        let moonlight: Moonlight?

        private struct Clouds: Decodable {
            let drift: Drift.Rules
        }

        private enum CodingKeys: String, CodingKey {
            case palette, stars, rows, comets, clouds, cabin, fireflies, fighters, moonlight
        }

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
            guard let width = grid.first?.count, grid.allSatisfy({ $0.count == width }) else {
                throw DecodingError.dataCorruptedError(forKey: .rows, in: container, debugDescription: "ragged rows")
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
            let scene = SceneInks(names: palette.map(\.name), grid: grid)
            drift = try container.decodeIfPresent(Clouds.self, forKey: .clouds).map { try Drift(rules: $0.drift, scene: scene) }
            let cabin = try container.decodeIfPresent(Cabin.Rules.self, forKey: .cabin).map { try Cabin(rules: $0, scene: scene) }
            self.cabin = cabin
            fireflies = try container.decodeIfPresent(Fireflies.Rules.self, forKey: .fireflies)
                .map { try Fireflies(rules: $0, scene: scene, cabin: cabin) }
            fighters = try container.decodeIfPresent(ShipRules.self, forKey: .fighters).map { try Squadron(rules: $0, scene: scene) }
            moonlight = try container.decodeIfPresent(Moonlight.Rules.self, forKey: .moonlight).map { try Moonlight(rules: $0, scene: scene) }
            self.palette = palette
            rowCount = grid.count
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

/// Ticks only when something changes a cell (a star, wisp, ship, comet, smoke frame, firefly or moonlit cell), so a
/// still sky costs no redraws.
private struct SkySchedule: TimelineSchedule {
    let stars: [PixelBackdrop.Star]
    let comets: PixelBackdrop.CometSky?
    let drift: PixelBackdrop.DriftSky?
    let flies: PixelBackdrop.FireflySky?
    let ships: PixelBackdrop.ShipSky?
    let cabin: PixelBackdrop.Cabin?
    let moonlight: PixelBackdrop.MoonlightSky?
    let paused: Bool

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
        let blinks = stars.compactMap(\.blink)
        guard !paused else { return AnySequence([startDate]) }
        return AnySequence(sequence(first: startDate) { date in
            let time = date.timeIntervalSinceReferenceDate
            let blinkChanges = blinks.map { blink in
                let cycle = blink.cycleTime(at: time)
                return time + (blink.frames.first(where: { $0.t > cycle })?.t ?? blink.period) - cycle
            }
            let changes = [comets?.nextChange(after: time), drift?.nextChange(after: time), flies?.nextChange(after: time),
                           ships?.nextChange(after: time), cabin?.nextChange(after: time),
                           moonlight?.nextChange(after: time)]
            let next = (blinkChanges + changes.compactMap { $0 }).min() ?? time + 1
            // Lands just past the boundary so the redraw reads the new frame.
            return Date(timeIntervalSinceReferenceDate: next + 0.001)
        })
    }
}

/// Reports whether any part of the hosting window is on screen, key or not: the sidebar is often in view while another
/// app has focus. A minimized, hidden or fully covered window reports false.
private struct WindowVisibilityReader: NSViewRepresentable {
    @Binding var isVisible: Bool

    func makeNSView(context: Context) -> VisibilityObservingView {
        let view = VisibilityObservingView()
        view.onChange = { isVisible = $0 }
        return view
    }

    func updateNSView(_ view: VisibilityObservingView, context: Context) {
        view.onChange = { isVisible = $0 }
    }

    final class VisibilityObservingView: NSView {
        var onChange: (Bool) -> Void = { _ in }
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return onChange(false) }
            let name = NSWindow.didChangeOcclusionStateNotification
            observers = [NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.report() }
            }]
            report()
        }

        private func report() {
            let isVisible = window?.occlusionState.contains(.visible) ?? false
            DispatchQueue.main.async { [onChange] in onChange(isVisible) }
        }
    }
}
