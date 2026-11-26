import ResonantCore
import SwiftUI

extension GalleryScene {
    static let lowerPanelScenes: [GalleryScene] = [
        GalleryScene("lower-stubs", size: CGSize(width: 344, height: 408)) { _ in
            LowerPanelGallery()
        },
    ]
}

private struct LowerPanelGallery: View {
    @Environment(\.chromeTheme) private var chrome
    @State private var notes = NotesFixtures.scratchpad

    var body: some View {
        VStack(spacing: 1) {
            TodosView(sessionTitle: "Claude · plan", state: .available(TodoFixtures.claude), agentCalls: [
                TodosView.AgentCall(id: "toolu_018dQeg9QNHGRDy75gZD7rxq", name: "pb04-check", todos: [
                    TodoItem(id: "1", text: "Fold paper", status: .completed),
                ]),
            ])
            .frame(height: 190)
            NotesView(content: $notes, saveState: .saved)
            ComputerUsePermissionsView(accessibilityGranted: true, screenRecordingGranted: false)
        }
        .background(chrome.border.swiftUIColor)
    }
}
