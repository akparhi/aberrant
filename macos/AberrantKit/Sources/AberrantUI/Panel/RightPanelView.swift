import AberrantCore
import SwiftUI

public struct RightPanelView<Upper: View, Lower: View>: View {
    private let state: PanelState
    private let onSplitChange: ((Double) -> Void)?
    private let upper: () -> Upper
    private let lower: () -> Lower
    @Environment(\.chromeTheme) private var chrome
    @GestureState private var dragOffset: CGFloat = 0

    public init(
        state: PanelState,
        @ViewBuilder upper: @escaping () -> Upper,
        @ViewBuilder lower: @escaping () -> Lower
    ) {
        self.init(state: state, onSplitChange: nil, upper: upper, lower: lower)
    }

    public init(
        state: PanelState,
        onSplitChange: ((Double) -> Void)?,
        @ViewBuilder upper: @escaping () -> Upper,
        @ViewBuilder lower: @escaping () -> Lower
    ) {
        self.state = state
        self.onSplitChange = onSplitChange
        self.upper = upper
        self.lower = lower
    }

    public var body: some View {
        if state.isOpen {
            GeometryReader { geometry in
                let canResize = onSplitChange != nil
                let areaHeight = max(0, geometry.size.height - PanelDivider.height)
                let minimumShare = min(0.5, max(0.15, PanelHeader.height / max(1, Double(areaHeight))))
                let limits = minimumShare...(1 - minimumShare)
                let split = (state.split.isFinite ? state.split : PanelState().split).clamped(to: limits)
                let preview = (split + dragOffset / max(1, areaHeight)).clamped(to: limits)

                PanelLayout(split: preview) {
                    area(content: upper)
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
                    area(content: lower)
                }
            }
            .frame(width: state.width)
            .foregroundStyle(chrome.foreground.swiftUIColor)
            .background(chrome.surface.swiftUIColor)
        }
    }

    private func area<Content: View>(content: () -> Content) -> some View {
        content()
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
    }
}

private struct PanelLayout: Layout {
    var split: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rowProposal = ProposedViewSize(width: bounds.width, height: nil)
        let divider = subviews[1].sizeThatFits(rowProposal).height
        let available = max(0, bounds.height - divider)
        let upper = available * split
        let lower = max(0, available - upper)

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
