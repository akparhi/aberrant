import ResonantCore
import SwiftUI

/// A 14 pt chrome glyph whose ink box matches the mock's: the file kind is 10.5×13, the theme palette 12×11.5.
public struct ChromeIcon: View {
    public enum Kind {
        case theme, file
    }

    private let kind: Kind
    @Environment(\.chromeTheme) private var chrome

    public init(_ kind: Kind) {
        self.kind = kind
    }

    public var body: some View {
        Image(systemName: symbol)
            .resizable()
            .scaledToFit()
            .frame(width: ink.width, height: ink.height)
            .frame(width: 14, height: 14)
            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
    }

    private var symbol: String {
        switch kind {
        case .theme: SymbolAllowlist.palette
        case .file: SymbolAllowlist.file
        }
    }

    private var ink: CGSize {
        switch kind {
        case .theme: CGSize(width: 12, height: 11.5)
        case .file: CGSize(width: 10.5, height: 13)
        }
    }
}
