import AberrantCore
import AppKit
import SwiftUI

/// Finds, remembers and launches the desktop editors in `ExternalEditor`, behind NSWorkspace.
@MainActor
enum EditorLauncher {
    struct Installed: Identifiable {
        let editor: ExternalEditor
        let app: URL
        var id: ExternalEditor { editor }

        func icon(size: CGFloat) -> NSImage {
            let icon = NSWorkspace.shared.icon(forFile: app.path)
            icon.size = NSSize(width: size, height: size)
            return icon
        }
    }

    private static let preferenceKey = "aberrant.preferredEditor"

    static func installed() -> [Installed] {
        ExternalEditor.allCases.compactMap { editor in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: editor.bundleID).map { Installed(editor: editor, app: $0) }
        }
    }

    static func preferred(in installed: [Installed]) -> Installed? {
        let stored = UserDefaults.standard.string(forKey: preferenceKey)
        let editor = ExternalEditor.preferred(stored: stored, installed: installed.map(\.editor))
        return installed.first { $0.editor == editor }
    }

    static func prefer(_ editor: Installed) {
        UserDefaults.standard.set(editor.editor.bundleID, forKey: preferenceKey)
    }

    /// Opens a file at `line` in the editor, or a folder; a missing CLI opens the file without a line.
    static func open(_ url: URL, line: Int?, in editor: Installed) {
        if let line {
            let command = editor.editor.gotoCommand(app: editor.app, file: url, line: line)
            if FileManager.default.isExecutableFile(atPath: command.executable.path) {
                let process = Process()
                process.executableURL = command.executable
                process.arguments = command.arguments
                process.standardInput = nil
                if (try? process.run()) != nil { return }
            }
        }
        NSWorkspace.shared.open([url], withApplicationAt: editor.app, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Opens in the preferred editor, or reveals in Finder when none is installed.
    static func openInPreferred(_ url: URL, line: Int?) {
        guard let editor = preferred(in: installed()) else { return reveal(url) }
        open(url, line: line, in: editor)
    }

    static func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

/// The file tab's split button: open the file at the cursor line in the preferred editor, or pick another.
struct OpenInEditorButton: View {
    let file: URL
    let line: () -> Int
    @Environment(\.chromeTheme) private var chrome
    @State private var installed = EditorLauncher.installed()

    var body: some View {
        let preferred = EditorLauncher.preferred(in: installed)
        HStack(spacing: 0) {
            Button {
                if let preferred { EditorLauncher.open(file, line: line(), in: preferred) } else { EditorLauncher.reveal(file) }
            } label: {
                HStack(spacing: 5) {
                    if let preferred {
                        Image(nsImage: preferred.icon(size: 14))
                    } else {
                        Image(systemName: "folder").frame(width: 14, height: 14)
                    }
                    Text(preferred.map { "Open in \($0.editor.name)" } ?? "Reveal in Finder").textStyle(.caption)
                }
                .padding(.horizontal, 8)
                .frame(height: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(preferred.map { "Open in \($0.editor.name)  ⌘O" } ?? "Reveal in Finder")
            Rectangle().fill(chrome.border.swiftUIColor).frame(width: 1, height: 14)
            Menu {
                if installed.isEmpty {
                    Button("No installed editors found") {}.disabled(true)
                }
                ForEach(installed) { editor in
                    let isPreferred = editor.editor == preferred?.editor
                    Toggle(isOn: Binding(get: { isPreferred }, set: { _ in
                        EditorLauncher.prefer(editor)
                        EditorLauncher.open(file, line: line(), in: editor)
                        installed = EditorLauncher.installed()
                    })) {
                        Label { Text(isPreferred ? "\(editor.editor.name)    ⌘O" : editor.editor.name) } icon: {
                            Image(nsImage: editor.icon(size: 16))
                        }
                    }
                }
                Divider()
                Button("Reveal in Finder") { EditorLauncher.reveal(file) }
            } label: {
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: 22, height: 26)
            .accessibilityLabel("Choose Editor")
        }
        .onAppear { installed = EditorLauncher.installed() }
        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
        .background(chrome.raised.swiftUIColor, in: RoundedRectangle(cornerRadius: 6))
    }
}

/// The files panel's icon-only button that opens the project folder in the preferred editor.
struct OpenProjectInEditorButton: View {
    let root: URL
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        let preferred = EditorLauncher.preferred(in: EditorLauncher.installed())
        Button {
            EditorLauncher.openInPreferred(root, line: nil)
        } label: {
            Group {
                if let preferred {
                    Image(nsImage: preferred.icon(size: 14))
                } else {
                    Image(systemName: "folder").font(.system(size: 11, weight: .semibold))
                }
            }
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(chrome.faintForeground.swiftUIColor)
        .help(preferred.map { "Open project in \($0.editor.name)  ⇧⌘O" } ?? "Reveal project in Finder  ⇧⌘O")
        .accessibilityLabel(preferred.map { "Open project in \($0.editor.name)" } ?? "Reveal project in Finder")
    }
}
