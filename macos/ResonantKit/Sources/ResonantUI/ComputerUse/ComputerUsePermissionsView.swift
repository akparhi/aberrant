import SwiftUI

public struct ComputerUsePermissionsView: View {
    @Environment(\.chromeTheme) private var chrome
    private let accessibilityGranted: Bool
    private let screenRecordingGranted: Bool

    public init(accessibilityGranted: Bool, screenRecordingGranted: Bool) {
        self.accessibilityGranted = accessibilityGranted
        self.screenRecordingGranted = screenRecordingGranted
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Computer Use").font(.callout.weight(.semibold))
            permission("Accessibility", granted: accessibilityGranted)
            permission("Screen Recording", granted: screenRecordingGranted)

            if !accessibilityGranted || !screenRecordingGranted {
                Divider().overlay(chrome.border.swiftUIColor)
                Text("In System Settings → Privacy & Security, enable the missing permissions for Resonant Computer Use.")
                    .font(.caption)
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.surface.swiftUIColor)
    }

    private func permission(_ title: String, granted: Bool) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 6)
            Label(granted ? "Granted" : "Missing", systemImage: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle((granted ? chrome.success : chrome.attention).swiftUIColor)
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }
}
