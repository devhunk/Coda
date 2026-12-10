import ComusicMusicKit
import SwiftUI

enum WatchMainPage: Int, Hashable {
    case discover = 0
    case nowPlaying = 1
    case library = 2
}

enum WatchNowPlayingSubPage: Int, Hashable {
    case controls = 0
    case lyrics = 1
    case queueOutput = 2
}

enum WatchLibraryDestination: Hashable {
    case search
    case offlineManager
    case accounts
    case playlist(WatchProviderPlaylist)
    case playlistByID(Int)
}

@MainActor
final class WatchNavigationRouter: ObservableObject {
    @Published var selectedPage: WatchMainPage = .nowPlaying
    @Published var nowPlayingSubPage: WatchNowPlayingSubPage = .controls
    @Published var libraryPath: [WatchLibraryDestination] = []

    func openNowPlaying(subPage: WatchNowPlayingSubPage = .controls) {
        nowPlayingSubPage = subPage
        withAnimation(.easeInOut(duration: 0.22)) {
            selectedPage = .nowPlaying
        }
    }

    func openOfflineLibrary() {
        selectedPage = .library
        libraryPath = [.offlineManager]
    }

    func openAccounts() {
        selectedPage = .library
        libraryPath = [.accounts]
    }

    func openPlaylist(_ playlist: WatchProviderPlaylist) {
        selectedPage = .library
        libraryPath = [.playlist(playlist)]
    }

    func openPlaylist(id: Int) {
        selectedPage = .library
        libraryPath = [.playlistByID(id)]
    }

    func handleDeepLink(_ url: URL, coordinator: WatchPlaybackCoordinator) {
        guard url.scheme?.lowercased() == "comusicwatch" else { return }
        let host = (url.host ?? "").lowercased()
        let pathComponents = url.pathComponents.filter { $0 != "/" }

        switch host {
        case "nowplaying", "player":
            openNowPlaying(subPage: .controls)

        case "lyrics":
            openNowPlaying(subPage: .lyrics)

        case "queue":
            openNowPlaying(subPage: .queueOutput)

        case "offline":
            if WatchOfflineManager.shared.items.isEmpty {
                openOfflineLibrary()
            } else {
                coordinator.playOfflineLibrary()
                openNowPlaying(subPage: .controls)
            }

        case "daily":
            openNowPlaying(subPage: .controls)
            Task {
                await coordinator.playDailyRecommendations()
            }

        case "fm":
            openNowPlaying(subPage: .controls)
            Task {
                await coordinator.playPersonalFM()
            }

        case "playlist":
            if let idString = pathComponents.first, let id = Int(idString) {
                openPlaylist(id: id)
            }

        default:
            break
        }
    }
}

struct WatchMainView: View {
    @EnvironmentObject private var coordinator: WatchPlaybackCoordinator
    @EnvironmentObject private var router: WatchNavigationRouter

    var body: some View {
        TabView(selection: $router.selectedPage) {
            WatchDiscoverView()
                .tag(WatchMainPage.discover)

            WatchNowPlayingView()
                .tag(WatchMainPage.nowPlaying)

            WatchLibraryRootView()
                .tag(WatchMainPage.library)
        }
        .tabViewStyle(.page)
        .onChange(of: coordinator.currentTrack?.id) { oldID, newID in
            // Auto-focus Now Playing when a queue transitions from empty to active.
            if oldID == nil, newID != nil, router.selectedPage != .nowPlaying {
                router.openNowPlaying(subPage: .controls)
            }
        }
    }
}
