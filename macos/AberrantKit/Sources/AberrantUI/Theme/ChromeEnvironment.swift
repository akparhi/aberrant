import AberrantCore
import SwiftUI

private struct ChromeThemeKey: EnvironmentKey {
    static let defaultValue = ChromeTheme.oldestHouse
}

public extension EnvironmentValues {
    var chromeTheme: ChromeTheme {
        get { self[ChromeThemeKey.self] }
        set { self[ChromeThemeKey.self] = newValue }
    }
}

public extension ThemeColor {
    var swiftUIColor: Color {
        Color(
            .sRGB, red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255,
            opacity: Double(alpha) / 255
        )
    }
}
