import ResonantCore
import SwiftUI

public struct ResonantPaletteView: View {
    private let config: ResonantConfig
    private let onCommand: (ResonantCommand) -> Void
    @Environment(\.chromeTheme) private var chrome

    public init(config: ResonantConfig, onCommand: @escaping (ResonantCommand) -> Void) {
        self.config = config
        self.onCommand = onCommand
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Command Palette")
                .font(.headline)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            Rectangle().fill(chrome.border.swiftUIColor).frame(height: 1)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(PaletteCommand.all(in: config)) { entry in
                        Button { onCommand(entry.command) } label: {
                            HStack {
                                Text(entry.title)
                                Spacer(minLength: 12)
                                if let keys = entry.shortcutKeys {
                                    Text(keys.joined(separator: " + "))
                                        .font(.caption)
                                        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.raised.swiftUIColor)
        .clipShape(.rect(cornerRadius: 8))
    }
}
