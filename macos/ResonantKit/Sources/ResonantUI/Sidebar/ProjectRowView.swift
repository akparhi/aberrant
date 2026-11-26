import ResonantCore
import SwiftUI

public struct ProjectRowView: View {
    private let project: Project
    private let isSelected: Bool
    private let onSelect: () -> Void
    @Environment(\.chromeTheme) private var chrome

    public init(project: Project, isSelected: Bool, onSelect: @escaping () -> Void) {
        self.project = project
        self.isSelected = isSelected
        self.onSelect = onSelect
    }

    public var body: some View {
        Button(action: onSelect) {
            HStack {
                ProjectIconView(project: project)
                Text(project.name)
                Spacer(minLength: 0)
            }
            .padding(6)
            .background(isSelected ? chrome.selection.swiftUIColor : chrome.surface.swiftUIColor)
        }
        .buttonStyle(.plain)
    }
}
