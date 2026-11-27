import SwiftUI

/// The night sky behind the traffic lights at the top of the expanded sidebar, after T3 Code's nightly backdrop.
/// Every colour comes from the chrome theme, so the art follows theme switches.
struct SidebarBackdrop: View {
    static let height: CGFloat = 72

    private struct Star { let x: CGFloat, y: CGFloat, r: CGFloat, opacity: Double }

    private static let stars: [Star] = [
        Star(x: 14, y: 10, r: 0.6, opacity: 0.85),
        Star(x: 38, y: 22, r: 0.4, opacity: 0.55),
        Star(x: 58, y: 8, r: 0.5, opacity: 0.7),
        Star(x: 84, y: 16, r: 0.4, opacity: 0.5),
        Star(x: 104, y: 7, r: 0.6, opacity: 0.8),
        Star(x: 126, y: 20, r: 0.4, opacity: 0.55),
        Star(x: 148, y: 11, r: 0.5, opacity: 0.7),
        Star(x: 170, y: 24, r: 0.4, opacity: 0.5),
        Star(x: 192, y: 9, r: 0.6, opacity: 0.8),
        Star(x: 214, y: 18, r: 0.4, opacity: 0.55),
        Star(x: 236, y: 8, r: 0.5, opacity: 0.7),
        Star(x: 258, y: 20, r: 0.45, opacity: 0.6),
        Star(x: 278, y: 11, r: 0.55, opacity: 0.75),
        Star(x: 26, y: 34, r: 0.4, opacity: 0.45),
        Star(x: 118, y: 34, r: 0.4, opacity: 0.45),
        Star(x: 202, y: 32, r: 0.4, opacity: 0.5),
        Star(x: 268, y: 34, r: 0.4, opacity: 0.45),
    ]
    private static let sparkles: [CGPoint] = [CGPoint(x: 70, y: 28), CGPoint(x: 160, y: 36), CGPoint(x: 246, y: 26)]

    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        let accent = chrome.accent.swiftUIColor
        let sidebar = chrome.surface.swiftUIColor
        let strong = chrome.strongForeground.swiftUIColor
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [accent, sidebar], startPoint: .topLeading, endPoint: .bottomTrailing).opacity(0.55)
            RadialGradient(colors: [strong, sidebar.opacity(0)], center: .center, startRadius: 0, endRadius: 40)
                .opacity(0.35).frame(width: 80, height: 80).blur(radius: 12).offset(x: 178, y: -20)
            Canvas { context, _ in
                for star in Self.stars {
                    let r = star.r * 2
                    context.fill(Path(ellipseIn: CGRect(x: star.x - r, y: star.y - r, width: r * 2, height: r * 2)),
                                 with: .color(strong.opacity(star.opacity)))
                }
                for point in Self.sparkles {
                    var cross = Path()
                    cross.move(to: CGPoint(x: point.x - 3.5, y: point.y))
                    cross.addLine(to: CGPoint(x: point.x + 3.5, y: point.y))
                    cross.move(to: CGPoint(x: point.x, y: point.y - 3.5))
                    cross.addLine(to: CGPoint(x: point.x, y: point.y + 3.5))
                    context.stroke(cross, with: .color(strong.opacity(0.8)), lineWidth: 0.8)
                }
            }
            moon.offset(x: 208, y: 10)
            Ellipse().fill(accent.opacity(0.35)).frame(width: 150, height: 26).blur(radius: 12).offset(x: -10, y: 52)
            Ellipse().fill(chrome.merged.swiftUIColor.opacity(0.25)).frame(width: 160, height: 24).blur(radius: 12)
                .offset(x: 140, y: 56)
            LinearGradient(stops: [.init(color: sidebar.opacity(0), location: 0.5), .init(color: sidebar, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .frame(width: SidebarView.width, height: Self.height, alignment: .topLeading)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A 20 pt disc with a 40 pt halo and two craters; its frame's origin is the disc's top-left.
    private var moon: some View {
        let strong = chrome.strongForeground.swiftUIColor
        let crater = chrome.faintForeground.swiftUIColor
        return Circle()
            .fill(RadialGradient(colors: [strong, chrome.mutedForeground.swiftUIColor],
                                 center: UnitPoint(x: 0.35, y: 0.35), startRadius: 0, endRadius: 12))
            .overlay(alignment: .topLeading) {
                Circle().fill(crater).frame(width: 4, height: 4).offset(x: 5, y: 6)
            }
            .overlay(alignment: .topLeading) {
                Circle().fill(crater).frame(width: 3, height: 3).offset(x: 11, y: 12)
            }
            .frame(width: 20, height: 20)
            .background {
                Circle().fill(strong.opacity(0.18)).frame(width: 40, height: 40).blur(radius: 8)
            }
    }
}
