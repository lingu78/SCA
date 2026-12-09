import CloudKit
import SwiftUI
import UIKit

@main
struct SCAApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = CloudStore.shared
    @StateObject private var signals = PhotoSignalScheduler.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(signals)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                // Fyll på notiserna och hämta flödet varje gång appen öppnas.
                // Hämtningen raderar också dina egna bilder som gått ut.
                Task { await signals.refresh() }
                Task { await store.refreshFeedIfReady() }
                // Vännernas bilder syns nu i flödet, så notiserna om dem behövs inte.
                Task { await FriendPostNotifier.shared.clearDelivered() }
            case .background:
                store.scheduleBackgroundCleanup()
            default:
                break
            }
        }
        // iOS väcker appen när en egen bild blivit 24 timmar gammal, så att
        // den raderas ur iCloud även om ingen öppnar appen. Samtidigt ser
        // appen efter nya bilder från vänner, ifall en push inte kommit fram.
        .backgroundTask(.appRefresh(CloudStore.cleanupTaskID)) {
            await CloudStore.shared.runBackgroundCleanup()
            await FriendPostNotifier.shared.checkForNewPosts()
        }
    }
}

/// SwiftUI har inget eget sätt att ta emot en accepterad CloudKit-inbjudan,
/// så vi kopplar in en scene delegate via app-delegaten.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Måste sättas innan uppstarten är klar för att fånga tryck på en notis
        // som startade appen.
        PhotoSignalScheduler.shared.activate()
        // Tar emot iClouds pushar om nya bilder från vänner.
        FriendPostNotifier.shared.activate(application)
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        // CloudKit sköter själva adressen. Här noteras bara att det fungerar.
        FriendPostNotifier.shared.didRegisterForPush()
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        FriendPostNotifier.shared.didFailToRegisterForPush(error)
    }

    /// Tyst push från CloudKit: något har ändrats i en väns zon. Appen har
    /// ungefär 30 sekunder på sig i bakgrunden.
    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        let subscriptionID = CKNotification(fromRemoteNotificationDictionary: userInfo)?.subscriptionID
        Task { @MainActor in
            let result = await FriendPostNotifier.shared.handlePush(subscriptionID: subscriptionID)
            completionHandler(result)
        }
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    // Appen startas kall genom att vännen trycker på inbjudningslänken.
    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        if let metadata = connectionOptions.cloudKitShareMetadata {
            Task { @MainActor in await CloudStore.shared.accept(metadata) }
        }
    }

    // Appen körs redan när vännen trycker på länken.
    func windowScene(
        _ windowScene: UIWindowScene,
        userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata
    ) {
        Task { @MainActor in await CloudStore.shared.accept(cloudKitShareMetadata) }
    }
}
