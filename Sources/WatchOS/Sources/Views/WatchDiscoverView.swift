import ComusicMusicKit
import SwiftUI

/// Apple Music watchOS 10+ "现在就听" (Listen Now / Home) screen.
/// Pushed onto the root `NavigationStack` on launch so the native top-left `<` button returns to "资料库".
struct WatchDiscoverView: View {
    @EnvironmentObject private var coordinator: WatchPlaybackCoordinator
    @EnvironmentObject private var catalog: WatchMusicCatalogService
    @EnvironmentObject private var offlineManager: WatchOfflineManager
    @EnvironmentObject private var accountStore: WatchAccountStore
    @EnvironmentObject private var router: WatchNavigationRouter
    @ObservedObject private var downloader = WatchOfflineDownloadCoordinator.shared

    @State private var pinnedPlaylists: [WatchProviderPlaylist] = []
    @State private var recentRecords: [RecentSongPlayRecord] = []
    @State private var isLoadingContent = false
    @State private var busyQuickAction: QuickActionKind?
    @State private var quickActionError: String?
    @State private var hapticTrigger = 0
    @State private var boundaryHapticTrigger = 0

    private enum QuickActionKind: Equatable {
        case fm
        case daily
    }

    private var accountSignature: String {
        accountStore.accounts.map { "\($0.provider.rawValue):\($0.userID)" }.sorted().joined(separator: ",")
    }

