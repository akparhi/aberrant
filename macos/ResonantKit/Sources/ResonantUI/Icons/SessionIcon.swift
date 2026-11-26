import ResonantCore
import SwiftUI

public struct SessionIcon: View {
    private let launcher: LauncherID?

    public init(launcher: LauncherID?) {
        self.launcher = launcher
    }

    public var body: some View {
        if let launcher {
            Text(launcher.rawValue.prefix(1).uppercased()).font(.caption)
        } else {
            ChromeIcon(.terminal)
        }
    }
}
