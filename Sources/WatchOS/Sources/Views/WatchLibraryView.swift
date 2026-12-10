import ComusicMusicKit
import SwiftUI

struct WatchLibraryRootView: View {
    @EnvironmentObject private var coordinator: WatchPlaybackCoordinator
    @EnvironmentObject private var catalog: WatchMusicCatalogService
    @EnvironmentObject private var offlineManager: WatchOfflineManager
    @EnvironmentObject private var accountStore: WatchAccountStore
    @EnvironmentObject private var companionClient: WatchCompanionClient
    @EnvironmentObject private var router: WatchNavigationRouter

    @State private var library: WatchLibraryPlaylists = .empty
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var refreshNonce = 0
    @State private var boundaryHapticTrigger = 0

    private var accountSignature: String {
        accountStore.accounts.map { "\($0.provider.rawValue):\($0.userID)" }.sorted().joined(separator: ",")
    }

    var body: some View {
        NavigationStack(path: $router.libraryPath) {
            List {
                // Quick entry points: Search, Offline Library, Accounts & Sync
                Section {
                    NavigationLink(value: WatchLibraryDestination.search) {
                        Label("聚合搜索", systemImage: "magnifyingglass")
                    }
                    .accessibilityLabel("聚合搜索")
                    .accessibilityHint("支持听写与表盘输入，聚合搜索多平台歌曲")

                    NavigationLink(value: WatchLibraryDestination.offlineManager) {
                        HStack {
                            Label("离线曲库", systemImage: "arrow.down.circle.fill")
                                .foregroundStyle(.teal)
                            Spacer()
                            Text("\(offlineManager.items.count) 首")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("离线曲库，已缓存 \(offlineManager.items.count) 首，已用 \(WatchFormatters.byteCount(offlineManager.usedBytes))")
                    .accessibilityHint("轻点管理离线歌曲与存储配额")

                    NavigationLink(value: WatchLibraryDestination.accounts) {
                        HStack {
                            Label("账号与同步", systemImage: "person.crop.circle")
                            Spacer()
                            Text("\(accountStore.signedInProviders.count)/5")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("账号与同步，已登录 \(accountStore.signedInProviders.count) 个平台，iPhone \(companionClient.isReachable ? "已连接" : "未连接")")
                    .accessibilityHint("轻点查看各平台账号和同步状态")
                }

                if let warning = catalog.lastWarning {
                    Text(warning)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                playlistsContent
            }
            .navigationTitle("曲库")
            .navigationDestination(for: WatchLibraryDestination.self) { destination in
                switch destination {
                case .search:
                    WatchAggregatedSearchView()
                case .offlineManager:
                    WatchOfflineManagementView()
                case .accounts:
                    WatchAccountsSyncView()
                case .playlist(let playlist):
                    WatchPlaylistDetailView(playlist: playlist)
                case .playlistByID(let playlistID):
                    WatchPlaylistByIDDetailView(playlistID: playlistID)
                }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: boundaryHapticTrigger)
            .task(id: "\(accountSignature)|\(catalog.pinnedPlaylistIDs.count)|\(refreshNonce)") {
                await loadPlaylists()
            }
        }
    }

    @ViewBuilder
    private var playlistsContent: some View {
        if isLoading && library.isEmpty {
            Section("我的歌单") {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("正在载入歌单")
            }
        } else if let errorMessage, library.isEmpty {
            Section("我的歌单") {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if accountStore.accounts.isEmpty {
                    NavigationLink(value: WatchLibraryDestination.accounts) {
                        Label("前往账号与同步", systemImage: "person.crop.circle")
                    }
                } else {
                    Button("重试") {
                        refreshNonce += 1
                    }
                }
            }
        } else if library.isEmpty {
            Section("我的歌单") {
                Text("暂时没有歌单")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } else {
            if !library.pinnedPlaylists.isEmpty {
                playlistSection("置顶歌单", playlists: library.pinnedPlaylists)
            }
            if !library.likedPlaylists.isEmpty {
                playlistSection("我喜欢的音乐", playlists: library.likedPlaylists)
            }
            if !library.createdPlaylists.isEmpty {
                playlistSection("创建的歌单", playlists: library.createdPlaylists)
            }
            if !library.subscribedPlaylists.isEmpty {
                playlistSection("收藏的歌单", playlists: library.subscribedPlaylists)
            }
        }
    }

    private func playlistSection(_ title: String, playlists: [WatchProviderPlaylist]) -> some View {
        Section(title) {
            ForEach(Array(playlists.enumerated()), id: \.element.id) { index, playlist in
                NavigationLink(value: WatchLibraryDestination.playlist(playlist)) {
                    WatchPlaylistSummaryRow(
                        playlist: playlist,
                        isPinned: catalog.isPinned(playlistID: playlist.id)
                    )
                }
                .onAppear {
                    if index == playlists.count - 1 {
                        boundaryHapticTrigger += 1
                    }
                }
            }
        }
    }

    private func loadPlaylists() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let loaded = try await catalog.fetchPinnedAndLibraryPlaylists()
            guard !Task.isCancelled else { return }
            library = loaded
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Playlist Row

struct WatchPlaylistSummaryRow: View {
    let playlist: WatchProviderPlaylist
    let isPinned: Bool

    var body: some View {
        HStack(spacing: 8) {
            if playlist.isLikedSongsList {
                Image(systemName: "heart.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .frame(width: 34, height: 34)
                    .background(Color.orange.opacity(0.16), in: .rect(cornerRadius: 7))
                    .accessibilityHidden(true)
            } else {
                WatchArtworkView(urlString: playlist.coverURL, size: 34)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text("\(playlist.provider.name) · \(playlist.trackCount) 首")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 2)

            if isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(playlist.name)，\(playlist.provider.name)，共 \(playlist.trackCount) 首\(isPinned ? "，已置顶" : "")")
        .accessibilityHint("轻点查看歌单详情")
    }
}

// MARK: - Playlist Detail View (with "下载到手表" & Pin Toggle)

struct WatchPlaylistDetailView: View {
    @EnvironmentObject private var coordinator: WatchPlaybackCoordinator
    @EnvironmentObject private var catalog: WatchMusicCatalogService
    @EnvironmentObject private var offlineManager: WatchOfflineManager
    @EnvironmentObject private var router: WatchNavigationRouter
    @ObservedObject private var downloader = WatchOfflineDownloadCoordinator.shared

    let playlist: WatchProviderPlaylist

    @State private var tracks: [Track] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var refreshNonce = 0
    @State private var hapticTrigger = 0
    @State private var boundaryHapticTrigger = 0

    private var offlineCountInPlaylist: Int {
        tracks.filter { offlineManager.isOffline($0) }.count
    }

    var body: some View {
        List {
            if !tracks.isEmpty {
                Section {
                    Button {
                        hapticTrigger += 1
                        coordinator.play(tracks, startingAt: 0, source: .playlist(playlist.id))
                        router.openNowPlaying(subPage: .controls)
                    } label: {
                        Label("播放全部 (\(tracks.count))", systemImage: "play.fill")
                            .foregroundStyle(.orange)
                    }
                    .accessibilityLabel("播放全部 \(tracks.count) 首歌曲")

                    Button {
                        hapticTrigger += 1
                        Task { await downloader.downloadPlaylist(tracks, playlistID: playlist.id) }
                    } label: {
                        HStack {
                            Label("下载到手表", systemImage: "arrow.down.circle.fill")
                                .foregroundStyle(.teal)
                            Spacer()
                            if let batch = downloader.activePlaylistDownloads[playlist.id] {
                                Text("\(batch.completed)/\(batch.total)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            } else if offlineCountInPlaylist > 0 {
                                Text("已存 \(offlineCountInPlaylist)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(downloader.activePlaylistDownloads[playlist.id] != nil)
                    .accessibilityLabel("下载歌单到手表")
                    .accessibilityValue(offlineCountInPlaylist > 0 ? "已离线缓存 \(offlineCountInPlaylist) 首" : "未缓存")
                    .accessibilityHint("将歌单内歌曲下载到手表以供离线播放")

                    Button {
                        hapticTrigger += 1
                        catalog.togglePinned(playlistID: playlist.id)
                    } label: {
                        let pinned = catalog.isPinned(playlistID: playlist.id)
                        Label(pinned ? "取消置顶" : "置顶到发现页", systemImage: pinned ? "pin.slash" : "pin")
                    }
                    .accessibilityLabel(catalog.isPinned(playlistID: playlist.id) ? "取消置顶歌单" : "置顶歌单到发现页")
                }

                if let status = downloader.lastStatusMessage {
                    Text(status)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Section("歌曲") {
                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("正在载入歌曲")
                } else if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("重试") { refreshNonce += 1 }
                } else if tracks.isEmpty {
                    Text("歌单里还没有歌曲")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                        Button {
                            hapticTrigger += 1
                            coordinator.play(tracks, startingAt: index, source: .playlist(playlist.id))
                            router.openNowPlaying(subPage: .controls)
                        } label: {
                            WatchTrackRowView(
                                track: track,
                                isCurrent: coordinator.currentTrack?.id == track.id,
                                showsProvider: false,
                                isOffline: offlineManager.isOffline(track),
                                downloadProgress: offlineManager.activeDownloads[track.id]
                            )
                        }
                        .watchTrackOfflineActions(
                            track: track,
                            playlistID: playlist.id,
                            isOffline: offlineManager.isOffline(track),
                            onDownload: { Task { await downloader.downloadTrack(track, playlistID: playlist.id) } },
                            onRemove: { Task { await offlineManager.removeTrack(trackID: track.id) } }
                        )
                        .onAppear {
                            if index == 0 || index == tracks.count - 1 {
                                boundaryHapticTrigger += 1
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(playlist.name)
        .sensoryFeedback(.selection, trigger: hapticTrigger)
        .sensoryFeedback(.impact(weight: .light), trigger: boundaryHapticTrigger)
        .task(id: refreshNonce) {
            isLoading = true
            errorMessage = nil
            defer { isLoading = false }
            do {
                let loaded = try await catalog.fetchPlaylistTracks(playlist)
                guard !Task.isCancelled else { return }
                tracks = loaded
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - Deep-Link Playlist By ID Detail View

struct WatchPlaylistByIDDetailView: View {
    @EnvironmentObject private var coordinator: WatchPlaybackCoordinator
    @EnvironmentObject private var catalog: WatchMusicCatalogService
    @EnvironmentObject private var offlineManager: WatchOfflineManager
    @EnvironmentObject private var router: WatchNavigationRouter
    @ObservedObject private var downloader = WatchOfflineDownloadCoordinator.shared

    let playlistID: Int

    @State private var tracks: [Track] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        List {
            if !tracks.isEmpty {
                Button {
                    coordinator.play(tracks, startingAt: 0, source: .playlist(playlistID))
                    router.openNowPlaying(subPage: .controls)
                } label: {
                    Label("播放全部 (\(tracks.count))", systemImage: "play.fill")
                        .foregroundStyle(.orange)
                }

                Button {
                    Task { await downloader.downloadPlaylist(tracks, playlistID: playlistID) }
                } label: {
                    Label("下载到手表", systemImage: "arrow.down.circle.fill")
                        .foregroundStyle(.teal)
                }
            }

            if isLoading {
                ProgressView().frame(maxWidth: .infinity)
            } else if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                    Button {
                        coordinator.play(tracks, startingAt: index, source: .playlist(playlistID))
                        router.openNowPlaying(subPage: .controls)
                    } label: {
                        WatchTrackRowView(
                            track: track,
                            isCurrent: coordinator.currentTrack?.id == track.id,
                            showsProvider: true,
                            isOffline: offlineManager.isOffline(track),
                            downloadProgress: offlineManager.activeDownloads[track.id]
                        )
                    }
                    .watchTrackOfflineActions(
                        track: track,
                        playlistID: playlistID,
                        isOffline: offlineManager.isOffline(track),
                        onDownload: { Task { await downloader.downloadTrack(track, playlistID: playlistID) } },
                        onRemove: { Task { await offlineManager.removeTrack(trackID: track.id) } }
                    )
                }
            }
        }
        .navigationTitle("歌单")
        .task(id: playlistID) {
            isLoading = true
            errorMessage = nil
            defer { isLoading = false }
            do {
                tracks = try await catalog.fetchPlaylistTracks(playlistID: playlistID)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
