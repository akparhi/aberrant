import AppKit
import ObjectiveC

/// A background launch (`GHOSTTY_MAC_LAUNCH_SOURCE=background`, set by test harnesses) must never take focus from
/// the user. Upstream Ghostty and Resonant activate the app from many places: explicit `NSApp.activate` calls, and
/// AppKit's own activation when a `.regular` app shows its first window. This enum closes both in one place, so a
/// call site added later is covered too: the app stays `.accessory` (config reloads cannot flip it back), and
/// `NSApplication.activate` does nothing. A normal launch is untouched.
enum BackgroundActivation {
    static let launchSource = "background"

    static var isBackgroundLaunch: Bool {
        ProcessInfo.processInfo.environment["GHOSTTY_MAC_LAUNCH_SOURCE"] == launchSource
    }

    /// Idempotent; call before the first window shows.
    static func installIfBackgroundLaunch() {
        guard isBackgroundLaunch, !installed else { return }
        installed = true
        NSApp.setActivationPolicy(.accessory)
        replace(#selector(NSApplication.activate(ignoringOtherApps:)),
                with: { (_: NSApplication, _: Bool) in } as @convention(block) (NSApplication, Bool) -> Void)
        replace(NSSelectorFromString("activate"), with: { (_: NSApplication) in } as @convention(block) (NSApplication) -> Void)
        replace(#selector(NSApplication.setActivationPolicy(_:)),
                with: { (_: NSApplication, _: NSApplication.ActivationPolicy) -> Bool in true }
                    as @convention(block) (NSApplication, NSApplication.ActivationPolicy) -> Bool)
    }

    private static var installed = false

    private static func replace(_ selector: Selector, with block: Any) {
        guard let method = class_getInstanceMethod(NSApplication.self, selector) else { return }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }
}
