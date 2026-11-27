import AberrantCore
@testable import AberrantUI
import SwiftUI
import Testing

/// design-decisions.md "Panel header is identical in every mode": switching modes moves nothing in the header row.
@MainActor
struct PanelHeaderTests {
    private static let size = CGSize(width: 320, height: 900)
    private static let split = 490.0 / 893
    private static let headerHeight = 38.0
    private static let lowerHeaderTop = 490.0 + 7

    @Test func upperHeaderIsIdenticalInFilesChangesAndPullRequests() throws {
        let headers = try [UpperMode.files, .changes, .pullRequests].map { mode in
            header(of: try render(upper: mode, lower: .todos), from: 0)
        }
        #expect(headers[0].contains { $0.label == "Collapse upper panel" })
        #expect(headers[0].count >= 4)
        #expect(headers[1] == headers[0])
        #expect(headers[2] == headers[0])
    }

    @Test func lowerHeaderIsIdenticalInTodosAndNotes() throws {
        let todos = header(of: try render(upper: .files, lower: .todos), from: Self.lowerHeaderTop)
        let notes = header(of: try render(upper: .files, lower: .notes), from: Self.lowerHeaderTop)
        #expect(todos.contains { $0.label == "Collapse lower panel" })
        #expect(notes == todos)
    }

    @Test func filesFilterSitsUnderTheHeaderAcrossTheMockWidth() throws {
        let elements = try render(upper: .files, lower: .todos)
        let field = try #require(elements.first { $0.role == "AXTextField" })
        let collapseAll = try #require(elements.first { $0.label == "Collapse all folders" })
        #expect(field.y >= Self.headerHeight && field.y + field.height <= Self.headerHeight + 32)
        #expect(field.x >= 12 && collapseAll.x + collapseAll.width == 320 - 12)
        #expect(header(of: elements, from: 0).allSatisfy { $0.role != "AXTextField" })
    }

    @Test func threeSegmentsTakeTheMockWidths() throws {
        let segments = try render(upper: .pullRequests, lower: .todos)
            .filter { $0.role == "AXButton" && $0.y < Self.headerHeight && $0.label != "Collapse upper panel" }
        #expect(segments.count == 3)
        #expect(abs(segments.reduce(0) { $0 + $1.width } + 2 * 2 - 262) < 0.5)
        #expect(segments[1].width > segments[0].width && segments[1].width > segments[2].width)
    }

    private struct Frame: Equatable {
        let role: String
        let label: String?
        let x, y, width, height: Double
    }

    private func header(of elements: [GalleryLayoutElement], from top: Double) -> [Frame] {
        elements
            .filter { $0.y >= top && $0.y + $0.height <= top + Self.headerHeight }
            .map { Frame(role: $0.role, label: $0.label, x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
    }

    private func render(upper: UpperMode, lower: LowerMode) throws -> [GalleryLayoutElement] {
        let scene = GalleryScene("panel-header-probe", size: Self.size) { _ in
            Self.panel(upper: upper, lower: lower)
        }
        return try GalleryLayoutDump.render(scene, theme: .oldestHouse).layout.elements
    }

    /// Lays each mode out the way the app composes it: Files hands its controls to `FileTreeView`, every other mode
    /// puts them in `panelHeaderRow()` above its content.
    private static func panel(upper: UpperMode, lower: LowerMode) -> some View {
        let rows = ["design", "macos", "README.md"].map {
            FileTreeView.Entry(path: RepoPath(rawValue: $0), name: $0, kind: $0.contains(".") ? .file : .directory)
        }
        let source = FileTreeView.Source(children: { _ in rows }, search: { _ in [] })
        let upperBar = AreaModeBar<UpperMode>(
            options: [(.files, "Files", nil), (.changes, "Changes", "6"), (.pullRequests, "PRs", "2")],
            selection: upper, onSelect: { _ in }
        )
        let lowerBar = AreaModeBar<LowerMode>(
            options: [(.todos, "Todos", "3 / 6"), (.notes, "Notes", nil)], selection: lower, onSelect: { _ in }
        )
        return RightPanelView(
            state: PanelState(isOpen: true, upper: upper, lower: lower, split: split, width: size.width),
            onSplitChange: { _ in },
            onCollapseChange: { _, _ in },
            upper: { _ in
                if upper == .files {
                    FileTreeView(source: source, modeControls: AnyView(upperBar), initial: .init(rows: rows)) { _, _ in }
                } else {
                    VStack(spacing: 0) {
                        upperBar.panelHeaderRow()
                        Text(upper == .changes ? "Unstaged" : "No pull requests").frame(maxHeight: .infinity)
                    }
                }
            },
            lower: { _ in
                VStack(spacing: 0) {
                    lowerBar.panelHeaderRow()
                    Text(lower == .todos ? "No todos" : "No notes").frame(maxHeight: .infinity)
                }
            }
        )
    }
}
