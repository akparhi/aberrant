import AppKit
import ResonantCore
import ResonantUI
import SwiftUI

/// Opens resonant's command palette over the whole workspace window, so it exists in every tab kind, in place
/// of upstream's palette, which lives inside `TerminalView` (D21). It hosts `ResonantPaletteView` rather than
/// upstream's `CommandPaletteView`, whose look is not the mock's. Attach the window once the controller has it.
@MainActor
final class ResonantPaletteHost: CommandPalette {
    private static let topInset: CGFloat = 64

    weak var window: NSWindow?
    private let config: () -> ResonantConfig
    private let chrome: () -> ChromeTheme
    private let perform: (ResonantCommand) -> Void
    private var open: (overlay: NSView, returnFocusTo: NSResponder?)?

    var isOpen: Bool { open != nil }

    init(
        config: @escaping () -> ResonantConfig,
        chrome: @escaping () -> ChromeTheme,
        perform: @escaping (ResonantCommand) -> Void
    ) {
        self.config = config
        self.chrome = chrome
        self.perform = perform
    }

    /// Never calls `stock`: upstream's palette lists no resonant commands and is absent outside a terminal tab.
    func toggle(stock: () -> Void) {
        if isOpen { close() } else { show() }
    }

    private func show() {
        guard let window, let root = window.contentView, let frame = root.superview else { return }
        let overlay = NSHostingView(rootView: overlayView())
        overlay.frame = root.frame
        overlay.autoresizingMask = [.width, .height]
        open = (overlay, window.firstResponder)
        // A sibling above the content view: an NSHostingView content view draws over subviews added to it.
        frame.addSubview(overlay, positioned: .above, relativeTo: root)
        // The view's focus request in onAppear runs before SwiftUI creates the field's AppKit view, so it is lost.
        overlay.layoutSubtreeIfNeeded()
        window.makeFirstResponder(Self.searchField(in: overlay) ?? overlay)
    }

    private static func searchField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap(searchField(in:)).first
    }

    private func close() {
        guard let (overlay, previous) = open else { return }
        open = nil
        overlay.removeFromSuperview()
        if let window, let view = previous as? NSView, view.window === window {
            window.makeFirstResponder(view)
        }
    }

    private func run(_ command: ResonantCommand) {
        close()
        // The palette's own toggle would reopen it straight after closing.
        if command != .commandPalette { perform(command) }
    }

    private func overlayView() -> some View {
        ZStack(alignment: .top) {
            Color.clear
                .contentShape(.rect)
                .onTapGesture { [weak self] in self?.close() }
            ResonantPaletteView(config: config()) { [weak self] in self?.run($0) }
                .padding(.top, Self.topInset)
        }
        .onExitCommand { [weak self] in self?.close() }
        .environment(\.chromeTheme, chrome())
    }
}
