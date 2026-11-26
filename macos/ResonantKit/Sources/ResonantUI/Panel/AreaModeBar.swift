import ResonantCore
import SwiftUI

public struct AreaModeBar<Mode: Hashable>: View {
    public typealias Option = (mode: Mode, label: String, count: String?)

    private let options: [Option]
    private let selection: Mode
    @Environment(\.chromeTheme) private var chrome

    public init(options: [Option], selection: Mode) {
        self.options = options
        self.selection = selection
    }

    public var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.mode) { option in
                HStack(spacing: 4) {
                    Text(option.label)
                    if let count = option.count {
                        Text(count).monospacedDigit()
                    }
                }
                .font(.caption)
                .foregroundStyle((option.mode == selection ? chrome.foreground : chrome.mutedForeground).swiftUIColor)
                .padding(6)
                .background {
                    if option.mode == selection {
                        RoundedRectangle(cornerRadius: 4).fill(chrome.selection.swiftUIColor)
                    }
                }
            }
        }
        .padding(6)
    }
}
