import AberrantCore
import SwiftUI

extension GalleryScene {
    static let lowerPanelScenes: [GalleryScene] = [
        GalleryScene("lower-panel", size: CGSize(width: 320, height: 443)) { _ in
            LowerPanelGallery()
        },
    ]
}

/// The lower area of mock sfJc7: the Todos | Notes bar over the active tab's todos.
private struct LowerPanelGallery: View {
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        VStack(spacing: 0) {
            AreaModeBar(selection: .todos, todos: .available(TodosGallery.todoList)) { _ in }
                .panelHeaderRow()
            TodosView(sessionTitle: "Claude · plan", state: .available(TodosGallery.todoList),
                      agentCalls: TodosGallery.agentCalls)
        }
        .background(chrome.surface.swiftUIColor)
    }
}
