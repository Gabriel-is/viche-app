import SwiftUI
import UserNotifications
import VicheKit
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Shared by both platforms: which store to run, push and notification glue.
@MainActor
final class AppModel {
    static let shared = AppModel()
    let store: VicheStore

    init() {
        let d = UserDefaults.standard
        if d.bool(forKey: "VicheDemo") {
            let mode = DemoService.Mode(rawValue: d.string(forKey: "VicheDemoMode") ?? "") ?? .normal
            store = .demo(mode: mode)
        } else {
            store = .live()
        }
    }

    var isDemo: Bool { UserDefaults.standard.bool(forKey: "VicheDemo") }

    /// Demo only (screenshots): `-VicheOpenRoom <id>` opens a conversation at launch.
    func openDemoRoom() {
        guard isDemo, let id = UserDefaults.standard.string(forKey: "VicheOpenRoom"),
              let link = DeepLink(url: URL(string: "viche://room/\(id)")!) else { return }
        Task { try? await Task.sleep(nanoseconds: 600_000_000); store.deepLink = link }
    }

    static var pushEnvironment: PushEnvironment {
        #if DEBUG
        return .sandbox
        #else
        return .production
        #endif
    }

    func askForNotifications(register: @escaping () -> Void) {
        guard !isDemo else { return }
        let c = UNUserNotificationCenter.current()
        c.setNotificationCategories(VicheNotifications.categories())
        c.requestAuthorization(options: [.alert, .sound, .badge]) { ok, _ in
            if ok { DispatchQueue.main.async(execute: register) }
        }
    }
}

final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let info = notification.request.content.userInfo
        let p = PushPayload(userInfo: info)
        let visible = await MainActor.run { AppModel.shared.store.visibleRoom }
        // Already looking at that conversation: no banner, just refresh.
        if let p, p.roomId == visible {
            await AppModel.shared.store.loadNew(room: p.roomId)
            return []
        }
        await AppModel.shared.store.refresh()
        return [.banner, .list, .sound, .badge]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let store = await MainActor.run { AppModel.shared.store }
        if let link = await VicheNotifications.handle(response, store: store) {
            await MainActor.run { store.deepLink = link }
        }
    }
}

#if os(iOS)
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    let notifications = NotificationDelegate()

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = notifications
        UNUserNotificationCenter.current().setNotificationCategories(VicheNotifications.categories())
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in await AppModel.shared.store.registerPush(token: deviceToken, platform: .ios, environment: AppModel.pushEnvironment) }
    }

    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        await AppModel.shared.store.refresh()
        return .newData
    }
}

@main
struct VicheApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @Environment(\.scenePhase) var phase

    var body: some Scene {
        WindowGroup {
            RootView(store: AppModel.shared.store)
                .onChange(of: AppModel.shared.store.phase) { _, p in
                    if p == .ready { AppModel.shared.askForNotifications { UIApplication.shared.registerForRemoteNotifications() } }
                }
                .task {
                    AppModel.shared.openDemoRoom()
                    if AppModel.shared.store.phase != .signedOut {
                        AppModel.shared.askForNotifications { UIApplication.shared.registerForRemoteNotifications() }
                    }
                }
        }
    }
}
#else
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    let notifications = NotificationDelegate()

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = notifications
        UNUserNotificationCenter.current().setNotificationCategories(VicheNotifications.categories())
    }

    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in await AppModel.shared.store.registerPush(token: deviceToken, platform: .macos, environment: AppModel.pushEnvironment) }
    }

    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        Task { @MainActor in await AppModel.shared.store.refresh() }
    }
}

@main
struct VicheApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        WindowGroup {
            RootView(store: AppModel.shared.store)
                .frame(minWidth: 720, minHeight: 480)
                .onChange(of: AppModel.shared.store.phase) { _, p in
                    if p == .ready { AppModel.shared.askForNotifications { NSApplication.shared.registerForRemoteNotifications() } }
                }
                .task {
                    AppModel.shared.openDemoRoom()
                    if AppModel.shared.store.phase != .signedOut {
                        AppModel.shared.askForNotifications { NSApplication.shared.registerForRemoteNotifications() }
                    }
                }
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Agent traffic") { AppModel.shared.store.deepLink = .traffic }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
            }
        }
        Settings {
            SettingsView(store: AppModel.shared.store).modifier(Themed(.system))
        }
    }
}
#endif
