import CloudKit
import SwiftUI
import UIKit

/// UIKit hooks SwiftUI doesn't expose: remote-notification registration and
/// delivery (CloudKit pushes for friends), and accepting an iCloud share —
/// a friend's invite link — which arrives on the scene delegate.
final class SocialAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Silent pushes need no permission prompt; alerts use the one the
        // app already asks for.
        application.registerForRemoteNotifications()
        DataRefresh.watchHealth()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        SocialService.shared.gotPushToken(deviceToken)
    }

    func application(_ application: UIApplication,
                     didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        await SocialService.handleRemoteNotification(userInfo) ? .newData : .noData
    }

    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        config.delegateClass = SocialSceneDelegate.self
        return config
    }
}

final class SocialSceneDelegate: NSObject, UIWindowSceneDelegate {
    /// Cold launch from an invite link.
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        if let metadata = connectionOptions.cloudKitShareMetadata {
            Task { @MainActor in await SocialService.shared.accept(metadata) }
        }
        if let url = connectionOptions.userActivities.first(where: { $0.activityType == NSUserActivityTypeBrowsingWeb })?.webpageURL { SocialService.shared.open(url) }
    }

    /// An invite link to steady.hxr.life, opened while running.
    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        if userActivity.activityType == NSUserActivityTypeBrowsingWeb, let url = userActivity.webpageURL { SocialService.shared.open(url) }
    }

    /// Invite link opened while running.
    func windowScene(_ windowScene: UIWindowScene,
                     userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata) {
        Task { @MainActor in await SocialService.shared.accept(cloudKitShareMetadata) }
    }
}
