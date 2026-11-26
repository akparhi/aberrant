import SwiftUI

public struct IconMask: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        RoundedRectangle(cornerRadius: 4).path(in: rect)
    }
}
