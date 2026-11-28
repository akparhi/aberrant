import AppKit
@testable import AberrantUI
import Testing

@MainActor
struct PastedImageTests {
    private let pasteboard = NSPasteboard(name: .init("aberrant.test.paste.\(UUID().uuidString)"))
    private let directory = FileManager.default.temporaryDirectory
        .appending(path: "aberrant-paste-test-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func image(width: Int, height: Int) -> NSImage {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        let image = NSImage(size: NSSize(width: width, height: height))
        image.addRepresentation(rep)
        return image
    }

    private func cleanUp() {
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: directory)
    }

    @Test func imageOnlyClipboardSavesAPNGOfTheSameSize() throws {
        defer { cleanUp() }
        pasteboard.clearContents()
        pasteboard.writeObjects([image(width: 37, height: 21)])

        let file = try #require(PastedImage.save(from: pasteboard, in: directory))

        #expect(file.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL)
        #expect(file.pathExtension == "png")
        let saved = try #require(NSBitmapImageRep(data: Data(contentsOf: file)))
        #expect(saved.pixelsWide == 37 && saved.pixelsHigh == 21)
    }

    @Test func textOnTheClipboardIsLeftToPasteAsText() {
        defer { cleanUp() }
        pasteboard.clearContents()
        pasteboard.writeObjects([image(width: 4, height: 4), "hello" as NSString])

        #expect(PastedImage.save(from: pasteboard, in: directory) == nil)
        #expect(pasteboard.string(forType: .string) == "hello")
    }

    @Test func copiedFileIsLeftToPasteAsItsPath() throws {
        defer { cleanUp() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let png = directory.appending(path: "copied.png")
        try Data(NSBitmapImageRep(data: image(width: 4, height: 4).tiffRepresentation!)!
            .representation(using: .png, properties: [:])!).write(to: png)
        pasteboard.clearContents()
        pasteboard.writeObjects([png as NSURL])

        #expect(PastedImage.save(from: pasteboard, in: directory) == nil)
    }

    @Test func savingRemovesPastesOlderThanADayAndKeepsNewerOnes() throws {
        defer { cleanUp() }
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let now = Date()
        let old = directory.appending(path: "aberrant-paste-old.png")
        let recent = directory.appending(path: "aberrant-paste-recent.png")
        for file in [old, recent] { try Data([0]).write(to: file) }
        try files.setAttributes([.modificationDate: now.addingTimeInterval(-25 * 60 * 60)], ofItemAtPath: old.path)
        try files.setAttributes([.modificationDate: now.addingTimeInterval(-60 * 60)], ofItemAtPath: recent.path)
        pasteboard.clearContents()
        pasteboard.writeObjects([image(width: 2, height: 2)])

        _ = try #require(PastedImage.save(from: pasteboard, in: directory, now: now))

        #expect(!files.fileExists(atPath: old.path))
        #expect(files.fileExists(atPath: recent.path))
    }
}
