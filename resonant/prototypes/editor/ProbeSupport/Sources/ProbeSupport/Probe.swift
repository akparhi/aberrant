import AppKit
import Darwin

public struct SyntaxTheme {
    public init() {}

    public let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    public let background = NSColor(srgbRed: 0.09, green: 0.10, blue: 0.14, alpha: 1)
    public let text = NSColor(srgbRed: 0.86, green: 0.90, blue: 0.96, alpha: 1)
    public let currentLine = NSColor(srgbRed: 0.18, green: 0.21, blue: 0.29, alpha: 1)
    public let selection = NSColor(srgbRed: 0.26, green: 0.35, blue: 0.59, alpha: 1)
    public let keyword = NSColor(srgbRed: 0.93, green: 0.62, blue: 0.96, alpha: 1)
    public let string = NSColor(srgbRed: 0.62, green: 0.91, blue: 0.69, alpha: 1)
    public let number = NSColor(srgbRed: 0.99, green: 0.78, blue: 0.55, alpha: 1)
    public let comment = NSColor(srgbRed: 0.55, green: 0.63, blue: 0.71, alpha: 1)
    public var gutter: NSColor { text.withAlphaComponent(0.35) }
}

@MainActor public struct Editor {
    public let controller: NSViewController
    public let input: NSView
    public let text: () -> String
    public let select: (NSRange) -> Void
    public let find: ((NSMenuItem) -> Void)?
    public let status: () -> String

    public init(controller: NSViewController, input: NSView, text: @escaping () -> String,
                select: @escaping (NSRange) -> Void, find: ((NSMenuItem) -> Void)?,
                status: @escaping () -> String = { "ok" }) {
        self.controller = controller
        self.input = input
        self.text = text
        self.select = select
        self.find = find
        self.status = status
    }
}

@MainActor public final class Probe: NSObject, NSApplicationDelegate, NSWindowDelegate {
    public typealias MakeEditor = (String, URL, SyntaxTheme, Bool, Bool) throws -> Editor
    private struct Document {
        let url: URL
        let window: NSWindow
        let editor: Editor
    }
    private let makeEditor: MakeEditor
    private let name: String
    private let hasFindMenu: Bool
    private let arguments = Array(CommandLine.arguments.dropFirst())
    private var documents: [Document] = []
    private var emptyWindow: NSWindow?

    public init(_ name: String, hasFindMenu: Bool = true, makeEditor: @escaping MakeEditor) {
        self.name = name
        self.hasFindMenu = hasFindMenu
        self.makeEditor = makeEditor
    }

    public func run() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.delegate = self
        app.run()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit \(name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        menu.addItem(appItem)
        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        let save = fileMenu.addItem(withTitle: "Save", action: #selector(saveDocument(_:)), keyEquivalent: "s")
        save.target = self
        if hasFindMenu {
            let find = fileMenu.addItem(withTitle: "Find", action: #selector(findDocument(_:)), keyEquivalent: "f")
            find.target = self
            find.tag = NSTextFinder.Action.showFindInterface.rawValue
        }
        fileItem.submenu = fileMenu
        menu.addItem(fileItem)
        NSApplication.shared.mainMenu = menu
        if arguments.first == "--bench" {
            let window = makeWindow(title: "\(name): empty baseline", index: 0)
            window.contentView = NSView(frame: window.contentRect(forFrameRect: window.frame))
            window.orderFront(nil)
            emptyWindow = window
            reply("READY")
            DispatchQueue.global().async { [weak self] in
                while let command = readLine() {
                    DispatchQueue.main.sync { self?.handle(command) }
                    if command == "quit" { return }
                }
                DispatchQueue.main.async { NSApplication.shared.stop(nil) }
            }
        } else if let path = arguments.first(where: { !$0.hasPrefix("--") }) {
            do {
                try open(URL(fileURLWithPath: path), key: true)
                NSApplication.shared.activate(ignoringOtherApps: true)
            } catch {
                NSAlert(error: error).runModal()
                NSApplication.shared.terminate(nil)
            }
        } else {
            FileHandle.standardError.write(Data("Usage: \(name) <file> [--notes] [--plain]\n".utf8))
            NSApplication.shared.terminate(nil)
        }
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        arguments.first != "--bench"
    }

    private func makeWindow(title: String, index: Int) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 220 + index * 12, y: 180 - index * 8, width: 900, height: 620),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.delegate = self
        return window
    }

