import Foundation

public struct ThemeColor: Hashable, Sendable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8
    /// Ignored by `ColorMath`, which measures opaque colors only.
    public let alpha: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8 = 0xFF) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public init(hex: UInt32) {
        self.init(hex: hex, alpha: 0xFF)
    }

    public init(hex: UInt32, alpha: UInt8) {
        precondition(hex <= 0xFFFFFF, "Expected a 24-bit RGB value")
        self.init(
            red: UInt8(hex >> 16), green: UInt8(truncatingIfNeeded: hex >> 8), blue: UInt8(truncatingIfNeeded: hex),
            alpha: alpha
        )
    }
}

public enum ColorMath {
    public static func contrastRatio(_ first: ThemeColor, _ second: ThemeColor) -> Double {
        let first = luminance(first)
        let second = luminance(second)
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    private static func luminance(_ color: ThemeColor) -> Double {
        func linear(_ channel: UInt8) -> Double {
            let value = Double(channel) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue)
    }
}
