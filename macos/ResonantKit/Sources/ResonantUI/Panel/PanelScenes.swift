import ResonantCore
import SwiftUI

extension GalleryScene {
    static let panelContainerScenes: [GalleryScene] = [
        GalleryScene("panel", size: CGSize(width: 1672, height: 948)) { _ in
            PanelGallery()
        },
        GalleryScene("panel-mock", size: CGSize(width: 320, height: 900)) { _ in
            PanelMock(upper: .pullRequests, split: 450.0 / 893)
        },
        GalleryScene("panel-mock-changes", size: CGSize(width: 320, height: 900)) { _ in
            PanelMock(upper: .changes, split: 490.0 / 893)
        },
    ]
}

/// The mocks' right panel with the area contents left out: sfJc7 selects PRs over a 450 pt upper area, U4qcW Changes over 490 pt.
private struct PanelMock: View {
    let upper: UpperMode
    let split: Double

    var body: some View {
        RightPanelView(
            state: PanelState(isOpen: true, upper: upper, lower: .todos, split: split, width: 320),
            onSplitChange: { _ in },
            onCollapseChange: { _, _ in },
            upper: { _ in
                AreaModeBar<UpperMode>(
                    options: [(.files, "Files", nil), (.changes, "Changes", "6"), (.pullRequests, "PRs", "2")],
                    selection: upper
                )
                .panelHeaderRow()
            },
            lower: { _ in
                AreaModeBar<LowerMode>(options: [(.todos, "Todos", "3 / 6"), (.notes, "Notes", nil)], selection: .todos)
                    .panelHeaderRow()
            }
        )
    }
}

private struct PanelGallery: View {
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        HStack(spacing: 12) {
            sample("PRs and Todos", upper: .pullRequests, lower: .todos)
            sample("Files and Notes", upper: .files, lower: .notes)
            sample("Lower collapsed", upper: .pullRequests, lower: .todos, collapsed: [.lower])
            sample("Upper collapsed", upper: .files, lower: .todos, collapsed: [.upper])
            sample("35% upper", upper: .changes, lower: .notes, split: 0.35)
        }
        .padding(12)
        .background(chrome.raised.swiftUIColor)
    }

    /// The mocks' split: a 490 pt upper area over a 900 pt panel with a 7 pt divider.
    private static let mockSplit = 490.0 / 893

    private func sample(
        _ label: String, upper: UpperMode, lower: LowerMode, split: Double = mockSplit, collapsed: Set<PanelArea> = []
    ) -> some View {
        PanelGallerySample(label: label, state: PanelState(
            isOpen: true, upper: upper, lower: lower, collapsed: collapsed, split: split, width: 320
        ))
    }
}

private struct PanelGallerySample: View {
    let label: String
    @State var state: PanelState
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .frame(height: 16)
                .font(.caption.weight(.semibold))
                .foregroundStyle(chrome.foreground.swiftUIColor)
            RightPanelView(
                state: state,
                onSplitChange: { state.split = $0 },
                onCollapseChange: setCollapsed,
                upper: { collapsed in
                    VStack(alignment: .leading, spacing: 0) {
                        AreaModeBar(options: [(.files, "Files", nil), (.changes, "Changes", "6"),
                                               (.pullRequests, "PRs", "2")], selection: state.upper)
                            .panelHeaderRow()
                        PanelLoader(isCollapsed: collapsed) {
                            rows(["Package.swift", "Sources/Panel.swift", "Tests/PanelTests.swift"])
                        }
                    }
                },
                lower: { collapsed in
                    VStack(alignment: .leading, spacing: 0) {
                        AreaModeBar(options: [(.todos, "Todos", "3 / 6"), (.notes, "Notes", nil)], selection: state.lower)
                            .panelHeaderRow()
                        PanelLoader(isCollapsed: collapsed) {
                            rows(["Review layout", "Verify both themes", "Check keyboard resizing"])
                        }
                    }
                }
            )
            .frame(height: 900)
        }
    }

    private func setCollapsed(_ area: PanelArea, _ collapsed: Bool) {
        if collapsed { state.collapsed.insert(area) } else { state.collapsed.remove(area) }
    }

    private func rows(_ labels: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(labels, id: \.self) { Text($0) }
        }
        .font(.callout)
        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}
