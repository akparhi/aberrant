import ResonantCore
import SwiftUI

public struct ProjectIconView: View {
    private let project: Project
    private let image: Image?
    @Environment(\.chromeTheme) private var chrome

    public init(project: Project, image: Image? = nil) {
        self.project = project
        self.image = image
    }

    public var body: some View {
        Group {
            if let image {
                image.renderingMode(.original).resizable().scaledToFit()
            } else {
                Text(project.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1).uppercased())
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(chrome.surface.swiftUIColor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(chrome.accent.swiftUIColor)
            }
        }
        .frame(width: 18, height: 18)
        .clipShape(IconMask())
        .accessibilityHidden(true)
    }
}
