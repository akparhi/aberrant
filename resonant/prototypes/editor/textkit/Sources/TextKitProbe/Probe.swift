import AppKit
import ProbeSupport

@main struct TextKitProbe {
    @MainActor static func main() {
        Probe("TextKit 2") { text, url, palette, notes, plain in
            let scroll = NSScrollView()
            scroll.hasVerticalScroller = true
            scroll.hasHorizontalScroller = !notes
            let view = CodeView(usingTextLayoutManager: true)
            view.palette = palette
            view.numberLines = !notes
            view.textContainerInset = NSSize(width: notes ? 8 : 52, height: 8)
            view.isRichText = false
            view.allowsUndo = true
            view.usesFindBar = true
            view.isAutomaticQuoteSubstitutionEnabled = false
            view.isAutomaticDashSubstitutionEnabled = false
            view.isAutomaticTextCompletionEnabled = false
            view.isAutomaticSpellingCorrectionEnabled = false
            view.isContinuousSpellCheckingEnabled = false
            view.isAutomaticLinkDetectionEnabled = false
            view.drawsBackground = false
            scroll.backgroundColor = palette.background
            view.insertionPointColor = palette.text
            view.selectedTextAttributes = [.backgroundColor: palette.selection]
            view.font = palette.font
            view.textColor = palette.text
            view.string = text
            view.isVerticallyResizable = true
            view.isHorizontallyResizable = !notes
            view.autoresizingMask = .width
            view.textContainer?.widthTracksTextView = notes
            if !notes {
                view.textContainer?.containerSize = NSSize(width: 100_000, height: CGFloat.greatestFiniteMagnitude)
            }
            scroll.documentView = view
            let controller = NSViewController()
            controller.view = scroll
            view.syntax = plain ? nil : try Syntax(url: url)
            view.refreshSyntax()
            return Editor(controller: controller, input: view, text: { view.string }, select: view.setSelectedRange,
                          find: view.performTextFinderAction, status: {
                guard view.textLayoutManager != nil else { return "TextKit1 fallback" }
                return view.syntax.map { "TextKit2:\($0.captureCount)" } ?? "TextKit2:plain"
            })
        }.run()
    }
}

final class CodeView: NSTextView {
    var palette = SyntaxTheme()
    var numberLines = true
    var syntax: Syntax?
    private var highlightWork: DispatchWorkItem?

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
        highlightWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refreshSyntax() }
        highlightWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(80), execute: work)
    }

    func refreshSyntax() {
        guard let syntax, let textStorage else { return }
        syntax.apply(to: textStorage, palette: palette)
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        needsDisplay = true
    }

    override func draw(_ rect: NSRect) {
        defer { super.draw(rect) }
        palette.background.setFill()
        rect.fill()
        guard let manager = textLayoutManager,
              let viewport = manager.textViewportLayoutController.viewportRange else { return }
        let origin = textContainerOrigin
        let source = string as NSString
        let caret = selectedRange().location
        let currentLine = caret <= source.length ? source.lineRange(for: NSRange(location: caret, length: 0)).location : -1
        var firstVisibleLine: Int?
        manager.enumerateTextLayoutFragments(from: viewport.location, options: [.ensuresExtraLineFragment]) { fragment in
            let location = fragment.rangeInElement.location
            let offset = manager.offset(from: manager.documentRange.location, to: location)
            let frame = fragment.layoutFragmentFrame.offsetBy(dx: origin.x, dy: origin.y)
            if frame.minY > rect.maxY { return false }
            if offset == currentLine {
                palette.currentLine.setFill()
                rect.intersection(NSRect(x: rect.minX, y: frame.minY, width: rect.width, height: frame.height)).fill()
            }
            if numberLines {
                let number: Int = firstVisibleLine ?? (source.substring(to: offset).utf16.filter { $0 == 10 }.count + 1)
                firstVisibleLine = number + 1
                (String(number) as NSString).draw(at: NSPoint(x: visibleRect.minX + 8, y: frame.minY),
                    withAttributes: [.font: palette.font, .foregroundColor: palette.gutter])
            }
            return true
        }
    }
}
