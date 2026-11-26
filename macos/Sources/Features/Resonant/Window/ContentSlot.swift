import AppKit
import ResonantCore

/// Shows a non-terminal tab's view in the area the terminal tree otherwise fills.
protocol ContentSlot {
    @MainActor func show(_ tab: TabID, in container: NSView)
    @MainActor func hide(_ tab: TabID)
}

/// Mounts the active content tab's view above the terminal view and makes it first responder.
/// It builds the view on every show and drops it on hide, so the view's supplier owns its lifetime.
/// Until documents land (P3-14), every content tab gets a placeholder.
@MainActor
final class EmptyContentSlot: ContentSlot {
    private let makeView: @MainActor (TabID) -> NSView
    private var mounted: (tab: TabID, view: NSView)?

    nonisolated init(makeView: @escaping @MainActor (TabID) -> NSView = { _ in ContentPlaceholderView() }) {
        self.makeView = makeView
    }

    func show(_ tab: TabID, in container: NSView) {
        if let mounted { hide(mounted.tab) }
        let view = makeView(tab)
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        container.addSubview(view, positioned: .above, relativeTo: nil)
        container.window?.makeFirstResponder(view)
        mounted = (tab, view)
    }

    func hide(_ tab: TabID) {
        guard let mounted, mounted.tab == tab else { return }
        if let window = mounted.view.window, let responder = window.firstResponder as? NSView,
           responder.isDescendant(of: mounted.view) {
            window.makeFirstResponder(nil)
        }
        mounted.view.removeFromSuperview()
        self.mounted = nil
    }
}

/// Stands in for a file, diff or pull request view. It takes focus so menu actions reach the
/// responder chain the way they will from a real document view.
final class ContentPlaceholderView: NSView {
    static let identifier = NSUserInterfaceItemIdentifier("resonant.content-placeholder")

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = Self.identifier
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier(Self.identifier.rawValue)
        setAccessibilityLabel("Content placeholder")

        let label = NSTextField(labelWithString: "Nothing to show here yet")
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }
}
