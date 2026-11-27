import Foundation
import AberrantCore
import Testing

extension Methods {
    @Suite("Methods.Notes")
    struct Notes {
        private static let projectA = ProjectID(rawValue: "a")
        private static let projectB = ProjectID(rawValue: "b")
        private static let tabA = TabID(rawValue: UUID())
        private static let tabB = TabID(rawValue: UUID())

        private struct Fixture {
            let notes = FakeNotesService()
            let router: ControlRouter

            init() {
                let handlers = NotesMethods.handlers(notes: notes) { tab in
                    tab == Notes.tabA ? Notes.projectA : tab == Notes.tabB ? Notes.projectB : nil
                }
                let authorizer = Authorizer { token in
                    switch token {
                    case "a": .init(scope: .tab(Notes.tabA), isActive: { true })
                    case "b": .init(scope: .tab(Notes.tabB), isActive: { true })
                    default: nil
                    }
                }
                router = ControlRouter(authorizer: authorizer, registry: .init(handlers: handlers))
            }

            func connect(_ token: String) async -> ControlRouter.Connection {
                let connection = router.makeConnection()
                _ = await connection.route(.init(id: .integer(0), method: "hello", params: .object([
                    "protocol": .integer(1), "client": .string("tests"), "token": .string(token),
                ])))
                return connection
            }
        }

        private static func call(
            _ connection: ControlRouter.Connection, _ method: ControlMethod, _ params: JSONRPC.Value?,
            key: String? = nil, retry: Bool = false
        ) async -> JSONRPC.Response.Outcome {
            let op = key.map { OperationKey(client: "tests", key: $0, retry: retry) }
            return await connection.route(.init(id: .integer(1), method: method.rawValue, params: params, op: op)).outcome
        }

        private static func content(_ outcome: JSONRPC.Response.Outcome) -> String? {
            guard case .result(.object(let fields)) = outcome, case .string(let text) = fields["content"] else { return nil }
            return text
        }

        private static func revision(_ outcome: JSONRPC.Response.Outcome) -> String? {
            guard case .result(.object(let fields)) = outcome, case .string(let text) = fields["revision"] else { return nil }
            return text
        }

        @Test func replayedAppendKeyAppendsOnce() async throws {
            let fixture = Fixture()
            let connection = await fixture.connect("a")
            let text = JSONRPC.Value.object(["text": .string("idea")])
            let first = await Self.call(connection, .notesAppend, text, key: "k1")
            let replay = await Self.call(await fixture.connect("a"), .notesAppend, text, key: "k1", retry: true)
            #expect(replay == first)
            #expect(await fixture.notes.read(projectID: Self.projectA).content == "idea")
        }

        @Test func distinctKeysWithEqualTextAppendTwice() async throws {
            let fixture = Fixture()
            let connection = await fixture.connect("a")
            let text = JSONRPC.Value.object(["text": .string("idea")])
            _ = await Self.call(connection, .notesAppend, text, key: "k1")
            _ = await Self.call(connection, .notesAppend, text, key: "k2")
            #expect(await fixture.notes.read(projectID: Self.projectA).content == "idea\nidea")
        }

        @Test func tokenSelectsTheProject() async throws {
            let fixture = Fixture()
            _ = await Self.call(await fixture.connect("a"), .notesAppend, .object(["text": .string("for a")]), key: "k1")
            let read = await Self.call(await fixture.connect("b"), .notesRead, nil)
            #expect(Self.content(read) == "")
            let readA = await Self.call(await fixture.connect("a"), .notesRead, nil)
            #expect(Self.content(readA) == "for a")
        }

        @Test func staleUpdateConflictsAndCurrentUpdateReplaces() async throws {
            let fixture = Fixture()
            let connection = await fixture.connect("a")
            let base = Self.revision(await Self.call(connection, .notesRead, nil))
            let update = { (content: String, revision: String?, key: String) in
                await Self.call(connection, .notesUpdate, .object([
                    "content": .string(content), "base_revision": .string(revision ?? ""),
                ]), key: key)
            }
            #expect(Self.content(await update("new", base, "u1")) == "new")
            #expect(await update("again", base, "u2") == .error(.init(code: .conflict)))
            #expect(await fixture.notes.read(projectID: Self.projectA).content == "new")
        }

        @Test func invalidParamsAreRefused() async throws {
            let connection = await Fixture().connect("a")
            let bad = await Self.call(connection, .notesAppend, .object(["text": .string("x"), "extra": .null]), key: "k")
            #expect(bad == .error(.init(code: .invalidParams)))
        }
    }
}
