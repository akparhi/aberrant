import SwiftUI

public struct InlineConfirm: View {
    @Environment(\.chromeTheme) private var chrome
    private let title: String
    private let onConfirm: () -> Void
    private let onCancel: () -> Void

    public init(
        title: String,
        onConfirm: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.title = title
        self.onConfirm = onConfirm
        self.onCancel = onCancel
    }

    public var body: some View {
        HStack(spacing: 8) {
            Button(action: onCancel) {
                Text("Cancel")
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                    .frame(height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            Button(action: onConfirm) {
                HStack(spacing: 6) {
                    MergeGlyph()
                    Text(verbatim: title)
                        .fontWeight(.semibold)
                }
                .foregroundStyle(chrome.accent.swiftUIColor)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(chrome.selection.swiftUIColor, in: .rect(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(chrome.accent.swiftUIColor, lineWidth: 1.5))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .font(.system(size: 12, weight: .medium))
        .fixedSize()
    }
}
