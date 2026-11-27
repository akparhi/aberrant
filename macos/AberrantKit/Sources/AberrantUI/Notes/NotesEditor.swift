import AppKit
import AberrantCore
import SwiftUI

struct NotesEditor: NSViewRepresentable {
    @Binding var content: String
    let chrome: ChromeTheme

    func makeCoordinator() -> Coordinator { Coordinator(content: $content, chrome: chrome) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = OverlayScrollView()
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        let text = NotesTextView(usingTextLayoutManager: false)
        text.frame = NSRect(origin: .zero, size: scroll.contentSize)
        text.autoresizingMask = [.width]
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.lineFragmentPadding = 0
        text.textContainerInset = NSSize(width: NotesTextView.overhang, height: 0)
        text.drawsBackground = false
        text.isRichText = false
        text.allowsUndo = true
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.setAccessibilityLabel("Project scratchpad")
        text.delegate = context.coordinator
        text.layoutManager?.delegate = text
        scroll.documentView = text
        context.coordinator.update(text, content: $content, chrome: chrome)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NotesTextView else { return }
        context.coordinator.update(text, content: $content, chrome: chrome)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        private var content: Binding<String>
        private var chrome: ChromeTheme

        init(content: Binding<String>, chrome: ChromeTheme) {
            self.content = content
            self.chrome = chrome
        }

        func update(_ text: NotesTextView, content: Binding<String>, chrome: ChromeTheme) {
            self.content = content
            let themeChanged = self.chrome != chrome
            self.chrome = chrome
            let incoming = content.wrappedValue
            if text.string != incoming {
                let selection = text.selectedRange()
                text.textStorage?.mutableString.setString(incoming)
                let length = incoming.utf16.count
                let start = min(selection.location, length)
                text.setSelectedRange(NSRange(location: start, length: min(selection.length, length - start)))
                text.restyle(chrome)
            } else if themeChanged || text.typingAttributes[.font] == nil {
                text.restyle(chrome)
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let text = notification.object as? NotesTextView else { return }
            if !text.hasMarkedText() { text.restyle(chrome) }
            content.wrappedValue = text.string
        }
    }
}

/// Styles markdown source in place: the text stays the file's bytes, and list markers and code
/// backticks are hidden and replaced by drawn bullets, checkboxes and code pills.
final class NotesTextView: NSTextView {
    private enum Decoration {
        case bullet(marker: NSRange)
        case task(marker: NSRange, done: Bool)
        case code(span: NSRange)
    }

    private enum Metric {
        static let paragraphGap: CGFloat = 8
        static let bulletInset: CGFloat = 1.5
        static let bulletSize: CGFloat = 4
        static let doneMarkerWidth: CGFloat = 21
        static let openMarkerWidth: CGFloat = 20
        static let codePadding: CGFloat = 4
        static let checkedBoxSize: CGFloat = 13
        static let openBoxSize: CGFloat = 12
    }

    /// Room beside the text for checkbox strokes that straddle the text edge.
    static let overhang: CGFloat = 2

    private var decorations: [Decoration] = []
    private var palette = Palette(chrome: .oldestHouse)

    private struct Palette {
        let heading: NSColor
        let body: NSColor
        let faint: NSColor
        let done: NSColor
        let codeFill: NSColor
        let boxFill: NSColor

        init(chrome: ChromeTheme) {
            heading = NSColor(chrome.strongForeground.swiftUIColor)
            body = NSColor(chrome.foreground.swiftUIColor)
            faint = NSColor(chrome.faintForeground.swiftUIColor)
            codeFill = NSColor(chrome.wash.swiftUIColor)
            done = NSColor(chrome.success.swiftUIColor)
            boxFill = NSColor(chrome.background.swiftUIColor)
        }
    }

    private static let bodyFont = TextStyle.body.nsFont
    private static let codeFont = TextStyle.monoDetail.nsFont
    private static let titleFont = TextStyle.noteTitle.nsFont
    private static let headingFont = TextStyle.projectNameSelected.nsFont
    /// The mock sets a bullet as "•" and two spaces of body text.
    private static let bulletMarkerWidth = CTLineGetTypographicBounds(
        CTLineCreateWithAttributedString(NSAttributedString(string: "•  ", attributes: [.font: bodyFont])), nil, nil, nil
    )

    /// The baseline's distance below a line's top as pen.dev sets it: the ascent and descent centred in the line box.
    /// TextKit would put it at `round(lineBox + descender)`, up to a point off.
    private static func penBaseline(_ style: TextStyle) -> CGFloat {
        let font = style.nsFont
        return (style.lineBox + font.ascender + font.descender) / 2
    }

