import ResonantCore
import SwiftUI

extension GalleryScene {
    static let statusScenes = [
        GalleryScene("status", size: CGSize(width: 400, height: 168)) { theme in
            let chrome = theme.chrome
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    Text("Placement")
                    Text("Idle").frame(maxWidth: .infinity)
                    Text("Working").frame(maxWidth: .infinity)
                    Text("Needs input").frame(maxWidth: .infinity)
                }
                .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                sampleRow("Project row", size: 10, background: chrome.selection)
                sampleRow("Tab", size: 12, background: chrome.background)
                sampleRow("Sidebar rail", size: 13, background: chrome.surface)
            }
            .font(.system(size: 12))
            .foregroundStyle(chrome.foreground.swiftUIColor)
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(chrome.raised.swiftUIColor)
            .transaction { $0.disablesAnimations = true }
        },
    ]

    private static func sampleRow(_ label: String, size: CGFloat, background: ThemeColor) -> some View {
        GridRow {
            Text(label)
            ForEach([AgentStatus.idle, .working, .needsInput], id: \.self) { status in
                StatusIndicatorView(status: status, size: size)
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .background(background.swiftUIColor, in: RoundedRectangle(cornerRadius: 5))
            }
        }
    }
}
