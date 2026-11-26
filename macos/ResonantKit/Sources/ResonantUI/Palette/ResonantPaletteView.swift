import ResonantCore
import SwiftUI

/// The command palette, drawn in the mock's popover style (yoMDo "Add project" popover, the only mocked search list).
public struct ResonantPaletteView: View {
    private static let width: CGFloat = 340
    private static let rowHeight: CGFloat = 28
    private static let rowSpacing: CGFloat = 1
    private static let listInset: CGFloat = 6
    private static let visibleRows = 12

    private let config: ResonantConfig
    private let onCommand: (ResonantCommand) -> Void
    @Environment(\.chromeTheme) private var chrome
    @FocusState private var searchFocused: Bool
    @State private var query = ""

    public init(config: ResonantConfig, onCommand: @escaping (ResonantCommand) -> Void) {
        self.config = config
        self.onCommand = onCommand
    }

    public var body: some View {
        VStack(spacing: 0) {
            searchRow
            commandList
        }
        .frame(width: Self.width)
        .background(chrome.raised.swiftUIColor, in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(chrome.border.swiftUIColor) }
        .compositingGroup()
        .shadow(color: .black.opacity(0.4), radius: 3, y: 2)
        .shadow(color: .black.opacity(0.6), radius: 20, y: 16)
        .onAppear { searchFocused = true }
    }

    private var searchRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .resizable()
                .scaledToFit()
                .frame(width: 14, height: 14)
                .foregroundStyle(chrome.faintForeground.swiftUIColor)
                .accessibilityHidden(true)
            TextField("", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(chrome.foreground.swiftUIColor)
                .tint(chrome.accent.swiftUIColor)
                // AppKit draws a TextField prompt in system grey whatever colour it is given.
                .overlay(alignment: .leading) {
                    if query.isEmpty {
                        Text("Search commands…")
                            .foregroundStyle(chrome.faintForeground.swiftUIColor)
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityLabel("Search commands")
                .focused($searchFocused)
                .onSubmit { if let entry = matches.first { onCommand(entry.command) } }
            Text("esc")
                .font(.system(size: 11))
                .foregroundStyle(chrome.faintForeground.swiftUIColor)
        }
        .padding(.horizontal, 14)
        .frame(height: 42)
        .overlay(alignment: .bottom) { Rectangle().fill(chrome.border.swiftUIColor).frame(height: 1) }
    }

    @ViewBuilder private var commandList: some View {
        let entries = matches
        if entries.isEmpty {
            Text("No matching commands")
                .font(.system(size: 13))
                .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10 + Self.listInset)
                .frame(height: Self.rowHeight + 2 * Self.listInset)
        } else {
            let shown = CGFloat(min(entries.count, Self.visibleRows))
            ScrollView {
                VStack(spacing: Self.rowSpacing) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        row(entry, isSelected: index == 0)
                    }
                }
                .padding(Self.listInset)
            }
            .scrollIndicators(.never)
            .frame(height: shown * Self.rowHeight + (shown - 1) * Self.rowSpacing + 2 * Self.listInset)
        }
    }

    private var matches: [PaletteCommand] {
        let all = PaletteCommand.all(in: config)
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !search.isEmpty else { return all }
        return all.filter { $0.title.localizedStandardContains(search) }
    }

    /// The selected row is the one Return runs, so it is always the first match.
    private func row(_ entry: PaletteCommand, isSelected: Bool) -> some View {
        Button { onCommand(entry.command) } label: {
            HStack(spacing: 10) {
                Text(entry.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle((isSelected ? chrome.strongForeground : chrome.foreground).swiftUIColor)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let shortcut = entry.shortcut {
                    Text(verbatim: shortcut)
                        .font(.system(size: 11))
                        .tracking(0.4)
                        .foregroundStyle((isSelected ? chrome.mutedForeground : chrome.faintForeground).swiftUIColor)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: Self.rowHeight)
            .background(isSelected ? chrome.selection.swiftUIColor : .clear, in: .rect(cornerRadius: 7))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
