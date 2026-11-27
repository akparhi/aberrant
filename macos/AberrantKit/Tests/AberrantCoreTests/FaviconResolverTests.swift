import Foundation
import AberrantCore
import Testing

struct FaviconResolverTests {
    @Test func declaredIconWinsThenCandidatesFollowTheirOrder() throws {
        try withProject { root in
            let app = try installIcon("app/icon.svg", under: root)
            let publicIcon = try installIcon("public/favicon.svg", under: root)
            let conventional = try installIcon("favicon.svg", under: root)
            let declared = try installIcon("branding/custom mark.svg", under: root)

            #expect(FaviconResolver.resolve(projectRoot: root, declaredIconPath: "branding/custom mark.svg") ==
                    .file(declared))
            #expect(FaviconResolver.resolve(projectRoot: root, declaredIconPath: "missing.svg") == .file(conventional))
            try FileManager.default.removeItem(at: conventional)
            #expect(FaviconResolver.resolve(projectRoot: root) == .file(publicIcon))
            try FileManager.default.removeItem(at: publicIcon)
            #expect(FaviconResolver.resolve(projectRoot: root) == .file(app))
        }
    }

    @Test func traversalAndSymlinksCannotSelectAnIconOutsideTheProject() throws {
        try withProject { root in
            let sibling = root.deletingLastPathComponent().appendingPathComponent("project-sibling")
            let outside = try installIcon("secret.svg", under: sibling)
            _ = try installIcon("favicon.svg", under: sibling)
            let link = root.appendingPathComponent("favicon.svg")
            let fileManager = FileManager.default
            try fileManager.createSymbolicLink(at: link, withDestinationURL: outside)
            try fileManager.createSymbolicLink(
                at: root.appendingPathComponent("public"),
                withDestinationURL: outside.deletingLastPathComponent()
            )
            let safe = try installIcon("app/icon.svg", under: root)

            for path in ["../project-sibling/secret.svg", outside.path, "favicon.svg", "public/secret.svg"] {
                #expect(FaviconResolver.resolve(projectRoot: root, declaredIconPath: path) == .file(safe))
            }

            try fileManager.removeItem(at: link)
            try fileManager.removeItem(at: safe)
            let custom = try installIcon("custom.svg", under: root)
            try fileManager.createSymbolicLink(at: link, withDestinationURL: custom)
            #expect(FaviconResolver.resolve(projectRoot: root) == .file(custom))
            try fileManager.removeItem(at: custom)
            #expect(FaviconResolver.resolve(projectRoot: root) == .initialTile)
        }
    }

    @Test func missingIconsAndDirectoriesUseTheInitialTile() throws {
        try withProject { root in
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent("favicon.svg"), withIntermediateDirectories: false
            )
            #expect(FaviconResolver.resolve(projectRoot: root) == .initialTile)
        }
    }

    private func withProject(_ body: (URL) throws -> Void) throws {
        let fileManager = FileManager.default
        let sandbox = fileManager.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let root = sandbox.appendingPathComponent("project", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: sandbox) }
        try body(root)
    }

    private func installIcon(_ path: String, under root: URL) throws -> URL {
        let repositoryRoot = (0..<5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in
            url.deletingLastPathComponent()
        }
        let fixture = repositoryRoot.appendingPathComponent("aberrant/fixtures/favicons/mark.svg")
        let target = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: fixture, to: target)
        return target
    }
}