    private static func paragraph(lineHeight: CGFloat) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = lineHeight
        style.maximumLineHeight = lineHeight
        style.paragraphSpacing = Metric.paragraphGap
        return style
    }

    func restyle(_ chrome: ChromeTheme) {
        guard let storage = textStorage else { return }
        palette = Palette(chrome: chrome)
        let source = storage.string
        let base: [NSAttributedString.Key: Any] = [
            .font: Self.bodyFont,
            .foregroundColor: palette.body,
            .paragraphStyle: Self.paragraph(lineHeight: TextStyle.body.lineBox),
            .penBaseline: Self.penBaseline(.body),
        ]
        insertionPointColor = NSColor(chrome.accent.swiftUIColor)
        decorations = []
        storage.beginEditing()
        storage.setAttributes(base, range: NSRange(location: 0, length: storage.length))
        for heading in source.matches(of: #/(?m)^(#{1,6})[ \t]+[^\r\n]*/#) {
            let style: TextStyle = heading.output.1.count == 1 ? .noteTitle : .projectNameSelected
            storage.addAttributes([
                .font: style.nsFont,
                .foregroundColor: palette.heading,
                .paragraphStyle: Self.paragraph(lineHeight: style.lineBox),
                .penBaseline: Self.penBaseline(style),
            ], range: NSRange(heading.range, in: source))
        }
        for task in source.matches(of: #/(?m)^([ \t]*[-*+] \[([ xX])\] )([^\r\n]*)/#) {
            let marker = NSRange(task.output.1.startIndex..<task.output.1.endIndex, in: source)
            let done = task.output.2 != " "
            hide(marker, width: done ? Metric.doneMarkerWidth : Metric.openMarkerWidth, in: storage)
            if done {
                storage.addAttribute(.foregroundColor, value: palette.faint,
                                     range: NSRange(task.output.3.startIndex..<task.output.3.endIndex, in: source))
            }
            decorations.append(.task(marker: marker, done: done))
        }
        for bullet in source.matches(of: #/(?m)^[ \t]*[-*+] (?!\[[ xX]\] )/#) {
            let marker = NSRange(bullet.range, in: source)
            hide(marker, width: Self.bulletMarkerWidth, in: storage)
            decorations.append(.bullet(marker: marker))
        }
        for code in source.matches(of: #/`[^`\r\n]+`/#) {
            let span = NSRange(code.range, in: source)
            storage.addAttributes([.font: Self.codeFont, .foregroundColor: palette.heading], range: span)
            hide(NSRange(location: span.location, length: 1), width: Metric.codePadding, in: storage)
            hide(NSRange(location: NSMaxRange(span) - 1, length: 1), width: Metric.codePadding, in: storage)
            decorations.append(.code(span: span))
        }
        collapseBlankLines(in: storage)
        storage.endEditing()
        typingAttributes = base
        needsDisplay = true
    }

