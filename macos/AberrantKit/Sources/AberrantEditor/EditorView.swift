import AppKit
import AberrantCore
import SwiftUI

private struct EditorChromeKey: EnvironmentKey {
    static let defaultValue: ChromeTheme? = nil
}

private struct EditorFontsKey: EnvironmentKey {
    static let defaultValue = EditorFonts.systemMono
}

public extension EnvironmentValues {
    /// Colors the gutter like the surrounding chrome; nil derives it from the syntax theme.
    var editorChrome: ChromeTheme? {
        get { self[EditorChromeKey.self] }
        set { self[EditorChromeKey.self] = newValue }
    }

    /// The code and line-number fonts; the host passes the bundled mock fonts, which this target cannot load itself.
    var editorFonts: EditorFonts {
        get { self[EditorFontsKey.self] }
        set { self[EditorFontsKey.self] = newValue }
    }
}

public struct EditorView: EditorInterface {
    @Binding private var text: String
    @Binding private var viewState: EditorViewState
    @Environment(\.editorChrome) private var chrome
    @Environment(\.editorFonts) private var fonts
    private let theme: SyntaxTheme
    private let fileExtension: String?

    public init(text: Binding<String>, theme: SyntaxTheme, viewState: Binding<EditorViewState>) {
        self.init(text: text, theme: theme, viewState: viewState, fileExtension: nil)
    }

    /// Highlights the text with the grammar for `fileExtension` when aberrant has one.
    public init(text: Binding<String>, theme: SyntaxTheme, viewState: Binding<EditorViewState>, fileExtension: String?) {
        _text = text
        _viewState = viewState
        self.theme = theme
        self.fileExtension = fileExtension
    }

    public var body: some View {
        EditorSurface(text: $text, viewState: $viewState, theme: theme, chrome: chrome, fonts: fonts,
                      fileExtension: fileExtension)
    }
}

// NSFont is immutable, so sharing one across actors is safe.
public struct EditorFonts: Equatable, @unchecked Sendable {
    public let text: NSFont
    public let gutter: NSFont

    public init(text: NSFont, gutter: NSFont) {
        self.text = text
        self.gutter = gutter
    }

    static let systemMono = EditorFonts(
        text: .monospacedSystemFont(ofSize: 16, weight: .regular), gutter: .monospacedSystemFont(ofSize: 14.5, weight: .regular)
    )

    /// TextKit 2 sits glyphs on the bottom of a fixed-height line and ignores the height once a baseline offset
    /// is set, so the text container moves up by this much and rows are drawn back down to center the glyphs.
    var glyphLift: CGFloat { (EditorMetrics.lineHeight - (text.ascender - text.descender)) / 2 }

    var attributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = EditorMetrics.lineHeight
        paragraph.maximumLineHeight = EditorMetrics.lineHeight
        return [.font: text, .paragraphStyle: paragraph]
    }
}

enum EditorMetrics {
    static let lineHeight: CGFloat = 25
    static let topInset: CGFloat = 8
    static let codeInset: CGFloat = 12
}

struct EditorSurface: NSViewRepresentable {
    let text: Binding<String>
    let viewState: Binding<EditorViewState>
    let theme: SyntaxTheme
    let chrome: ChromeTheme?
    let fonts: EditorFonts
    let fileExtension: String?

    func makeCoordinator() -> Coordinator { Coordinator(highlighter: fileExtension.flatMap(Highlighter.init)) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let editor = EditorTextView(usingTextLayoutManager: true)
        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticTextCompletionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.allowsUndo = true
        editor.isVerticallyResizable = true
        editor.autoresizingMask = .width
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.lineFragmentPadding = 0
        scroll.documentView = editor
        context.coordinator.connect(editor, to: scroll)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.update(text: text, state: viewState, theme: theme, chrome: chrome, fonts: fonts)
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.disconnect()
        guard let editor = scroll.documentView as? EditorTextView else { return }
        editor.string = ""
        editor.gutter = EditorGutter()
        scroll.documentView = nil
        if let layout = editor.textLayoutManager {
            layout.textContentManager?.removeTextLayoutManager(layout)
        }
    }
}

final class EditorTextView: NSTextView {
    var gutter = EditorGutter()
    private var gutterBackground = NSColor.clear
    private var gutterBorder = NSColor.clear
    private var gutterColor = NSColor.secondaryLabelColor
    private var activeGutterColor = NSColor.labelColor
    private var activeLineColor = NSColor.clear
    private var fonts = EditorFonts.systemMono
    private(set) var baseAttributes: [NSAttributedString.Key: Any] = [:]

    override func didChangeText() {
        gutter.update(string)
        needsDisplay = true
        super.didChangeText()
    }

