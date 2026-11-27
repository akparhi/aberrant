import SwiftUI

extension GalleryScene {
    static let cuaPermissionScenes: [GalleryScene] = [
        GalleryScene("cua-permissions", size: CGSize(width: 344, height: 88)) { _ in
            ComputerUsePermissionsView(accessibilityGranted: true, screenRecordingGranted: true)
        },
        GalleryScene("cua-permissions-missing", size: CGSize(width: 344, height: 144)) { _ in
            ComputerUsePermissionsView(accessibilityGranted: false, screenRecordingGranted: false)
        },
    ]
}
