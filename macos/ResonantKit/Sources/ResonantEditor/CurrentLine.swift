import AppKit

enum CurrentLine {
    static func draw(in dirtyRect: NSRect, fragment: NSRect, color: NSColor) {
        color.setFill()
        dirtyRect.intersection(NSRect(x: dirtyRect.minX, y: fragment.minY,
                                      width: dirtyRect.width, height: fragment.height)).fill()
    }
}
