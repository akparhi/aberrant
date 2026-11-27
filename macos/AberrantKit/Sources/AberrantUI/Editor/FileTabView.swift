import AberrantCore
import AberrantEditor
import SwiftUI

public struct FileTabView<Editor: View>: View {
    public enum Status {
        case clean
        case unsaved
        case conflict(keepDraft: () -> Void, useDiskVersion: () -> Void)
        case deletedOnDisk(keepDraft: () -> Void, discardDraft: () -> Void)
    }

    @Environment(\.chromeTheme) private var chrome
    private let document: DocumentSnapshot
    private let status: Status
    private let openInEditor: AnyView?
    private let editor: Editor

    public init(document: DocumentSnapshot, @ViewBuilder editor: () -> Editor) {
        self.init(document: document, status: .clean, openInEditor: nil, editor: editor)
    }

    public init(
        document: DocumentSnapshot, status: Status, openInEditor: AnyView?,
        @ViewBuilder editor: () -> Editor
    ) {
        self.document = document
        self.status = status
        self.openInEditor = openInEditor
        self.editor = editor()
    }

    public var body: some View {
        VStack(spacing: 0) {
            switch status {
            case .conflict(let keepDraft, let useDiskVersion):
                conflictBar("This file changed on disk.", "Use Disk Version", keepDraft, useDiskVersion)
            case .deletedOnDisk(let keepDraft, let discardDraft):
                conflictBar("This file was deleted on disk.", "Discard Draft", keepDraft, discardDraft)
            case .clean, .unsaved:
                EmptyView()
            }

            editor
                .environment(\.editorChrome, chrome)
                .environment(\.editorFonts, EditorFonts(text: TextStyle.code.nsFont, gutter: TextStyle.gutter.nsFont))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .overlay(alignment: .topTrailing) {
                    HStack(spacing: 8) {
                        if showsUnsavedStatus {
                            Text("Unsaved changes")
                                .textStyle(.caption)
                                .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                        }
                        openInEditor
                    }
                    .padding(.top, 8)
                    .padding(.trailing, 12)
                }
        }
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.background.swiftUIColor)
    }

    private var showsUnsavedStatus: Bool {
        if case .unsaved = status { return true }
        return false
    }

    private func conflictBar(
        _ message: LocalizedStringKey, _ discardLabel: LocalizedStringKey,
        _ keepDraft: @escaping () -> Void, _ discardDraft: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(chrome.attention.swiftUIColor)
                .accessibilityHidden(true)
            Text(message)
            Spacer(minLength: 4)
            Button("Keep Draft", action: keepDraft)
            Button(discardLabel, action: discardDraft)
        }
        .textStyle(.secondary)
        .buttonStyle(.bordered)
        .controlSize(.small)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(chrome.raised.swiftUIColor)
    }
}
