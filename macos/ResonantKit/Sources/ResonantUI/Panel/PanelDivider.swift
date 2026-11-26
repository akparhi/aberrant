import ResonantCore
import SwiftUI

public struct PanelDivider: View {
    @Environment(\.chromeTheme) private var chrome

    public init() {}

    public var body: some View {
        Rectangle().fill(chrome.border.swiftUIColor).frame(height: 1)
    }
}
