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
        HStack(spacing: 6) {
            Button("Cancel", action: onCancel)
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)
            Button(action: onConfirm) {
                Text(verbatim: title)
            }
            .buttonStyle(.borderedProminent)
            .tint(chrome.accent.swiftUIColor)
        }
    }
}
