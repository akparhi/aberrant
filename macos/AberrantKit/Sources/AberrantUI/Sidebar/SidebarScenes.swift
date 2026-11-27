import AppKit
import AberrantCore
import SwiftUI

extension GalleryScene {
    /// Columns match the mock: z7betm's sidebar, meBzJ's rows with PR chips, then the empty state.
    static let sidebarScenes: [GalleryScene] = [
        GalleryScene("sidebar", size: CGSize(width: 800, height: 340)) { _ in
            SidebarGallery()
        }
    ]
}

/// The five projects the mocks show, with their tile colours and favicons.
enum SidebarFixtures {
    static let projects = [
        project("context-engineering", in: "Projects/Home", hex: "#C08AE0"),
        project("athena-web", in: "Projects", hex: "#C08AE0"),
        project("workspace", in: "Projects/Alaan", hex: "#C08AE0"),
        project("live-trade", in: "Projects", hex: "#A8C266"),
        project("Samsung", in: "Projects", hex: "#5B7FC9"),
    ]

    static func details(pullRequests: [[PullRequest]] = []) -> [ProjectID: ProjectRowView.Details] {
        func requests(_ row: Int) -> [PullRequest] { row < pullRequests.count ? pullRequests[row] : [] }
        let rows: [ProjectRowView.Details] = [
            .init(tabCount: 3, status: .working, pullRequests: requests(0)),
            .init(tabCount: 2, status: .needsInput, icon: favicon(), pullRequests: requests(1)),
            .init(tabCount: 1, icon: favicon(badge: true), pullRequests: requests(2)),
            .init(tabCount: 2, status: .working),
            .init(tabCount: 1),
        ]
        return Dictionary(uniqueKeysWithValues: zip(projects.map(\.id), rows))
    }

    private static func project(_ name: String, in folder: String, hex: String) -> Project {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return Project(id: ProjectID(rawValue: name.lowercased()), name: name,
                       cwd: home.appending(path: "\(folder)/\(name)", directoryHint: .isDirectory), color: .hex(hex))
    }

    /// Stand-in for the mock's favicons: an indigo gradient with a white chevron, plus red squares on one.
    private static func favicon(badge: Bool = false) -> Image {
        let image = NSImage(size: CGSize(width: 32, height: 32), flipped: true) { bounds in
            NSGradient(starting: NSColor(srgbRed: 0x49 / 255, green: 0x39 / 255, blue: 0x84 / 255, alpha: 1),
                       ending: NSColor(srgbRed: 0x0B / 255, green: 0x10 / 255, blue: 0x3A / 255, alpha: 1))?
                .draw(in: bounds, angle: 90)
            let chevron = NSBezierPath()
            chevron.move(to: CGPoint(x: 10, y: 23))
            chevron.line(to: CGPoint(x: 16, y: 9))
            chevron.line(to: CGPoint(x: 22, y: 23))
            chevron.lineWidth = 3
            NSColor.white.setStroke()
            chevron.stroke()
            if badge {
                NSColor(srgbRed: 1, green: 0x4D / 255, blue: 0x4F / 255, alpha: 1).setFill()
                for origin in [CGPoint(x: 21, y: 4), CGPoint(x: 25, y: 4), CGPoint(x: 21, y: 8), CGPoint(x: 25, y: 8)] {
                    NSRect(origin: origin, size: CGSize(width: 3, height: 3)).fill()
                }
            }
            return true
        }
        return Image(nsImage: image)
    }
}

private struct SidebarGallery: View {
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        let projects = SidebarFixtures.projects
        let withPullRequests = SidebarFixtures.details(pullRequests: [
            [PullRequestFixtures.large.pullRequest], [PullRequestFixtures.draft.pullRequest],
            [PullRequestFixtures.merged.pullRequest],
        ])
        HStack(alignment: .top, spacing: 10) {
            column(SidebarView(projects: projects, selectedProject: projects.first?.id,
                               details: SidebarFixtures.details(), onSelect: { _ in }, onAddProject: {}))
            column(SidebarView(projects: projects, selectedProject: projects.first?.id,
                               details: withPullRequests, onSelect: { _ in }, onAddProject: {}))
            column(SidebarView(projects: [], selectedProject: nil, onSelect: { _ in }, onAddProject: {}))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(chrome.background.swiftUIColor)
    }

    /// The mock's sidebar starts under a 38 pt titlebar, which the workspace root draws.
    private func column(_ sidebar: SidebarView) -> some View {
        sidebar
            .padding(.top, 38)
            .frame(width: SidebarView.width, alignment: .leading)
            .background(chrome.surface.swiftUIColor)
    }
}
