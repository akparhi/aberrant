import AberrantCore
import SwiftUI

extension GalleryScene {
    static let permissionsPaneScenes: [GalleryScene] = [
        permissionsScene("settings-permissions", PermissionSnapshot([
            .helper(.accessibility): .granted, .helper(.screenRecording): .granted,
            .host(.notifications): .granted, .host(.fullDiskAccess): .granted,
        ])),
        permissionsScene("settings-permissions-missing", PermissionSnapshot([
            .helper(.accessibility): .granted, .helper(.screenRecording): .missing,
            .host(.notifications): .missing, .host(.fullDiskAccess): .missing,
        ])),
        permissionsScene("settings-permissions-unknown", PermissionSnapshot([
            .host(.notifications): .granted, .host(.fullDiskAccess): .missing,
        ])),
        permissionsScene("settings-permissions-checking", nil),
    ]

    /// As wide as the Settings window's pane column.
    private static func permissionsScene(_ name: String, _ snapshot: PermissionSnapshot?) -> GalleryScene {
        GalleryScene(name, size: CGSize(width: 530, height: 640)) { theme in
            PermissionsPane(snapshot: snapshot, onRequest: { _ in }, onOpenSettings: { _ in })
                .padding(24)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(theme.chrome.surface.swiftUIColor)
        }
    }
}
