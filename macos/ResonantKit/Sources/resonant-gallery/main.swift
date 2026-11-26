import Foundation
import ResonantUI

@MainActor
private func run(_ arguments: [String]) throws -> Int32 {
    let registry = GalleryRegistry.standard
    if arguments == ["--list"] {
        print(registry.names.joined(separator: "\n"))
        return 0
    }
    guard (1...2).contains(arguments.count), let name = arguments.first, let scene = registry[name] else {
        FileHandle.standardError.write(Data("Usage: resonant-gallery <scene> [output-directory] | --list\n".utf8))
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
    FileHandle.standardError.write(Data("resonant-gallery: \(error.localizedDescription)\n".utf8))
    exit(1)
}
