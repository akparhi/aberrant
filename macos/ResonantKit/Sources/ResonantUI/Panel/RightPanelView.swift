import ResonantCore
import SwiftUI

public struct RightPanelView<Upper: View, Lower: View>: View {
    private let state: PanelState
    private let onSplitChange: ((Double) -> Void)?
    private let onCollapseChange: ((PanelArea, Bool) -> Void)?
    private let upper: (Bool) -> Upper
    private let lower: (Bool) -> Lower
    @Environment(\.chromeTheme) private var chrome
    @GestureState private var dragOffset: CGFloat = 0

    public init(
        state: PanelState,
        @ViewBuilder upper: @escaping (Bool) -> Upper,
        @ViewBuilder lower: @escaping (Bool) -> Lower
    ) {
        self.init(state: state, onSplitChange: nil, onCollapseChange: nil, upper: upper, lower: lower)
    }

    public init(
        state: PanelState,
        onSplitChange: ((Double) -> Void)?,
        onCollapseChange: ((PanelArea, Bool) -> Void)?,
        @ViewBuilder upper: @escaping (Bool) -> Upper,
        @ViewBuilder lower: @escaping (Bool) -> Lower
    ) {
        self.state = state
        self.onSplitChange = onSplitChange
        self.onCollapseChange = onCollapseChange
        self.upper = upper
        self.lower = lower
    }

    public var body: some View {
        if state.isOpen {
            GeometryReader { geometry in
                let canResize = state.collapsed.isEmpty && onSplitChange != nil
                let areaHeight = max(0, geometry.size.height - PanelDivider.height)
                let minimumShare = min(0.5, max(0.15, PanelHeader.height / max(1, Double(areaHeight))))
                let limits = minimumShare...(1 - minimumShare)
                let split = (state.split.isFinite ? state.split : PanelState().split).clamped(to: limits)
                let preview = (split + dragOffset / max(1, areaHeight)).clamped(to: limits)

                PanelLayout(collapsed: state.collapsed, split: preview) {
                    area(.upper, content: upper)
                    if canResize, let onSplitChange {
                        PanelDivider(split: preview) { adjustment in
                            onSplitChange((split + adjustment).clamped(to: limits))
                        }
                        .gesture(
                            DragGesture(coordinateSpace: .global)
                                .updating($dragOffset) { value, offset, _ in offset = value.translation.height }
                                .onEnded { value in
                                    let ratio = (split + value.translation.height / max(1, areaHeight))
                                        .clamped(to: limits)
                                    if ratio != split { onSplitChange(ratio) }
                                }
                        )
                    } else {
                        PanelDivider()
                    }
                    area(.lower, content: lower)
                }
            }
            .frame(width: state.width)
            .foregroundStyle(chrome.foreground.swiftUIColor)
            .background(chrome.surface.swiftUIColor)
        }
    }

    private func area<Content: View>(_ area: PanelArea, content: (Bool) -> Content) -> some View {
        let collapsed = state.collapsed.contains(area)
        let name = area == .upper ? "upper panel" : "lower panel"
        return content(collapsed)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: collapsed ? nil : 0,
                   maxHeight: collapsed ? nil : .infinity, alignment: .topLeading)
            .overlay(alignment: .topTrailing) {
                if let onCollapseChange {
                    let label = collapsed ? "Expand \(name)" : "Collapse \(name)"
                    Button {
                        onCollapseChange(area, !collapsed)
                    } label: {
                        Caret()
                            .fill(chrome.mutedForeground.swiftUIColor)
                            .frame(width: 7.5, height: 3.75)
                            .rotationEffect(.degrees(collapsed ? -90 : 0))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(label)
                    .help(label)
                    .padding(.top, 8)
                    .padding(.trailing, 12)
                }
            }
            .clipped()
    }
}

/// Phosphor's caret-down-fill as the mocks draw it: a 7.5 x 3.75 pt downward triangle.
private struct Caret: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

private struct PanelLayout: Layout {
    var collapsed: Set<PanelArea>
    var split: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rowProposal = ProposedViewSize(width: bounds.width, height: nil)
        let divider = subviews[1].sizeThatFits(rowProposal).height
        let available = max(0, bounds.height - divider)
        let upperRow = collapsed.contains(.upper) ? subviews[0].sizeThatFits(rowProposal).height : nil
        let lowerRow = collapsed.contains(.lower) ? subviews[2].sizeThatFits(rowProposal).height : nil
        let upper = upperRow ?? (lowerRow.map { max(0, available - $0) } ?? available * split)
        let lower = lowerRow ?? max(0, available - upper)

        var top = bounds.minY
        for (subview, height) in zip(subviews, [upper, divider, lower]) {
            subview.place(at: CGPoint(x: bounds.minX, y: top), anchor: .topLeading,
                          proposal: ProposedViewSize(width: bounds.width, height: height))
            top += height
        }
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
