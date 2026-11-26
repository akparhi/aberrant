import AppKit

struct EditorGutter {
    static let width: CGFloat = 56
    private var lineStarts = [0]
    var lineCount: Int { lineStarts.count }

    mutating func update(_ text: String) {
        let source = text as NSString
        lineStarts = [0]
        var offset = 0
        while offset < source.length {
            var end = offset
            var contentsEnd = offset
            source.getLineStart(nil, end: &end, contentsEnd: &contentsEnd,
                                for: NSRange(location: offset, length: 0))
            if contentsEnd < end { lineStarts.append(end) }
            offset = end
        }
    }

    func line(containing offset: Int) -> Int {
        var low = 0
        var high = lineStarts.count
        while low < high {
            let mid = (low + high) / 2
            if lineStarts[mid] <= offset { low = mid + 1 } else { high = mid }
        }
        return low
    }

    func draw(_ line: Int, trailing: CGFloat, row: NSRect, font: NSFont, color: NSColor) {
        let label = String(line) as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let size = label.size(withAttributes: attributes)
        label.draw(at: NSPoint(x: trailing - size.width, y: row.minY + (row.height - size.height) / 2),
                   withAttributes: attributes)
    }
}