    private func open(_ url: URL, key: Bool) throws {
        let text = try String(contentsOf: url, encoding: .utf8)
        let editor = try makeEditor(text, url, SyntaxTheme(), arguments.contains("--notes"),
                                    arguments.contains("--plain") || text.utf8.count > 1_000_000)
        let window = makeWindow(title: "\(name): \(url.lastPathComponent)", index: documents.count)
        window.contentViewController = editor.controller
        window.setContentSize(NSSize(width: 900, height: 620))

        documents.append(Document(url: url, window: window, editor: editor))
        if key { window.makeKeyAndOrderFront(nil) } else { window.orderFront(nil) }
        window.makeFirstResponder(editor.input)
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
    }

    public func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        window.contentViewController = nil
        documents.removeAll { $0.window === window }
    }

    @objc private func saveDocument(_ sender: Any?) {
        guard let document = documents.first(where: { $0.window.isKeyWindow }) else { return }
        do { try document.editor.text().write(to: document.url, atomically: true, encoding: .utf8) }
        catch { NSAlert(error: error).runModal() }
    }

    @objc private func findDocument(_ sender: NSMenuItem) {
        documents.first(where: { $0.window.isKeyWindow })?.editor.find?(sender)
    }

    private func reply(_ response: String) {
        FileHandle.standardOutput.write(Data("PROBE \(response)\n".utf8))
    }

    private func handle(_ command: String) {
        let parts = command.split(separator: "\t").map(String.init)
        do {
            switch parts.first {
            case "open" where parts.count == 2:
                try open(URL(fileURLWithPath: parts[1]), key: false)
                reply("OPEN \(documents.count)")
            case "release":
                for document in documents { document.window.close() }
                reply("RELEASE \(documents.count)")
            case "key":
                guard let document = documents.last else { throw CocoaError(.fileReadUnknown) }
                reply(try keystroke(document))
            case "status":
                reply("STATUS \(documents.map { $0.editor.status() }.joined(separator: ","))")
            case "shot" where parts.count == 2:
                NSApplication.shared.activate(ignoringOtherApps: true)
                documents.last?.window.makeKeyAndOrderFront(nil)

                guard let document = documents.last, let view = document.window.contentView else {
                    throw CocoaError(.fileWriteUnknown)
                }
                document.editor.select(NSRange(location: 4, length: 6))
                view.layoutSubtreeIfNeeded()
                document.window.displayIfNeeded()
                guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                    reply("ERROR screenshot unavailable for \(view.bounds) on \(NSScreen.screens.count) screens")
                    return
                }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                guard let png = bitmap.representation(using: .png, properties: [:]) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                try png.write(to: URL(fileURLWithPath: parts[1]))
                reply("SHOT")
            case "quit": NSApplication.shared.terminate(nil)
            default: reply("ERROR unknown command")
            }
        } catch { reply("ERROR \(error)") }
    }

    private func keystroke(_ document: Document) throws -> String {
        let editor = document.editor
        let before = editor.text()
        let location = 4
        editor.select(NSRange(location: location, length: 0))
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: document.window.windowNumber, context: nil,
                                           characters: "z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let start = DispatchTime.now().uptimeNanoseconds
        editor.input.keyDown(with: event)
        document.window.contentView?.layoutSubtreeIfNeeded()
        document.window.displayIfNeeded()
        CATransaction.flush()
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        let expected = (before as NSString).replacingCharacters(in: NSRange(location: location, length: 0), with: "z")
        guard editor.text() == expected else { throw CocoaError(.fileReadCorruptFile) }
        return "KEY \(elapsed)"
    }
}
