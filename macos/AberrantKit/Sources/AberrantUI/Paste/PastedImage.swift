import AppKit

/// Turns an image-only clipboard into a PNG file whose path the terminal can paste,
/// the way agent CLIs such as Claude Code and Codex expect an image to arrive.
public enum PastedImage {
    public static let directory = FileManager.default.temporaryDirectory
        .appending(path: "aberrant-paste", directoryHint: .isDirectory)

    static let maxAge: TimeInterval = 24 * 60 * 60

    /// Saves the pasteboard's image as a PNG in `directory` and returns the file. Returns nil when the
    /// pasteboard carries text or a file, which paste as they are, or holds no readable image.
    /// Each save first deletes files in `directory` older than a day.
    public static func save(from pasteboard: NSPasteboard, in directory: URL = directory, now: Date = .now) -> URL? {
        guard pasteboard.availableType(from: [.string, .fileURL]) == nil,
              let image = NSImage(pasteboard: pasteboard),
              let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        else { return nil }

        let files = FileManager.default
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            removeStale(in: directory, now: now)
            let file = directory.appending(path: "aberrant-paste-\(UUID().uuidString).png")
            try png.write(to: file, options: [.atomic])
            return file
        } catch {
            return nil
        }
    }

    static func removeStale(in directory: URL, now: Date) {
        let files = FileManager.default
        let entries = (try? files.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey])) ?? []
        for entry in entries {
            guard let values = try? entry.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true,
                  let modified = values.contentModificationDate,
                  now.timeIntervalSince(modified) > maxAge else { continue }
            try? files.removeItem(at: entry)
        }
    }
}
