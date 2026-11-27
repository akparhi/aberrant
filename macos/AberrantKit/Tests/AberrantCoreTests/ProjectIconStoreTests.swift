import Foundation
import AberrantCore
import Testing

struct ProjectIconStoreTests {
    @Test func resolvesOncePerProjectUntilInvalidated() async throws {
        try await withProject { root in
            let icon = root.appendingPathComponent("favicon.svg")
            try Data("one".utf8).write(to: icon)
            let store = ProjectIconStore()
            let project = ProjectID(rawValue: UUID().uuidString)

            #expect(await store.icon(for: project, root: root) == .image(Data("one".utf8)))
            try Data("two".utf8).write(to: icon)
            #expect(await store.icon(for: project, root: root) == .image(Data("one".utf8)))
            await store.invalidate(project)
            #expect(await store.icon(for: project, root: root) == .image(Data("two".utf8)))
        }
    }

    @Test func iconLinkedFromIndexHtmlWinsOverTheConventionalFile() async throws {
        try await withProject { root in
            try Data("conventional".utf8).write(to: root.appendingPathComponent("favicon.ico"))
            try FileManager.default.createDirectory(at: root.appendingPathComponent("public/brand"),
                                                    withIntermediateDirectories: true)
            try Data("linked".utf8).write(to: root.appendingPathComponent("public/brand/mark.svg"))
            try Data(#"<link rel="icon" href="/brand/mark.svg?v=2">"#.utf8).write(to: root.appendingPathComponent("index.html"))
            let store = ProjectIconStore()
            #expect(await store.icon(for: ProjectID(rawValue: UUID().uuidString), root: root) == .image(Data("linked".utf8)))
        }
    }

    @Test func projectWithoutAnIconGetsTheTile() async throws {
        try await withProject { root in
            let store = ProjectIconStore()
            #expect(await store.icon(for: ProjectID(rawValue: UUID().uuidString), root: root) == .initialTile)
        }
    }

    @Test func overrideWinsAndOversizedFilesFallBackToTheTile() async throws {
        try await withProject { root in
            try Data("project".utf8).write(to: root.appendingPathComponent("favicon.svg"))
            let override = root.appendingPathComponent("mine.png")
            try Data("mine".utf8).write(to: override)
            let store = ProjectIconStore(byteLimit: 10)

            #expect(await store.icon(for: ProjectID(rawValue: UUID().uuidString), root: root, override: override)
                    == .image(Data("mine".utf8)))
            try FileManager.default.removeItem(at: root.appendingPathComponent("favicon.svg"))
            try Data(repeating: 1, count: 11).write(to: override)
            #expect(await store.icon(for: ProjectID(rawValue: UUID().uuidString), root: root, override: override) == .initialTile)
        }
    }

    @Test func totalStaysUnderTheCapByEvictingTheOldest() async throws {
        try await withProject { root in
            try Data(repeating: 7, count: 400).write(to: root.appendingPathComponent("favicon.png"))
            let store = ProjectIconStore(byteLimit: 1000)
            for _ in 0..<10 { _ = await store.icon(for: ProjectID(rawValue: UUID().uuidString), root: root) }
            #expect(await store.totalBytes <= 1000)
            #expect(await store.totalBytes > 0)
        }
    }

    private func withProject(_ body: (URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ProjectIconStoreTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(root)
    }
}