    /// Blank lines separate markdown blocks without adding space: a run of them, with the line before it, takes the
    /// height of one paragraph gap, so blocks stay `paragraphGap` apart as in the mock.
    private func collapseBlankLines(in storage: NSTextStorage) {
        let blank = NSMutableParagraphStyle()
        blank.minimumLineHeight = Metric.paragraphGap
        blank.maximumLineHeight = Metric.paragraphGap
        let text = storage.string as NSString
        var previous: NSRange?
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byParagraphs) { line, _, enclosing, _ in
            defer { previous = enclosing }
            guard let line, line.allSatisfy({ $0 == " " || $0 == "\t" }) else { return }
            storage.addAttribute(.paragraphStyle, value: blank, range: enclosing)
            guard let previous, previous.length > 0,
                  let style = storage.attribute(.paragraphStyle, at: previous.location, effectiveRange: nil) as? NSParagraphStyle,
                  let flush = style.mutableCopy() as? NSMutableParagraphStyle else { return }
            flush.paragraphSpacing = 0
            storage.addAttribute(.paragraphStyle, value: flush, range: previous)
        }
    }

    /// Makes `range` invisible and kerns it so the whole range advances exactly `width`.
    /// The kern is spread over every character because TextKit clamps a negative kern at one glyph's advance.
    private func hide(_ range: NSRange, width: CGFloat, in storage: NSTextStorage) {
        let advance = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(storage.attributedSubstring(from: range)), nil, nil, nil)
        storage.addAttributes([.foregroundColor: NSColor.clear, .kern: (width - advance) / CGFloat(range.length)], range: range)
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        for decoration in decorations {
            switch decoration {
            case let .bullet(marker):
                guard let box = lineBox(of: marker) else { continue }
                let size = Metric.bulletSize
                let center = box.minY + box.baseline - Self.bodyFont.xHeight / 2
                palette.body.setFill()
                NSBezierPath(ovalIn: NSRect(x: box.minX + Metric.bulletInset, y: center - size / 2, width: size, height: size)).fill()
            case let .task(marker, done):
                guard let box = lineBox(of: marker) else { continue }
                if done {
                    let size = Metric.checkedBoxSize
                    drawSymbol("checkmark.square.fill", in: NSRect(x: box.minX, y: box.midY - size / 2, width: size, height: size))
                } else {
                    let size = Metric.openBoxSize
                    let outline = NSRect(x: box.minX, y: box.midY - size / 2, width: size, height: size)
                    let path = NSBezierPath(roundedRect: outline, xRadius: 3, yRadius: 3)
                    path.lineWidth = 1.5
                    palette.boxFill.setFill()
                    path.fill()
                    palette.faint.setStroke()
                    path.stroke()
                }
            case let .code(span):
                guard let box = lineBox(of: span) else { continue }
                palette.codeFill.setFill()
                NSBezierPath(roundedRect: box.rect, xRadius: 3, yRadius: 3).fill()
            }
        }
    }

    private func drawSymbol(_ name: String, in rect: NSRect) {
        let config = NSImage.SymbolConfiguration(pointSize: rect.height, weight: .regular)
            .applying(.init(paletteColors: [palette.boxFill, palette.done]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return }
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private struct LineBox {
        let rect: NSRect
        let baseline: CGFloat
        var minX: CGFloat { rect.minX }
        var minY: CGFloat { rect.minY }
        var midY: CGFloat { rect.midY }
    }

    /// The horizontal extent of `range` on its first line, spanning that line's full height.
    private func lineBox(of range: NSRange) -> LineBox? {
        guard let layout = layoutManager, let container = textContainer, range.length > 0 else { return nil }
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard glyphs.length > 0 else { return nil }
        var used = NSRange()
        let line = layout.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: &used)
        let span = layout.boundingRect(forGlyphRange: NSIntersectionRange(glyphs, used), in: container)
        let origin = textContainerOrigin
        let rect = NSRect(x: span.minX + origin.x, y: line.minY + origin.y, width: span.width, height: line.height - paragraphGap(in: line, glyphs: glyphs))
        let baseline = layout.location(forGlyphAt: glyphs.location).y
        return LineBox(rect: rect, baseline: baseline)
    }

    /// Paragraph spacing is folded into the last line fragment's height; strip it so boxes hug the line.
    private func paragraphGap(in line: NSRect, glyphs: NSRange) -> CGFloat {
        guard let layout = layoutManager,
              let style = textStorage?.attribute(.paragraphStyle, at: layout.characterIndexForGlyph(at: glyphs.location),
                                                 effectiveRange: nil) as? NSParagraphStyle else { return 0 }
        return line.height - style.maximumLineHeight > 0.5 ? style.paragraphSpacing : 0
    }
}

extension NotesTextView: @MainActor NSLayoutManagerDelegate {
    func layoutManager(
        _ layoutManager: NSLayoutManager, shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
        lineFragmentUsedRect: UnsafeMutablePointer<NSRect>, baselineOffset: UnsafeMutablePointer<CGFloat>,
        in textContainer: NSTextContainer, forGlyphRange glyphRange: NSRange
    ) -> Bool {
        let first = layoutManager.characterIndexForGlyph(at: glyphRange.location)
        guard let baseline = textStorage?.attribute(.penBaseline, at: first, effectiveRange: nil) as? CGFloat else { return false }
        baselineOffset.pointee = baseline
        return true
    }
}

private extension NSAttributedString.Key {
    /// Where `NotesTextView` puts the baseline of each line in the paragraph, in points below the line's top.
    static let penBaseline = NSAttributedString.Key("aberrant.notes.penBaseline")
}

/// Keeps the overlay scroller when System Settings asks for legacy scrollers, which would narrow the text column.
private final class OverlayScrollView: NSScrollView {
    override var scrollerStyle: NSScroller.Style {
        didSet { if scrollerStyle != .overlay { scrollerStyle = .overlay } }
    }
}