    private let twoColumnGrid = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        List {
            heroMixSection

            if let checkpoint = coordinator.restorableCheckpoint, coordinator.currentTrack == nil {
                checkpointSection(checkpoint)
            }

            if let quickActionError {
                Text(quickActionError)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            }

            if !pinnedPlaylists.isEmpty {
                pinnedPlaylistsGridSection
            }

            recentHistorySection
        }
        .navigationTitle("现在就听")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                WatchNowPlayingToolbarButton()
            }
        }
        .sensoryFeedback(.selection, trigger: hapticTrigger)
        .sensoryFeedback(.impact(weight: .light), trigger: boundaryHapticTrigger)
        .task(id: "\(accountSignature)|\(catalog.pinnedPlaylistIDs.count)") {
            await reloadDiscoverContent()
        }
    }

    // MARK: - Apple Music Cover Cards (2-Column Mixes + Compact Offline Row)

    private var heroMixSection: some View {
        Section {
            LazyVGrid(columns: twoColumnGrid, spacing: 8) {
                mixSquareCard(
                    title: "私人漫游",
                    subtitle: "电台",
                    systemImage: "dot.radiowaves.left.and.right",
                    colors: [
                        WatchAppleMusicTheme.accent,
                        Color(red: 0.62, green: 0.08, blue: 0.22)
                    ],
                    isLoading: busyQuickAction == .fm,
                    accessibilityHint: "轻点开始播放私人漫游电台"
                ) {
                    runQuickAction(.fm) {
                        await coordinator.playPersonalFM()
                        if coordinator.currentTrack != nil {
                            router.openNowPlaying(subPage: .controls)
                        } else if let error = coordinator.errorMessage {
                            quickActionError = error
                        }
                    }
                }

                mixSquareCard(
                    title: "每日推荐",
                    subtitle: "为你精选",
                    systemImage: "sparkles",
                    colors: [
                        Color(red: 0.85, green: 0.19, blue: 0.48),
                        Color(red: 0.34, green: 0.14, blue: 0.56)
                    ],
                    isLoading: busyQuickAction == .daily,
                    accessibilityHint: "轻点播放聚合每日推荐"
                ) {
                    runQuickAction(.daily) {
                        await coordinator.playDailyRecommendations()
                        if coordinator.currentTrack != nil {
                            router.openNowPlaying(subPage: .controls)
                        } else if let error = coordinator.errorMessage {
                            quickActionError = error
                        }
                    }
                }
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .listRowBackground(Color.clear)

            // Sleek Apple Music style Downloaded / Offline quick row
            Button {
                hapticTrigger += 1
                quickActionError = nil
                if offlineManager.items.isEmpty {
                    router.openOfflineLibrary()
                } else {
                    coordinator.playOfflineLibrary()
                    router.openNowPlaying(subPage: .controls)
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(WatchAppleMusicTheme.accent)
                        .frame(width: 28, height: 28)
                        .background(WatchAppleMusicTheme.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                    VStack(alignment: .leading, spacing: 1) {
                        Text("已下载音乐")
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        Text(offlineManager.items.isEmpty ? "管理离线歌曲" : "\(offlineManager.items.count) 首 · 点击播放")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 2)

                    if !offlineManager.items.isEmpty {
                        Image(systemName: "play.fill")
                            .font(.caption2)
                            .foregroundStyle(WatchAppleMusicTheme.accent)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(offlineManager.items.isEmpty ? "已下载音乐，暂无离线歌曲" : "已下载音乐，\(offlineManager.items.count) 首，轻点播放")
        }
    }

    private func mixSquareCard(
        title: String,
        subtitle: String,
        systemImage: String,
        colors: [Color],
        isLoading: Bool,
        accessibilityHint: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                LinearGradient(
                    colors: colors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Subtle centered Apple Music artwork emblem
                VStack {
                    HStack {
                        Spacer()
                        if isLoading {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: systemImage)
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.88))
                        }
                    }
                    Spacer()
                }
                .padding(8)

                // Bottom scrim for crisp white typography
                LinearGradient(
                    colors: [.clear, Color.black.opacity(0.45)],
                    startPoint: .center,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 7)
            }
            .aspectRatio(1.05, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: WatchAppleMusicTheme.cardCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(busyQuickAction != nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title)，\(subtitle)")
        .accessibilityHint(accessibilityHint)
    }

    // MARK: - Cloud Checkpoint

    private func checkpointSection(_ checkpoint: WatchPlaybackCheckpoint) -> some View {
        Section("继续播放") {
            Button {
                hapticTrigger += 1
                coordinator.applyRestoredCheckpoint(checkpoint, autoplay: true)
                router.openNowPlaying(subPage: .controls)
            } label: {
                HStack(spacing: 9) {
                    WatchArtworkView(urlString: checkpoint.currentTrack.album.picUrl, size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(checkpoint.currentTrack.name)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        Text("\(checkpoint.sourceDeviceName) · \(WatchFormatters.timestamp(checkpoint.progress))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("继续播放 \(checkpoint.currentTrack.name)，来自 \(checkpoint.sourceDeviceName)")
            .accessibilityHint("轻点从上次进度恢复播放")
        }
    }

    // MARK: - Pinned Playlists (Apple Music 2-Column Artwork Grid)

    private var pinnedPlaylistsGridSection: some View {
        Section("置顶与常听") {
            LazyVGrid(columns: twoColumnGrid, spacing: 10) {
                ForEach(pinnedPlaylists) { playlist in
                    NavigationLink(value: WatchLibraryDestination.playlist(playlist)) {
                        VStack(alignment: .leading, spacing: 4) {
                            GeometryReader { geo in
                                if playlist.isLikedSongsList {
                                    ZStack {
                                        LinearGradient(
                                            colors: [
                                                WatchAppleMusicTheme.accent,
                                                Color(red: 0.72, green: 0.10, blue: 0.28)
                                            ],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                        Image(systemName: "heart.fill")
                                            .font(.system(size: geo.size.width * 0.36, weight: .semibold))
                                            .foregroundStyle(.white)
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                } else {
                                    WatchArtworkView(
                                        urlString: playlist.coverURL,
                                        size: geo.size.width,
                                        cornerRadiusRatio: 0.14
                                    )
                                }
                            }
                            .aspectRatio(1, contentMode: .fit)

                            Text(playlist.name)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("歌单 \(playlist.name)，\(playlist.provider.name)，共 \(playlist.trackCount) 首")
                    .accessibilityHint("轻点查看歌单详情")
                }
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .listRowBackground(Color.clear)
        }
    }

    // MARK: - Recent History

    private var recentHistorySection: some View {
        Section("最近播放") {
            if isLoadingContent && recentRecords.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("正在载入最近播放")
            } else if recentRecords.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(accountStore.accounts.isEmpty ? "请先在 iPhone 同步音乐账号" : "暂无最近播放记录")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if accountStore.accounts.isEmpty {
                        Button("账号与同步") {
                            router.openAccounts()
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(WatchAppleMusicTheme.accent)
                    }
                }
            } else {
                let tracks = recentRecords.map(\.song)
                ForEach(Array(recentRecords.enumerated()), id: \.element.id) { index, record in
                    let track = record.song
                    Button {
                        hapticTrigger += 1
                        coordinator.play(tracks, startingAt: index, source: .none)
                        router.openNowPlaying(subPage: .controls)
                    } label: {
                        WatchTrackRowView(
                            track: track,
                            isCurrent: coordinator.currentTrack?.id == track.id,
                            showsProvider: accountStore.signedInProviders.count > 1,
                            isOffline: offlineManager.isOffline(track),
                            downloadProgress: offlineManager.activeDownloads[track.id]
                        )
                    }
                    .watchTrackOfflineActions(
                        track: track,
                        isOffline: offlineManager.isOffline(track),
                        onDownload: { Task { await downloader.downloadTrack(track) } },
                        onRemove: { Task { await offlineManager.removeTrack(trackID: track.id) } }
                    )
                    .onAppear {
                        if index == 0 || index == recentRecords.count - 1 {
                            boundaryHapticTrigger += 1
                        }
                    }
                }
            }
        }
    }

    // MARK: - Actions & Loading

    private func runQuickAction(_ kind: QuickActionKind, operation: @escaping () async -> Void) {
        hapticTrigger += 1
        quickActionError = nil
        busyQuickAction = kind
        Task {
            defer { busyQuickAction = nil }
            await operation()
        }
    }

    private func reloadDiscoverContent() async {
        isLoadingContent = true
        defer { isLoadingContent = false }

        async let historyTask = catalog.fetchRecentHistory(limit: 20)
        async let playlistsTask = try? catalog.fetchPinnedAndLibraryPlaylists()

        let (history, library) = await (historyTask, playlistsTask)
        guard !Task.isCancelled else { return }

        recentRecords = history
        if let library {
            if !library.pinnedPlaylists.isEmpty {
                pinnedPlaylists = Array(library.pinnedPlaylists.prefix(4))
            } else {
                pinnedPlaylists = Array(library.likedPlaylists.prefix(2))
            }
        } else {
            pinnedPlaylists = []
        }
    }
}
