import ResonantCore
import SwiftUI

extension GalleryScene {
    static let panelContainerScenes: [GalleryScene] = [
        GalleryScene("panel", size: CGSize(width: 1444, height: 450)) { _ in
            PanelGallery()
        },
    ]
}

private struct PanelGallery: View {
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        HStack(spacing: 12) {
            sample("35% upper", split: 0.35)
            sample("60% upper", split: 0.60)
            sample("75% upper", split: 0.75)
            sample("Upper collapsed", split: 0.60, collapsed: [.upper])
            sample("Lower collapsed", split: 0.60, collapsed: [.lower])
        }
        .padding(12)
        .background(chrome.raised.swiftUIColor)
    }

    private func sample(_ label: String, split: Double, collapsed: Set<PanelArea> = []) -> some View {
        PanelGallerySample(label: label, state: PanelState(isOpen: true, collapsed: collapsed, split: split, width: 274))
    }
}

private struct PanelGallerySample: View {
    let label: String
    @State var state: PanelState
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(chrome.foreground.swiftUIColor)
            RightPanelView(
                state: state,
                onSplitChange: { state.split = $0 },
                onCollapseChange: setCollapsed,
                upper: { collapsed in
                    VStack(alignment: .leading, spacing: 0) {
                        AreaModeBar(options: [(.files, "Files", nil), (.changes, "Changes", "2"),
                                               (.pullRequests, "PRs", "1")], selection: state.upper)
                        PanelLoader(isCollapsed: collapsed) {
                            rows(["Package.swift", "Sources/Panel.swift", "Tests/PanelTests.swift"])
                        }
                    }
                },
                lower: { collapsed in
                    VStack(alignment: .leading, spacing: 0) {
                        AreaModeBar(options: [(.todos, "Todos", "1/3"), (.notes, "Notes", nil)], selection: state.lower)
                        PanelLoader(isCollapsed: collapsed) {
                            rows(["Review layout", "Verify both themes", "Check keyboard resizing"])
                        }
                    }
                }
            )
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
