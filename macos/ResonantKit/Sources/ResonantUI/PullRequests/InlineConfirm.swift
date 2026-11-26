import SwiftUI

public struct InlineConfirm: View {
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
        Text(verbatim: title)
    }
}
