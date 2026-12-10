import ComusicMusicKit
import SwiftUI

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
    @State private var discoverPath: [WatchProviderPlaylist] = []

    private enum QuickActionKind: Equatable {
        case fm
        case daily
        case offline
    }

    private var accountSignature: String {
        accountStore.accounts.map { "\($0.provider.rawValue):\($0.userID)" }.sorted().joined(separator: ",")
    }

    var body: some View {
        NavigationStack(path: $discoverPath) {
            List {
                quickActionsSection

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
                    pinnedPlaylistsSection
                }

                recentHistorySection
            }
            .navigationTitle("发现")
            .navigationDestination(for: WatchProviderPlaylist.self) { playlist in
                WatchPlaylistDetailView(playlist: playlist)
            }
            .sensoryFeedback(.selection, trigger: hapticTrigger)
            .sensoryFeedback(.impact(weight: .light), trigger: boundaryHapticTrigger)
            .task(id: "\(accountSignature)|\(catalog.pinnedPlaylistIDs.count)") {
                await reloadDiscoverContent()
            }
        }
    }

    // MARK: - Quick Action Capsules

    private var quickActionsSection: some View {
        Section {
            VStack(spacing: 8) {
                quickActionCapsule(
                    title: "私人漫游",
                    subtitle: "随心电台",
                    systemImage: "dot.radiowaves.left.and.right",
                    colors: [Color.orange, Color(red: 0.88, green: 0.30, blue: 0.14)],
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

                quickActionCapsule(
                    title: "每日推荐",
                    subtitle: "全平台聚合精选",
                    systemImage: "sparkles",
                    colors: [Color(red: 0.96, green: 0.62, blue: 0.10), Color(red: 0.85, green: 0.38, blue: 0.08)],
                    isLoading: busyQuickAction == .daily,
                    accessibilityHint: "轻点播放聚合自全部已登录平台的每日推荐"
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

                quickActionCapsule(
                    title: "离线曲库",
                    subtitle: offlineManager.items.isEmpty
                        ? "管理手表离线歌曲"
                        : "已缓存 \(offlineManager.items.count) 首 · 一键播放",
                    systemImage: "arrow.down.circle.fill",
                    colors: [Color.teal, Color(red: 0.08, green: 0.45, blue: 0.56)],
                    isLoading: busyQuickAction == .offline,
                    accessibilityHint: offlineManager.items.isEmpty
                        ? "轻点前往离线曲库管理"
                        : "轻点立即播放手表离线曲库"
                ) {
                    hapticTrigger += 1
                    quickActionError = nil
                    if offlineManager.items.isEmpty {
                        router.openOfflineLibrary()
                    } else {
                        coordinator.playOfflineLibrary()
                        router.openNowPlaying(subPage: .controls)
                    }
                }
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .listRowBackground(Color.clear)
        }
    }

    private func quickActionCapsule(
        title: String,
        subtitle: String,
        systemImage: String,
        colors: [Color],
        isLoading: Bool,
        accessibilityHint: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.22))
                        .frame(width: 34, height: 34)
                    if isLoading {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: systemImage)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.86))
                        .lineLimit(1)
                }

                Spacer(minLength: 2)

                Image(systemName: "play.fill")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(
                    colors: colors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: Capsule(style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .disabled(busyQuickAction != nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title)，\(subtitle)")
        .accessibilityHint(accessibilityHint)
    }

    // MARK: - Cloud Checkpoint

    private func checkpointSection(_ checkpoint: WatchPlaybackCheckpoint) -> some View {
        Section("继续上次播放") {
            Button {
                hapticTrigger += 1
                coordinator.applyRestoredCheckpoint(checkpoint, autoplay: true)
                router.openNowPlaying(subPage: .controls)
            } label: {
                HStack(spacing: 8) {
                    WatchArtworkView(urlString: checkpoint.currentTrack.album.picUrl, size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(checkpoint.currentTrack.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text("来自 \(checkpoint.sourceDeviceName) · \(WatchFormatters.timestamp(checkpoint.progress))")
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

    // MARK: - Pinned Playlists

    private var pinnedPlaylistsSection: some View {
        Section("置顶歌单") {
            ForEach(pinnedPlaylists) { playlist in
                NavigationLink(value: playlist) {
                    HStack(spacing: 8) {
                        if playlist.isLikedSongsList {
                            Image(systemName: "heart.fill")
                                .font(.footnote)
                                .foregroundStyle(.orange)
                                .frame(width: 32, height: 32)
                                .background(Color.orange.opacity(0.16), in: .rect(cornerRadius: 7))
                                .accessibilityHidden(true)
                        } else {
                            WatchArtworkView(urlString: playlist.coverURL, size: 32)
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
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("置顶歌单 \(playlist.name)，\(playlist.provider.name)，共 \(playlist.trackCount) 首")
                .accessibilityHint("轻点查看歌单详情")
            }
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
                VStack(alignment: .leading, spacing: 4) {
                    Text(accountStore.accounts.isEmpty ? "请先在 iPhone 同步音乐账号" : "暂无最近播放记录")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if accountStore.accounts.isEmpty {
                        Button("查看账号状态") {
                            router.openAccounts()
                        }
                        .font(.footnote)
                        .foregroundStyle(.orange)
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
                pinnedPlaylists = library.pinnedPlaylists
            } else {
                // Show liked playlists as helpful quick pins before the user pins custom playlists.
                pinnedPlaylists = Array(library.likedPlaylists.prefix(3))
            }
        } else {
            pinnedPlaylists = []
        }
    }
}
