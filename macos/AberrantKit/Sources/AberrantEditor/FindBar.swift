import Foundation
import AberrantCore
import SwiftUI

public struct EditorFind: Equatable, Sendable {
    public enum Direction: Sendable { case previous, next }
    public enum Wrap: Equatable, Sendable { case top, bottom }

    public private(set) var query = ""
    public private(set) var matches: [NSRange] = []
    public private(set) var wrap: Wrap?
    private var index: Int?

    public init() {}

    public var ordinal: Int? { index.map { $0 + 1 } }
    public var currentMatch: NSRange? { index.map { matches[$0] } }

    public mutating func search(_ query: String, in document: String) {
        self.query = query
        wrap = nil
        matches.removeAll(keepingCapacity: true)
        index = nil
        guard !query.isEmpty else { return }

        let text = document as NSString
        var remaining = NSRange(location: 0, length: text.length)
        while remaining.length > 0 {
            let match = text.range(of: query, options: [.caseInsensitive, .literal], range: remaining)
            guard match.location != NSNotFound, match.length > 0 else { break }
            matches.append(match)
            let end = NSMaxRange(match)
            remaining = NSRange(location: end, length: text.length - end)
        }
        if !matches.isEmpty { index = 0 }
    }

    public mutating func move(_ direction: Direction) {
        guard let index else { return }
        wrap = nil
        switch direction {
        case .previous:
            self.index = index == 0 ? matches.count - 1 : index - 1
            if index == 0 { wrap = .bottom }
        case .next:
            self.index = index == matches.count - 1 ? 0 : index + 1
            if index == matches.count - 1 { wrap = .top }
        }
    }
}

public struct FindBar: View {
    @Binding private var search: EditorFind
    @FocusState private var queryFocused: Bool
    private let document: String
    private let theme: ChromeTheme
    private let onMatch: (NSRange?) -> Void
    private let onClose: () -> Void

    public init(
        search: Binding<EditorFind>, document: String, theme: ChromeTheme,
        onMatch: @escaping (NSRange?) -> Void, onClose: @escaping () -> Void
    ) {
        _search = search
        self.document = document
        self.theme = theme
        self.onMatch = onMatch
        self.onClose = onClose
    }

    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(color(theme.mutedForeground))
                .accessibilityHidden(true)
            TextField("Find in file", text: Binding(get: { search.query }, set: updateQuery))
                .textFieldStyle(.plain)
                .focused($queryFocused)
                .onSubmit { move(.next) }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(color(theme.raised), in: RoundedRectangle(cornerRadius: 4))
            Text(status)
                .fixedSize()
                .monospacedDigit()
                .foregroundStyle(color(search.wrap == nil ? theme.mutedForeground : theme.accent))
                .accessibilityLabel(Text(accessibleStatus))
            HStack(spacing: 2) {
                button("Previous match", icon: "arrowtriangle.up.fill") { move(.previous) }
                button("Next match", icon: "arrowtriangle.down.fill") { move(.next) }
            }
            .disabled(search.currentMatch == nil)
            .opacity(search.currentMatch == nil ? 0.45 : 1)
            button("Close find", icon: "xmark.circle.fill", action: onClose)
        }
        // PostScript name: a weight on a custom family name falls back to Helvetica.
        .font(.custom("Inter-Regular", fixedSize: 13.5))
        .foregroundStyle(color(theme.foreground))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(color(theme.surface))
        .overlay(alignment: .bottom) { Rectangle().fill(color(theme.border)).frame(height: 1) }
        .onAppear { queryFocused = true }
        .onExitCommand(perform: onClose)
        .onChange(of: document) { _ in updateQuery(search.query) }
    }

    private var status: String {
        guard !search.query.isEmpty else { return "" }
        guard let ordinal = search.ordinal else { return "No matches" }
        let count = "\(ordinal) of \(search.matches.count)"
        switch search.wrap {
        case .top: return "\(count) · Wrapped to top"
        case .bottom: return "\(count) · Wrapped to bottom"
        case nil: return count
        }
    }

    private var accessibleStatus: String {
        search.ordinal == nil ? status : "Match \(status)"
    }

    private func updateQuery(_ query: String) {
        search.search(query, in: document)
        onMatch(search.currentMatch)
    }

    private func move(_ direction: EditorFind.Direction) {
        guard search.currentMatch != nil else { return }
        search.move(direction)
        onMatch(search.currentMatch)
    }

    private func button(_ label: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
        .help(label)
    }

    private func color(_ color: ThemeColor) -> Color {
        Color(.sRGB, red: Double(color.red) / 255, green: Double(color.green) / 255, blue: Double(color.blue) / 255)
    }
}
