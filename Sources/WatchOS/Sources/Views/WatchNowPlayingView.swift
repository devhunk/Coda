import ComusicMusicKit
import SwiftUI
import WatchKit

struct WatchNowPlayingView: View {
    @EnvironmentObject private var coordinator: WatchPlaybackCoordinator
    @EnvironmentObject private var router: WatchNavigationRouter

    var body: some View {
        NavigationStack {
            TabView(selection: $router.nowPlayingSubPage) {
                WatchNowPlayingControlsPage()
                    .tag(WatchNowPlayingSubPage.controls)

                WatchLyricsPageView()
                    .tag(WatchNowPlayingSubPage.lyrics)

                WatchQueueOutputView()
                    .tag(WatchNowPlayingSubPage.queueOutput)
            }
            .tabViewStyle(.verticalPage)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        router.dismissNowPlaying()
                    } label: {
                        Image(systemName: "chevron.backward")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .accessibilityLabel("返回")
                    .accessibilityHint("轻点返回浏览页面")
                }
            }
        }
    }
}

// MARK: - Sub-Page 1: Apple Music Now Playing Controls

private struct WatchNowPlayingControlsPage: View {
    @EnvironmentObject private var coordinator: WatchPlaybackCoordinator
    @EnvironmentObject private var offlineManager: WatchOfflineManager
    @EnvironmentObject private var router: WatchNavigationRouter
    @ObservedObject private var downloader = WatchOfflineDownloadCoordinator.shared
    @StateObject private var audioRouteMonitor = WatchAudioOutputRouteMonitor()
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    @State private var skipHapticTrigger = 0
    @State private var playPauseHapticTrigger = 0
    @State private var actionHapticTrigger = 0
    @State private var isLoadingQuickStart = false
    @State private var showMoreSheet = false

    private var shouldFocusVolumeCrown: Bool {
        router.isShowingNowPlaying && router.nowPlayingSubPage == .controls && !isLuminanceReduced
    }

    private var volumeOrigin: WKInterfaceVolumeControl.Origin {
        coordinator.route == .remoteIPhone ? .companion : .local
    }

    private var progressFraction: Double {
        guard coordinator.duration > 0 else { return 0 }
        return min(max(coordinator.elapsed / coordinator.duration, 0), 1)
    }

    private var shouldShowIPhoneBanner: Bool {
        coordinator.isIPhoneActivelyPlaying && coordinator.route == .local && !isLuminanceReduced
    }

