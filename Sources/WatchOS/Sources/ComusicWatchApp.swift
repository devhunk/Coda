import SwiftUI
import WatchKit

@MainActor
final class ComusicWatchAppDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() {
        WatchAccountStore.shared.activate()
        WatchCompanionClient.shared.activate()
        WatchPlaybackCoordinator.shared.activate()
    }

    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            if let urlTask = task as? WKURLSessionRefreshBackgroundTask {
                WatchOfflineManager.shared.handleBackgroundURLSessionRefresh(urlTask)
            } else if let wcTask = task as? WKWatchConnectivityRefreshBackgroundTask {
                WatchCompanionClient.shared.handleBackgroundTask(wcTask)
            } else {
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }
}

@main
@MainActor
struct ComusicWatchApp: App {
    @WKApplicationDelegateAdaptor(ComusicWatchAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var coordinator = WatchPlaybackCoordinator.shared
    @StateObject private var catalog = WatchMusicCatalogService.shared
    @StateObject private var lyrics = WatchLyricsController.shared
    @StateObject private var offlineManager = WatchOfflineManager.shared
    @StateObject private var accountStore = WatchAccountStore.shared
    @StateObject private var companionClient = WatchCompanionClient.shared
    @StateObject private var router = WatchNavigationRouter()

    var body: some Scene {
        WindowGroup {
            WatchMainView()
                .environmentObject(coordinator)
                .environmentObject(catalog)
                .environmentObject(lyrics)
                .environmentObject(offlineManager)
                .environmentObject(accountStore)
                .environmentObject(companionClient)
                .environmentObject(router)
                .tint(WatchAppleMusicTheme.accent)
                .onOpenURL { url in
                    router.handleDeepLink(url, coordinator: coordinator)
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        companionClient.refreshSessionState()
                        coordinator.refreshNetworkPath()
                    }
                }
        }
    }
}
