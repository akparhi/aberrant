import AppKit
import ResonantCore
import SwiftUI

public struct EditorView: EditorInterface {
    @Binding private var text: String
    @Binding private var viewState: EditorViewState
    private let theme: SyntaxTheme

    public init(text: Binding<String>, theme: SyntaxTheme, viewState: Binding<EditorViewState>) {
        _text = text
        _viewState = viewState
        self.theme = theme
    }

    public var body: some View {
        EditorSurface(text: $text, viewState: $viewState, theme: theme)
    }
}

struct EditorSurface: NSViewRepresentable {
    let text: Binding<String>
    let viewState: Binding<EditorViewState>
    let theme: SyntaxTheme

    func makeCoordinator() -> Coordinator { Coordinator() }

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
        editor.textContainerInset = NSSize(width: EditorGutter.width + 8, height: 8)
        editor.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        scroll.documentView = editor
        context.coordinator.connect(editor, to: scroll)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.update(text: text, state: viewState, theme: theme)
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
    var gutterColor = NSColor.secondaryLabelColor
    var activeLineColor = NSColor.clear

    override func didChangeText() {
        gutter.update(string)
        needsDisplay = true
        super.didChangeText()
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        needsDisplay = true
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let manager = textLayoutManager,
              let viewport = manager.textViewportLayoutController.viewportRange,
              let font else { return }
        let gutterEdge = visibleRect.minX + EditorGutter.width
        gutterColor.withAlphaComponent(0.12).setFill()
        rect.intersection(NSRect(x: gutterEdge, y: rect.minY, width: 1, height: rect.height)).fill()
        let selectedLine = gutter.line(containing: selectedRange().location)
        let origin = textContainerOrigin
        manager.enumerateTextLayoutFragments(from: viewport.location, options: [.ensuresExtraLineFragment]) { fragment in
            let frame = fragment.layoutFragmentFrame.offsetBy(dx: origin.x, dy: origin.y)
            if frame.minY >= rect.maxY { return false }
            if frame.maxY <= rect.minY { return true }
            let offset = manager.offset(from: manager.documentRange.location, to: fragment.rangeInElement.location)
            let line = gutter.line(containing: offset)
            if line == selectedLine {
                CurrentLine.draw(in: rect, fragment: frame, color: activeLineColor)
            }
            gutter.draw(line, trailing: gutterEdge - 8, top: frame.minY, font: font,
                        color: line == selectedLine ? textColor ?? gutterColor : gutterColor)
            if let extra = fragment.textLineFragments.last, extra.characterRange.length == 0, line < gutter.lineCount {
                let frame = extra.typographicBounds.offsetBy(dx: frame.minX, dy: frame.minY)
                if line + 1 == selectedLine {
                    CurrentLine.draw(in: rect, fragment: frame, color: activeLineColor)
                }
                gutter.draw(line + 1, trailing: gutterEdge - 8, top: frame.minY, font: font,
                            color: line + 1 == selectedLine ? textColor ?? gutterColor : gutterColor)
            }
            return true
        }
    }

    func apply(_ theme: SyntaxTheme) {
        let foreground = NSColor(theme.foreground)
        backgroundColor = NSColor(theme.background)
        textColor = foreground
        insertionPointColor = foreground
        gutterColor = foreground.blended(withFraction: 0.42, of: backgroundColor) ?? foreground
        activeLineColor = backgroundColor.blended(withFraction: 0.07, of: foreground) ?? backgroundColor
        selectedTextAttributes = [.backgroundColor: foreground.withAlphaComponent(0.22)]
        needsDisplay = true
    }
}

private extension NSColor {
    convenience init(_ color: ThemeColor) {
        self.init(srgbRed: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255,
                  blue: CGFloat(color.blue) / 255, alpha: 1)
    }
}
