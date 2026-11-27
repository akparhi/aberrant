import Foundation
import AberrantCore
import Testing

struct DocumentStoreTests {
    @Test func saveReturnsTheVersionOnDisk() async throws {
        try await withFile { url in
            let store: any DocumentService = DocumentStore()
            let original = try await store.load(url)
            let saved = try await store.save("edited", to: url, expectedVersion: original.version)
            #expect(saved.version != original.version)
            #expect(try String(contentsOf: url, encoding: .utf8) == "edited")
            #expect(try await store.load(url) == saved)
            #expect(try await store.save("edited", to: url, expectedVersion: saved.version) == saved)
        }
    }

    @Test func externalReplacementReloadsCleanBufferAndKeepsDirtyDraft() async throws {
        try await withFile { url in
            let store = DocumentStore()
            let original = try await store.load(url)
            var clean = DocumentStore.Buffer(original)
            var dirty = DocumentStore.Buffer(original)
            dirty.text = "my draft"

            try Data("agent edit".utf8).write(to: url, options: .atomic)
            let current = try await store.load(url)
            clean.receiveDiskChange(current)
            dirty.receiveDiskChange(current)

            #expect(clean.text == "agent edit")
            #expect(clean.base == current)
            #expect(!clean.isDirty)
            #expect(clean.conflict == nil)
            #expect(dirty.text == "my draft")
            #expect(dirty.base == original)
            #expect(dirty.isDirty)
            #expect(dirty.conflict == .modified(current))
        }
    }

    @Test func saveRejectsUnseenEditEvenWithUnchangedModificationTime() async throws {
        try await withFile { url in
            let store = DocumentStore()
            let files = FileManager.default
            let modified = Date(timeIntervalSinceReferenceDate: 123_456)
            try files.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
            let original = try await store.load(url)

            let external = Data("outside!".utf8)
            let handle = try FileHandle(forWritingTo: url)
            try handle.write(contentsOf: external)
            try handle.close()
            try files.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
            #expect(try files.attributesOfItem(atPath: url.path)[.modificationDate] as? Date == modified)
            let current = try await store.load(url)

            await #expect(throws: DocumentError.conflict(current: current)) {
                try await store.save("my draft", to: url, expectedVersion: original.version)
            }
            #expect(try Data(contentsOf: url) == external)
        }
    }

    @Test func saveDoesNotRecreateADeletedFile() async throws {
        try await withFile { url in
            let store = DocumentStore()
            let original = try await store.load(url)
            var buffer = DocumentStore.Buffer(original)
            buffer.text = "my draft"
            try FileManager.default.removeItem(at: url)

            await #expect(throws: DocumentError.notFound(url)) { try await store.load(url) }
            await #expect(throws: DocumentError.conflict(current: nil)) {
                try await store.save(buffer.text, to: url, expectedVersion: original.version)
            }
            buffer.receiveDiskChange(nil)
            #expect(buffer.conflict == .deleted)
            #expect(buffer.text == "my draft")
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    private func withFile(_ body: (URL) async throws -> Void) async throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: directory) }
        let url = directory.appendingPathComponent("document.txt")
        try Data("original".utf8).write(to: url)
        try await body(url)
    }
}
