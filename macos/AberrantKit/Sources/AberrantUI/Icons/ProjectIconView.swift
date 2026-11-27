import AberrantCore
import SwiftUI

public struct ProjectIconView: View {
    private let project: Project
    private let image: Image?
    private let size: CGFloat
    @Environment(\.chromeTheme) private var chrome

    /// `size` is 16 in sidebar rows and the add-project list, 24 in the collapsed rail.
    public init(project: Project, image: Image? = nil, size: CGFloat = 16) {
        self.project = project
        self.image = image
        self.size = size
    }

    public var body: some View {
        Group {
            if let image {
                image.renderingMode(.original).resizable().scaledToFill()
            } else {
                Text(project.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1).uppercased())
                    // The natural line, centred in the tile: `.textStyle`'s exact one-em line drops the initial 2 pt below the mock.
                    .font((size > 16 ? TextStyle.railInitial : .projectInitial).font)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(Self.initialInk)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background((project.color.themeColor ?? chrome.accent).swiftUIColor)
            }
        }
        .frame(width: size, height: size)
        // Doubled because the clip keeps only the inner half: a 1 pt edge inside the mask.
        .overlay { IconMask().stroke(Self.edge, lineWidth: 2) }
        .clipShape(IconMask())
        .accessibilityHidden(true)
    }

    /// Both fixed across themes, like the brand colours: the tile sits on a bright project colour.
    private static let initialInk = Color(.sRGB, red: 0x16 / 255, green: 0x11 / 255, blue: 0x0D / 255)
    private static let edge = Color.white.opacity(0x1F / 255)
}