    /// Ghostty leaves Edit > Undo and Redo without ⌘Z and ⇧⌘Z (its undo bindings are performable, which keeps them off
    /// the menu), so the focused editor sends those actions up its own responder chain to its window, key or not.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.charactersIgnoringModifiers?.lowercased() == "z" else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.modifierFlags.intersection([.command, .shift, .option, .control]) {
        case .command: return tryToPerform(Selector(("undo:")), with: self)
        case [.command, .shift]: return tryToPerform(Selector(("redo:")), with: self)
        default: return super.performKeyEquivalent(with: event)
        }
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        needsDisplay = true
        // A plain-text NSTextView types in its base color; match the text before the caret until the highlight lands.
        let caret = selectedRange().location
        let before = caret > 0 && caret <= textStorage?.length ?? 0
            ? textStorage?.attribute(.foregroundColor, at: caret - 1, effectiveRange: nil) : nil
        typingAttributes[.foregroundColor] = before ?? textColor
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let manager = textLayoutManager,
              let viewport = manager.textViewportLayoutController.viewportRange else { return }
        let gutterEdge = visibleRect.minX + EditorGutter.width
        let numberEdge = gutterEdge - EditorMetrics.codeInset
        gutterBackground.setFill()
        rect.intersection(NSRect(x: visibleRect.minX, y: rect.minY, width: EditorGutter.width, height: rect.height)).fill()
        gutterBorder.setFill()
        rect.intersection(NSRect(x: gutterEdge - 0.5, y: rect.minY, width: 1, height: rect.height)).fill()
        let selectedLine = gutter.line(containing: selectedRange().location)
        let origin = textContainerOrigin
        manager.enumerateTextLayoutFragments(from: viewport.location, options: [.ensuresExtraLineFragment]) { fragment in
            let frame = fragment.layoutFragmentFrame.offsetBy(dx: origin.x, dy: origin.y + fonts.glyphLift)
            if frame.minY >= rect.maxY { return false }
            if frame.maxY <= rect.minY { return true }
            let offset = manager.offset(from: manager.documentRange.location, to: fragment.rangeInElement.location)
            let line = gutter.line(containing: offset)
            if line == selectedLine {
                CurrentLine.draw(in: rect, fragment: frame, color: activeLineColor)
            }
            var firstRow = frame
            firstRow.size.height = fragment.textLineFragments.first?.typographicBounds.height ?? frame.height
            gutter.draw(line, trailing: numberEdge, row: firstRow, font: fonts.gutter,
                        color: line == selectedLine ? activeGutterColor : gutterColor)
            if let extra = fragment.textLineFragments.last, extra.characterRange.length == 0, line < gutter.lineCount {
                let frame = extra.typographicBounds.offsetBy(dx: frame.minX, dy: frame.minY)
                if line + 1 == selectedLine {
                    CurrentLine.draw(in: rect, fragment: frame, color: activeLineColor)
                }
                gutter.draw(line + 1, trailing: numberEdge, row: frame, font: fonts.gutter,
                            color: line + 1 == selectedLine ? activeGutterColor : gutterColor)
            }
            return true
        }
    }

    func apply(_ theme: SyntaxTheme, chrome: ChromeTheme?, fonts: EditorFonts) {
        self.fonts = fonts
        font = fonts.text
        textContainerInset = NSSize(width: EditorGutter.width + EditorMetrics.codeInset,
                                    height: EditorMetrics.topInset - fonts.glyphLift)
        let foreground = NSColor(theme.foreground)
        backgroundColor = NSColor(theme.background)
        textColor = foreground
        insertionPointColor = foreground
        baseAttributes = fonts.attributes.merging([.foregroundColor: foreground]) { $1 }
        typingAttributes = baseAttributes
        let derivedNumbers = foreground.blended(withFraction: 0.42, of: backgroundColor) ?? foreground
        gutterBackground = chrome.map { NSColor($0.surface) } ?? backgroundColor
        gutterBorder = chrome.map { NSColor($0.border) } ?? derivedNumbers.withAlphaComponent(0.12)
        gutterColor = chrome.map { NSColor($0.faintForeground) } ?? derivedNumbers
        activeGutterColor = chrome.map { NSColor($0.strongForeground) } ?? foreground
        activeLineColor = chrome.map { NSColor($0.hover) } ?? NSColor(theme.background, mixedWith: theme.foreground, by: 0.02)
        selectedTextAttributes = [.backgroundColor: chrome.map { NSColor($0.textSelection) } ?? foreground.withAlphaComponent(0.22)]
        needsDisplay = true
    }
}

private extension NSColor {
    convenience init(_ color: ThemeColor) {
        self.init(srgbRed: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255,
                  blue: CGFloat(color.blue) / 255, alpha: 1)
    }

    convenience init(_ color: ThemeColor, mixedWith other: ThemeColor, by amount: Double) {
        func channel(_ start: UInt8, _ end: UInt8) -> CGFloat {
            ((Double(start) + (Double(end) - Double(start)) * amount).rounded() / 255)
        }
        self.init(srgbRed: channel(color.red, other.red), green: channel(color.green, other.green),
                  blue: channel(color.blue, other.blue), alpha: 1)
    }
}
