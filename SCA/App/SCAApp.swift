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
            // Fyll på notiserna varje gång appen öppnas.
            if phase == .active { Task { await signals.refresh() } }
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
        return true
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
