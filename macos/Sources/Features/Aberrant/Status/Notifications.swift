import AppKit
import os
import AberrantCore
import UserNotifications

/// One notification a tab asked for through `notify`.
struct TabNotification {
    let id: String
    let tab: TabID
    let title: String
    let subtitle: String
    let body: String
}

/// Where tab notifications go. The app uses the system center; the harness records them instead, because the
/// system center would prompt for permission and fill the user's Notification Center.
@MainActor
protocol NotificationDelivery: AnyObject {
    /// Called with the tab when the user clicks one of its notifications.
    var onPresent: (TabID) -> Void { get set }
    func deliver(_ notification: TabNotification)
    func withdraw(_ ids: [String])
}

/// Posts a notification for each `notify` effect unless its tab is already in front, and presents the tab when the
/// user clicks it. A tab's notifications are withdrawn once the tab is shown or closed.
@MainActor
final class Notifications {
    private let store: WorkspaceStore
    private let delivery: NotificationDelivery
    private let window: () -> NSWindow?
    private var delivered: [TabID: [String]] = [:]

    init(store: WorkspaceStore, delivery: NotificationDelivery, window: @escaping () -> NSWindow?) {
        self.store = store
        self.delivery = delivery
        self.window = window
        delivery.onPresent = { [weak self] in self?.present($0) }
    }

    func observe(_ effect: Effect) {
        switch effect {
        case .notify(let id, let title, let body):
            guard let tab = store.tab(id), !isInFront(id) else { return }
            let project = store.state.projects.first { $0.id == tab.project }?.name ?? ""
            let notification = TabNotification(id: UUID().uuidString, tab: id, title: title, subtitle: project, body: body)
            delivered[id, default: []].append(notification.id)
            delivery.deliver(notification)
        case .show(let id), .discard(let id):
            withdraw(id)
        case .materialize, .hide, .applyTheme, .confirmDiscardEdits, .persist, .setStaged, .forgetProject:
            break
        }
    }

    /// Selects the tab and its project and brings the window forward, as clicking the tab's notification does.
    func present(_ id: TabID) {
        guard store.tab(id) != nil else { return }
        store.send(.selectTab(id))
        withdraw(id)
        window()?.makeKeyAndOrderFront(nil)
    }

    private func isInFront(_ id: TabID) -> Bool {
        let state = store.state
        let shown = state.selectedProject.flatMap { state.selectedTab[$0] }
        return shown == id && NSApp.isActive && window()?.isKeyWindow == true
    }

    private func withdraw(_ id: TabID) {
        guard let ids = delivered.removeValue(forKey: id) else { return }
        delivery.withdraw(ids)
    }
}

/// Delivers through `UNUserNotificationCenter`. It takes over the center's delegate and passes every notification
/// that is not a tab's on to Ghostty's own delegate, so stock surfaces keep their notifications.
@MainActor
final class SystemNotificationDelivery: NSObject, NotificationDelivery, @preconcurrency UNUserNotificationCenterDelegate {
    private static let logger = Logger(subsystem: "aberrant", category: "notifications")
    private static let tabKey = "aberrantTab"

    var onPresent: (TabID) -> Void = { _ in }
    private let center = UNUserNotificationCenter.current()
    private weak var upstream: UNUserNotificationCenterDelegate?

    override init() {
        super.init()
        upstream = center.delegate
        center.delegate = self
    }

    func deliver(_ notification: TabNotification) {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.subtitle = notification.subtitle
        content.body = notification.body
        content.sound = .default
        content.userInfo = [Self.tabKey: notification.tab.rawValue.uuidString]
        let request = UNNotificationRequest(identifier: notification.id, content: content, trigger: nil)
        Task { [center] in
            do {
                guard try await center.requestAuthorization(options: [.alert, .sound]) else { return }
                try await center.add(request)
            } catch {
                Self.logger.error("Could not post a tab notification: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func withdraw(_ ids: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completion: @escaping @Sendable () -> Void
    ) {
        guard let tab = Self.tab(of: response.notification) else {
            upstream?.userNotificationCenter?(center, didReceive: response, withCompletionHandler: completion)
            return
        }
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier { onPresent(tab) }
        completion()
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completion: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        // `Notifications` already dropped the ones whose tab is in front.
        guard Self.tab(of: notification) == nil else { return completion([.banner, .sound]) }
        guard let upstream else { return completion([]) }
        upstream.userNotificationCenter?(center, willPresent: notification, withCompletionHandler: completion)
    }

    private static func tab(of notification: UNNotification) -> TabID? {
        (notification.request.content.userInfo[tabKey] as? String).flatMap(UUID.init(uuidString:)).map(TabID.init(rawValue:))
    }
}

/// The harness's delivery. It keeps every notification so a scenario can count them and click one.
@MainActor
final class RecordedNotificationDelivery: NotificationDelivery {
    var onPresent: (TabID) -> Void = { _ in }
    private var history: [TabNotification] = []
    private var withdrawn: Set<String> = []

    func deliver(_ notification: TabNotification) {
        history.append(notification)
    }

    func withdraw(_ ids: [String]) {
        withdrawn.formUnion(ids)
    }

    /// Clicks one of the tab's notifications that are still on screen. Returns false when it has none.
    private func click(_ tab: TabID) -> Bool {
        guard history.contains(where: { $0.tab == tab && !withdrawn.contains($0.id) }) else { return false }
        onPresent(tab)
        return true
    }

    /// The harness's `notifications` and `click-notification <tab>` actions; nil for any other action.
    func debugPerform(action: String, tab: TabID?) -> JSONRPC.Value? {
        switch (action, tab) {
        case ("notifications", _): debugState
        case ("click-notification", let tab?): .bool(click(tab))
        default: nil
        }
    }

    private var debugState: JSONRPC.Value {
        .array(history.map { notification in
            .object([
                "tab": .string(notification.tab.rawValue.uuidString),
                "title": .string(notification.title),
                "subtitle": .string(notification.subtitle),
                "body": .string(notification.body),
                "onScreen": .bool(!withdrawn.contains(notification.id)),
            ])
        })
    }
}