    var body: some View {
        ZStack {
            WatchNowPlayingBackdrop(
                artworkURL: coordinator.currentTrack?.album.picUrl,
                cgImage: coordinator.artworkImage,
                artworkRGB: coordinator.artworkRGB,
                isPlaying: coordinator.isPlaying
            )

            if let track = coordinator.currentTrack {
                activePlayerContent(track: track)
            } else {
                emptyPlayerContent
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .sensoryFeedback(.impact(weight: .medium), trigger: skipHapticTrigger)
        .sensoryFeedback(.selection, trigger: playPauseHapticTrigger)
        .sensoryFeedback(.success, trigger: actionHapticTrigger)
        .sheet(isPresented: $showMoreSheet) {
            if let track = coordinator.currentTrack {
                moreOptionsSheet(track: track)
            }
        }
    }

    // MARK: - Active Track Layout (Apple Music watchOS 10+)

    private var isShowingTopBanner: Bool {
        if coordinator.isHandingOff, coordinator.handoffMessage != nil {
            return true
        }
        return shouldShowIPhoneBanner && coordinator.iPhoneRemoteTrackSummary != nil
    }

    private func activePlayerContent(track: Track) -> some View {
        GeometryReader { geo in
            let spacing: CGFloat = 2
            let showsBanner = isShowingTopBanner
            let bannerHeight: CGFloat = showsBanner ? 24 : 0
            // Title block (33) + status line (12) + transport row (42) + corner bar (28)
            // + inter-item spacing + bottom breathing room. The artwork gets whatever
            // height remains, so the corner bar can never be pushed off screen.
            let fixedHeight = bannerHeight + 33 + 12 + 42 + 28
                + spacing * CGFloat(showsBanner ? 7 : 6) + 2
            let artworkSize = min(max(geo.size.height - fixedHeight, 32), 84)

            VStack(spacing: spacing) {
                if coordinator.isHandingOff, let handoffMessage = coordinator.handoffMessage {
                    handoffStatusPill(handoffMessage)
                        .frame(height: bannerHeight)
                } else if shouldShowIPhoneBanner, let summary = coordinator.iPhoneRemoteTrackSummary {
                    iPhoneActiveBanner(summary: summary)
                        .frame(height: bannerHeight)
                }

                Spacer(minLength: 0)

                WatchArtworkView(
                    urlString: track.album.picUrl,
                    cgImage: coordinator.artworkImage,
                    size: artworkSize,
                    cornerRadiusRatio: 0.16
                )
                .shadow(color: .black.opacity(isLuminanceReduced ? 0 : 0.42), radius: 10, y: 4)

                VStack(spacing: 1) {
                    Text(track.name)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Text(track.artistNames)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 10)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("当前播放 \(track.name)，歌手 \(track.artistNames)")

                if let errorMessage = coordinator.errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(WatchAppleMusicTheme.accent)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                } else {
                    minimalProgressBar
                }

                transportRow

                Spacer(minLength: 0)

                bottomCornerBar
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 6)
            .padding(.bottom, 2)
        }
    }

    // MARK: - Thin Apple Music Progress Bar

    private var minimalProgressBar: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.22))
                Capsule()
                    .fill(Color.white.opacity(0.92))
                    .frame(width: max(2, proxy.size.width * progressFraction))
            }
        }
        .frame(height: 3)
        .padding(.horizontal, 14)
        .padding(.vertical, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("播放进度")
        .accessibilityValue("已播放 \(WatchFormatters.timestamp(coordinator.elapsed))，总时长 \(WatchFormatters.timestamp(coordinator.duration))")
    }

    // MARK: - Center 3-Button Transport Controls

    private var transportRow: some View {
        HStack(spacing: 14) {
            Button {
                skipHapticTrigger += 1
                coordinator.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(coordinator.canGoBack ? .white : .white.opacity(0.32))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .disabled(!coordinator.canGoBack)
            .accessibilityLabel("上一首")
            .accessibilityHint("轻点切回上一首或重播当前歌曲")

            Button {
                playPauseHapticTrigger += 1
                coordinator.togglePlayback()
            } label: {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.22))
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                        )

                    if coordinator.isBuffering {
                        ProgressView()
                            .tint(.white)
                            .accessibilityHidden(true)
                    } else {
                        Image(systemName: coordinator.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.white)
                            .offset(x: coordinator.isPlaying ? 0 : 1.5)
                    }
                }
                .frame(width: 42, height: 42)
            }
            .buttonStyle(.plain)
            .watchPrimaryHandGesture()
            .accessibilityLabel(coordinator.isPlaying ? "暂停" : "播放")
            .accessibilityValue(coordinator.isBuffering ? "正在缓冲" : (coordinator.isPlaying ? "正在播放" : "已暂停"))
            .accessibilityHint("轻点或双指互点两下切换播放状态")

            Button {
                skipHapticTrigger += 1
                coordinator.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(coordinator.canAdvance ? .white : .white.opacity(0.32))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .disabled(!coordinator.canAdvance)
            .accessibilityLabel("下一首")
            .accessibilityHint("轻点切换下一首歌曲")
        }
    }

    // MARK: - Bottom Corner Bar (AirPlay / Crown Volume / More)

    private var bottomCornerBar: some View {
        HStack {
            Button {
                playPauseHapticTrigger += 1
                if coordinator.route == .remoteIPhone {
                    router.nowPlayingSubPage = .queueOutput
                } else {
                    Task { await audioRouteMonitor.presentSystemRoutePicker() }
                }
            } label: {
                let isRemote = coordinator.route == .remoteIPhone
                Image(systemName: isRemote ? "iphone" : audioRouteMonitor.currentOutputSymbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(
                        isRemote
                            ? WatchAppleMusicTheme.accent
                            : (audioRouteMonitor.isExternalOutputConnected ? Color.white : Color.white.opacity(0.85))
                    )
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(0.16), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(coordinator.route == .remoteIPhone ? "正在控制 iPhone" : "音频输出：\(audioRouteMonitor.currentOutputName)")
            .accessibilityHint("轻点切换音频输出设备")

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                if coordinator.route == .remoteIPhone {
                    Text("iPhone")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(WatchAppleMusicTheme.accent)
                } else if coordinator.isCurrentTrackOffline {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.65))
                }

                WatchSystemVolumeControl(
                    origin: volumeOrigin,
                    tintColor: WatchAppleMusicTheme.accentUI,
                    isFocused: shouldFocusVolumeCrown
                )
                .id(volumeOrigin)
                .frame(width: 22, height: 18)
                .accessibilityLabel("系统音量")
                .accessibilityHint("旋转数码表冠调节音量")
            }

            Spacer(minLength: 4)

            Button {
                playPauseHapticTrigger += 1
                showMoreSheet = true
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(0.16), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("更多选项")
            .accessibilityHint("收藏、歌词、待播清单与设备接力")
        }
        .padding(.horizontal, 4)
    }

    // MARK: - Subtle iPhone Handoff Pill

    private func iPhoneActiveBanner(summary: WatchRemoteTrackSummary) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "iphone.radiowaves.left.and.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(WatchAppleMusicTheme.accent)
                .accessibilityHidden(true)

            Text(summary.title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.88))
                .lineLimit(1)

            Spacer(minLength: 2)

            Button("控制") {
                playPauseHapticTrigger += 1
                coordinator.switchRoute(to: .remoteIPhone)
            }
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.white.opacity(0.18), in: Capsule())
            .buttonStyle(.plain)

            Button("接力") {
                playPauseHapticTrigger += 1
                Task { await coordinator.handoffToWatch() }
            }
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(WatchAppleMusicTheme.accent, in: Capsule())
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.horizontal, 4)
    }

    private func handoffStatusPill(_ message: String) -> some View {
        HStack(spacing: 6) {
            ProgressView()
                .scaleEffect(0.7)
            Text(message)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(WatchAppleMusicTheme.accent.opacity(0.32), in: Capsule())
        .accessibilityElement(children: .combine)
    }

    // MARK: - More Options Sheet (Apple Music Ellipsis Sheet)

    private func moreOptionsSheet(track: Track) -> some View {
        List {
            Section {
                HStack(spacing: 8) {
                    WatchArtworkView(urlString: track.album.picUrl, cgImage: coordinator.artworkImage, size: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(track.artistNames)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .listRowBackground(Color.clear)
            }

            Section {
                Button {
                    actionHapticTrigger += 1
                    coordinator.toggleFavorite()
                    showMoreSheet = false
                } label: {
                    Label(
                        coordinator.isFavorite ? "取消喜爱" : "喜爱歌曲",
                        systemImage: coordinator.isFavorite ? "heart.fill" : "heart"
                    )
                    .foregroundStyle(coordinator.isFavorite ? WatchAppleMusicTheme.accent : .primary)
                }

                Button {
                    showMoreSheet = false
                    router.nowPlayingSubPage = .lyrics
                } label: {
                    Label("实时歌词", systemImage: "quote.bubble")
                }

                Button {
                    showMoreSheet = false
                    router.nowPlayingSubPage = .queueOutput
                } label: {
                    Label("待播清单与设备", systemImage: "list.bullet")
                }

                if offlineManager.isOffline(track) {
                    Button(role: .destructive) {
                        showMoreSheet = false
                        Task { await offlineManager.removeTrack(trackID: track.id) }
                    } label: {
                        Label("移除离线下载", systemImage: "trash")
                    }
                } else {
                    Button {
                        showMoreSheet = false
                        Task { await downloader.downloadTrack(track) }
                    } label: {
                        Label("下载到手表", systemImage: "arrow.down.circle")
                    }
                }
            }

            Section("播放控制") {
                Button {
                    playPauseHapticTrigger += 1
                    coordinator.toggleShuffle()
                } label: {
                    HStack {
                        Label("随机播放", systemImage: "shuffle")
                        Spacer()
                        Text(coordinator.isShuffleEnabled ? "开" : "关")
                            .font(.caption2)
                            .foregroundStyle(coordinator.isShuffleEnabled ? WatchAppleMusicTheme.accent : .secondary)
                    }
                }

                Button {
                    playPauseHapticTrigger += 1
                    coordinator.cycleRepeatMode()
                } label: {
                    HStack {
                        Label("循环模式", systemImage: coordinator.repeatMode == .one ? "repeat.1" : "repeat")
                        Spacer()
                        Text(repeatModeText)
                            .font(.caption2)
                            .foregroundStyle(coordinator.repeatMode == .off ? .secondary : WatchAppleMusicTheme.accent)
                    }
                }

                if coordinator.route == .local {
                    Button {
                        showMoreSheet = false
                        Task { await coordinator.handoffToIPhone() }
                    } label: {
                        Label("接力到 iPhone", systemImage: "iphone.and.arrow.forward")
                    }
                } else {
                    Button {
                        showMoreSheet = false
                        Task { await coordinator.handoffToWatch() }
                    } label: {
                        Label("接力到手表", systemImage: "applewatch.and.arrow.forward")
                    }
                }
            }
        }
        .navigationTitle("选项")
    }

    private var repeatModeText: String {
        switch coordinator.repeatMode {
        case .off: return "关闭"
        case .all: return "列表"
        case .one: return "单曲"
        }
    }

    // MARK: - Empty Now Playing State

    private var emptyPlayerContent: some View {
        VStack(spacing: 10) {
            HStack {
                Spacer()
                WatchSystemVolumeControl(
                    origin: volumeOrigin,
                    tintColor: WatchAppleMusicTheme.accentUI,
                    isFocused: shouldFocusVolumeCrown
                )
                .id(volumeOrigin)
                .frame(width: 22, height: 18)
                .accessibilityLabel("系统音量")
            }

            Spacer(minLength: 0)

            if coordinator.isIPhoneActivelyPlaying, let summary = coordinator.iPhoneRemoteTrackSummary {
                VStack(spacing: 6) {
                    Label("iPhone 正在播放", systemImage: "iphone.radiowaves.left.and.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(WatchAppleMusicTheme.accent)
                    Text(summary.title)
                        .font(.headline)
                        .lineLimit(1)
                    Text(summary.artist)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Button("控制") {
                            playPauseHapticTrigger += 1
                            coordinator.switchRoute(to: .remoteIPhone)
                        }
                        .font(.caption2.weight(.semibold))
                        .buttonStyle(.bordered)

                        Button("接力") {
                            playPauseHapticTrigger += 1
                            Task { await coordinator.handoffToWatch() }
                        }
                        .font(.caption2.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .tint(WatchAppleMusicTheme.accent)
                    }
                }
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(0.10))
                        .frame(width: 56, height: 56)
                    Image(systemName: "music.note")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(WatchAppleMusicTheme.accent)
                }
                .accessibilityHidden(true)

                Text("未在播放")
                    .font(.headline)

                HStack(spacing: 8) {
                    Button {
                        startQuickPlayback { await coordinator.playPersonalFM() }
                    } label: {
                        Label("漫游", systemImage: "dot.radiowaves.left.and.right")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(WatchAppleMusicTheme.accent)
                    .disabled(isLoadingQuickStart)

                    Button {
                        if offlineManager.items.isEmpty {
                            startQuickPlayback { await coordinator.playDailyRecommendations() }
                        } else {
                            playPauseHapticTrigger += 1
                            coordinator.playOfflineLibrary()
                        }
                    } label: {
                        Label(
                            offlineManager.items.isEmpty ? "日推" : "已下载",
                            systemImage: offlineManager.items.isEmpty ? "sparkles" : "arrow.down.circle.fill"
                        )
                        .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .disabled(isLoadingQuickStart)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
    }

    private func startQuickPlayback(_ action: @escaping () async -> Void) {
        playPauseHapticTrigger += 1
        isLoadingQuickStart = true
        Task {
            defer { isLoadingQuickStart = false }
            await action()
        }
    }
}
