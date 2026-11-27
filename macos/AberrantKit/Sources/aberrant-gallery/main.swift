import AppKit
import Foundation
import AberrantUI

private func hasVisiblePixels(_ png: Data) -> Bool {
    guard let image = NSBitmapImageRep(data: png)?.cgImage else { return false }
    let width = image.width
    let height = image.height
    let bytesPerPixel = 4
    let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
    guard let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo
    ), let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return false }
    context.setBlendMode(.copy)
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    for row in 0..<height {
        let rowOffset = row * context.bytesPerRow
        for column in 0..<width where pixels[rowOffset + column * bytesPerPixel + 3] != 0 {
            return true
        }
    }
    return false
}

@MainActor
private func checkAll(_ registry: GalleryRegistry) -> Int32 {
    var status: Int32 = 0
    for scene in registry.names.compactMap({ registry[$0] }) {
        for theme in GalleryTheme.allCases {
            let label = "\(scene.name) (\(theme.rawValue))"
            let failure: String
            do {
                if hasVisiblePixels(try GalleryRenderer.png(for: scene, theme: theme)) {
                    print("Rendered \(label)")
                    continue
                }
                failure = "rendered no visible pixels"
            } catch {
                failure = error.localizedDescription
            }
            FileHandle.standardError.write(Data("aberrant-gallery: \(label): \(failure)\n".utf8))
            status = 1
        }
    }
    return status
}

/// `--dump-layout <scene> <theme> <width> <height> <scale> <output.png>` writes the PNG and prints the layout JSON.
@MainActor
private func dumpLayout(_ arguments: [String], registry: GalleryRegistry) throws -> Int32 {
    guard arguments.count == 6, let scene = registry[arguments[0]], let theme = GalleryTheme(rawValue: arguments[1]),
          let width = Double(arguments[2]), let height = Double(arguments[3]), let scale = Double(arguments[4]) else {
        FileHandle.standardError.write(Data(
            "Usage: aberrant-gallery --dump-layout <scene> <theme> <width> <height> <scale> <output.png>\n".utf8))
        return 2
    }
    let (png, layout) = try GalleryLayoutDump.render(scene, theme: theme, size: CGSize(width: width, height: height),
                                                    scale: scale)
    try png.write(to: URL(fileURLWithPath: arguments[5]), options: .atomic)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    FileHandle.standardOutput.write(try encoder.encode(layout))
    return 0
}

@MainActor
private func run(_ arguments: [String]) throws -> Int32 {
    let registry = GalleryRegistry.standard
    if arguments == ["--list"] {
        print(registry.names.joined(separator: "\n"))
        return 0
    }
    if arguments == ["--check-all"] {
        return checkAll(registry)
    }
    if arguments.first == "--dump-layout" {
        return try dumpLayout(Array(arguments.dropFirst()), registry: registry)
    }
    guard (1...2).contains(arguments.count), let name = arguments.first, let scene = registry[name] else {
        FileHandle.standardError.write(Data("Usage: aberrant-gallery <scene> [output-directory] | --list | --check-all | --dump-layout ...\n".utf8))
        return 2
    }
    let directory = URL(fileURLWithPath: arguments.dropFirst().first ?? ".", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    for theme in GalleryTheme.allCases {
        let output = directory.appendingPathComponent("\(name)-\(theme.rawValue).png")
        try GalleryRenderer.png(for: scene, theme: theme).write(to: output, options: .atomic)
        print(output.path)
    }
    return 0
}

do {
    exit(try run(Array(CommandLine.arguments.dropFirst())))
} catch {
    FileHandle.standardError.write(Data("aberrant-gallery: \(error.localizedDescription)\n".utf8))
    exit(1)
}
