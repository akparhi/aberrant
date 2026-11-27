import SwiftUI

/// The one rounded square every project icon shares; the corner scales with the icon (4 pt at 16, 6 pt at 24, 7 pt at 30).
public struct IconMask: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        RoundedRectangle(cornerRadius: (min(rect.width, rect.height) / 4).rounded(.down)).path(in: rect)
    }
}
