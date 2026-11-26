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
                image.resizable().scaledToFit()
            } else {
                Text(project.name.prefix(1).uppercased()).font(.caption)
            }
        }
        .frame(width: 18, height: 18)
        .background(chrome.raised.swiftUIColor, in: IconMask())
        .clipShape(IconMask())
        .accessibilityHidden(true)
    }
}
