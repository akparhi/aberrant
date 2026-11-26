import ResonantCore
import SwiftUI

public enum GalleryTheme: String, CaseIterable, Sendable {
    case oldestHouse = "oldest-house"
    case noctis

    public var name: String {
        switch self {
        case .oldestHouse: "Oldest House"
        case .noctis: "Noctis"
        }
    }

    public var chrome: ChromeTheme {
        switch self {
        case .oldestHouse: .oldestHouse
        case .noctis: .noctis
        }
    }

    public var terminal: TerminalPalette {
        switch self {
        case .oldestHouse: .oldestHouse
        case .noctis: .noctis
        }
    }

    public var syntax: SyntaxTheme {
        SyntaxTheme(background: terminal.background, foreground: terminal.foreground, colors: [
            .keyword: chrome.accent,
            .string: chrome.success,
            .comment: chrome.mutedForeground,
        ])
    }
}

@MainActor
public struct GalleryScene {
    public let name: String
    let size: CGSize
    let view: (GalleryTheme) -> AnyView

    public init<Content: View>(
        _ name: String, size: CGSize, @ViewBuilder content: @escaping (GalleryTheme) -> Content
    ) {
        self.name = name
        self.size = size
        self.view = { AnyView(content($0)) }
    }
}

@MainActor
public struct GalleryRegistry {
    private let scenes: [String: GalleryScene]

    public init(scenes: [GalleryScene]) {
        self.scenes = Dictionary(uniqueKeysWithValues: scenes.map { ($0.name, $0) })
    }

    public var names: [String] { scenes.keys.sorted() }

    public subscript(_ name: String) -> GalleryScene? { scenes[name] }
}
