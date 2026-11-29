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
            .host(.notifications): .denied, .host(.fullDiskAccess): .missing,
        ])),
        permissionsScene("settings-permissions-unknown", PermissionSnapshot([
            .helper(.accessibility): .unknown, .helper(.screenRecording): .unknown,
            .host(.notifications): .granted, .host(.fullDiskAccess): .unknown,
        ])),
        permissionsScene("settings-permissions-checking", PermissionSnapshot([
            .host(.notifications): .missing, .host(.fullDiskAccess): .granted,
        ])),
        permissionsScene("settings-permissions-requesting", PermissionSnapshot([
            .helper(.accessibility): .granted, .helper(.screenRecording): .missing,
            .host(.notifications): .missing, .host(.fullDiskAccess): .missing,
        ]), requesting: .helper(.screenRecording), failedRequest: .host(.notifications), agentsNeedRestart: true),
        permissionsScene("settings-permissions-unfinished", PermissionSnapshot([
            .helper(.accessibility): .missing, .helper(.screenRecording): .missing,
            .host(.notifications): .granted, .host(.fullDiskAccess): .granted,
        ]), unfinishedRequest: .helper(.accessibility)),
    ]

    /// As wide as the Settings window's pane column.
    private static func permissionsScene(
        _ name: String, _ snapshot: PermissionSnapshot,
        requesting: Permission? = nil, failedRequest: Permission? = nil, unfinishedRequest: Permission? = nil,
        agentsNeedRestart: Bool = false
    ) -> GalleryScene {
        GalleryScene(name, size: CGSize(width: 530, height: 720)) { theme in
            PermissionsPane(
                snapshot: snapshot, requesting: requesting, failedRequest: failedRequest, unfinishedRequest: unfinishedRequest,
                agentsNeedRestart: agentsNeedRestart, onRequest: { _ in }, onOpenSettings: { _ in }
            )
            .padding(24)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(theme.chrome.surface.swiftUIColor)
        }
    }
}
