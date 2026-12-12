import ComusicMusicKit
import SwiftUI
import WatchKit

struct WatchNowPlayingView: View {
    @EnvironmentObject private var router: WatchNavigationRouter
    @State private var showMoreSheet = false

    private var showsControls: Bool {
        router.nowPlayingSubPage == .controls
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $router.nowPlayingSubPage) {
                WatchNowPlayingControlsPage(showMoreSheet: $showMoreSheet)
                    .tint(WatchTheme.accent)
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
                        Image(systemName: showsControls ? "xmark" : "chevron.backward")
                            .font(.system(size: showsControls ? 16 : 13, weight: .bold))
                            .foregroundStyle(WatchTheme.primaryText)
                    }
                    .accessibilityLabel(showsControls ? "关闭正在播放" : "返回")
                    .accessibilityHint("轻点返回浏览页面")
                }

                if showsControls {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showMoreSheet = true
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 16, weight: .heavy))
                                .foregroundStyle(WatchTheme.primaryText)
                        }
                        .accessibilityLabel("更多选项")
                    }
                }
            }
        }
        .tint(showsControls ? .white.opacity(0.18) : WatchTheme.accent)
        .sensoryFeedback(.selection, trigger: showMoreSheet) { _, isShowing in isShowing }
    }
}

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
    @Binding var showMoreSheet: Bool

    private var shouldFocusVolumeCrown: Bool {
        router.isShowingNowPlaying && router.nowPlayingSubPage == .controls
            && !showMoreSheet && !isLuminanceReduced
    }

    private var volumeOrigin: WKInterfaceVolumeControl.Origin {
        coordinator.route == .remoteIPhone ? .companion : .local
    }

    private var iPhoneBanner: WatchRemoteTrackSummary? {
        guard coordinator.isIPhoneActivelyPlaying, coordinator.route == .local, !isLuminanceReduced else {
            return nil
        }
        return coordinator.iPhoneRemoteTrackSummary
    }

    private var showsStatus: Bool {
        (coordinator.isHandingOff && coordinator.handoffMessage != nil)
            || coordinator.errorMessage != nil || iPhoneBanner != nil
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = WatchPlayerLayout(size: geometry.size)
            ZStack {
                if let track = coordinator.currentTrack {
                    activePlayerContent(track: track, layout: layout)
                } else {
                    emptyPlayerContent
                        .padding(.top, layout.statusY)
                }

                volumeControl
                    .position(x: layout.volumeX, y: layout.volumeY(hasStatus: showsStatus))
            }
            .frame(width: layout.width, height: layout.height)
        }
        .background {
            WatchNowPlayingBackdrop(
                artworkURL: coordinator.currentTrack?.album.picUrl,
                cgImage: coordinator.artworkImage,
                artworkRGB: coordinator.artworkRGB
            )
        }
        .ignoresSafeArea()
        .sensoryFeedback(.impact(weight: .medium), trigger: skipHapticTrigger)
        .sensoryFeedback(.selection, trigger: playPauseHapticTrigger)
        .sensoryFeedback(.success, trigger: actionHapticTrigger)
        .sheet(isPresented: $showMoreSheet) {
            moreOptionsSheet(track: coordinator.currentTrack)
        }
    }

    private var volumeControl: some View {
        WatchSystemVolumeControl(
            origin: volumeOrigin,
            tintColor: UIColor.white.withAlphaComponent(0.78),
            isFocused: shouldFocusVolumeCrown
        )
        .id(volumeOrigin)
        .frame(width: 22, height: 20)
        .scaleEffect(0.62)
        .accessibilityLabel("系统音量")
        .accessibilityHint("旋转数码表冠调节音量")
    }

    private func activePlayerContent(track: Track, layout: WatchPlayerLayout) -> some View {
        let artworkHeight = layout.artworkHeight(hasStatus: showsStatus)

        return ZStack {
            playbackStatus
                .frame(width: layout.width - 16)
                .position(x: layout.centerX, y: layout.statusY)

            WatchArtworkView(
                urlString: track.album.picUrl,
                cgImage: coordinator.artworkImage,
                width: layout.artworkWidth,
                height: artworkHeight,
                cornerRadiusRatio: 0.10
            )
            .shadow(color: .black.opacity(isLuminanceReduced ? 0 : 0.42), radius: 10, y: 4)
            .position(x: layout.centerX, y: layout.artworkBottom - artworkHeight / 2)

            VStack(spacing: 0) {
                Text(track.name)
                    .font(.system(size: 14 * layout.scale, weight: .heavy))
                    .foregroundStyle(WatchTheme.primaryText)

                Text(track.artistNames)
                    .font(.system(size: 14 * layout.scale, weight: .semibold))
                    .foregroundStyle(WatchTheme.secondaryText)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .multilineTextAlignment(.center)
            .frame(width: layout.width - 20)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("当前播放 \(track.name)，歌手 \(track.artistNames)")
            .position(x: layout.centerX, y: layout.metadataY)

            transportRow(layout)
        }
    }

    private func transportRow(_ layout: WatchPlayerLayout) -> some View {
        ZStack {
            Button {
                skipHapticTrigger += 1
                coordinator.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 22 * layout.scale, weight: .bold))
            }
            .buttonStyle(WatchPlayerControlStyle(diameter: layout.sideDiameter))
            .disabled(!coordinator.canGoBack)
            .accessibilityLabel("上一首")
            .accessibilityHint("轻点切回上一首或重播当前歌曲")
            .position(x: layout.edgeX, y: layout.transportY)

            Button {
                playPauseHapticTrigger += 1
                coordinator.togglePlayback()
            } label: {
                if coordinator.isBuffering {
                    ProgressView()
                        .tint(WatchTheme.primaryText)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: coordinator.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 26 * layout.scale, weight: .bold))
                        .offset(x: coordinator.isPlaying ? 0 : 1.5)
                }
            }
            .buttonStyle(WatchPlayerControlStyle(diameter: layout.playDiameter, prominent: true))
            .watchPrimaryHandGesture()
            .accessibilityLabel(coordinator.isPlaying ? "暂停" : "播放")
            .accessibilityValue(coordinator.isBuffering ? "正在缓冲" : (coordinator.isPlaying ? "正在播放" : "已暂停"))
            .accessibilityHint("轻点或双指互点两下切换播放状态")
            .position(x: layout.centerX, y: layout.transportY)

            Button {
                skipHapticTrigger += 1
                coordinator.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 22 * layout.scale, weight: .bold))
            }
            .buttonStyle(WatchPlayerControlStyle(diameter: layout.sideDiameter))
            .disabled(!coordinator.canAdvance)
            .accessibilityLabel("下一首")
            .accessibilityHint("轻点切换下一首歌曲")
            .position(x: layout.width - layout.edgeX, y: layout.transportY)
        }
    }

    @ViewBuilder
    private var playbackStatus: some View {
        if coordinator.isHandingOff, let message = coordinator.handoffMessage {
            handoffStatusPill(message)
        } else if let message = coordinator.errorMessage {
            Text(message)
                .font(.caption2.weight(.medium))
                .foregroundStyle(WatchTheme.primaryText)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.black.opacity(0.35), in: Capsule())
        } else if let iPhoneBanner {
            iPhoneActiveBanner(summary: iPhoneBanner)
        }
    }

    // MARK: - Playback Status

    private func iPhoneActiveBanner(summary: WatchRemoteTrackSummary) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "iphone.radiowaves.left.and.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(WatchTheme.accent)
                .accessibilityHidden(true)

            Text(summary.title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(WatchTheme.primaryText)
                .lineLimit(1)

            Spacer(minLength: 2)

            Button("控制") {
                playPauseHapticTrigger += 1
                coordinator.switchRoute(to: .remoteIPhone)
            }
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(WatchTheme.primaryText)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.white.opacity(0.18), in: Capsule())
            .buttonStyle(.plain)

            Button("接力") {
                playPauseHapticTrigger += 1
                Task { await coordinator.handoffToWatch() }
            }
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(WatchTheme.accentInk)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(WatchTheme.accent, in: Capsule())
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
        .background(WatchTheme.accent.opacity(0.32), in: Capsule())
        .accessibilityElement(children: .combine)
    }

    // MARK: - More Options

    private func moreOptionsSheet(track: Track?) -> some View {
        List {
            if let track {
                Section {
                    HStack(spacing: 8) {
                        WatchArtworkView(urlString: track.album.picUrl, cgImage: coordinator.artworkImage, size: 36)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(track.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(WatchTheme.primaryText)
                                .lineLimit(1)
                            Text(track.artistNames)
                                .font(.caption2)
                                .foregroundStyle(WatchTheme.secondaryText)
                                .lineLimit(1)
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            }

            Section {
                if track != nil {
                    Button {
                        actionHapticTrigger += 1
                        coordinator.toggleFavorite()
                        showMoreSheet = false
                    } label: {
                        Label(
                            coordinator.isFavorite ? "取消喜爱" : "喜爱歌曲",
                            systemImage: coordinator.isFavorite ? "heart.fill" : "heart"
                        )
                        .foregroundStyle(coordinator.isFavorite ? WatchTheme.accent : .primary)
                    }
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

                if let track {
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
            }

            Section("播放控制") {
                if coordinator.duration > 0 {
                    LabeledContent(
                        "播放进度",
                        value: "\(WatchFormatters.timestamp(coordinator.elapsed)) / \(WatchFormatters.timestamp(coordinator.duration))"
                    )
                    .font(.caption2)
                }

                Button {
                    showMoreSheet = false
                    if coordinator.route == .remoteIPhone {
                        router.nowPlayingSubPage = .queueOutput
                    } else {
                        Task { await audioRouteMonitor.presentSystemRoutePicker() }
                    }
                } label: {
                    Label(
                        coordinator.route == .remoteIPhone ? "iPhone 输出" : audioRouteMonitor.currentOutputName,
                        systemImage: coordinator.route == .remoteIPhone ? "iphone" : audioRouteMonitor.currentOutputSymbol
                    )
                }

                Button {
                    playPauseHapticTrigger += 1
                    coordinator.toggleShuffle()
                } label: {
                    HStack {
                        Label("随机播放", systemImage: "shuffle")
                        Spacer()
                        Text(coordinator.isShuffleEnabled ? "开" : "关")
                            .font(.caption2)
                            .foregroundStyle(coordinator.isShuffleEnabled ? WatchTheme.accent : .secondary)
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
                            .foregroundStyle(coordinator.repeatMode == .off ? .secondary : WatchTheme.accent)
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
        .scrollContentBackground(.hidden)
        .background(WatchTheme.libraryBackground.ignoresSafeArea())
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
            Spacer(minLength: 0)

            if coordinator.isIPhoneActivelyPlaying, let summary = coordinator.iPhoneRemoteTrackSummary {
                VStack(spacing: 6) {
                    Label("iPhone 正在播放", systemImage: "iphone.radiowaves.left.and.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(WatchTheme.accent)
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

                        Button {
                            playPauseHapticTrigger += 1
                            Task { await coordinator.handoffToWatch() }
                        } label: {
                            Text("接力")
                                .foregroundStyle(WatchTheme.accentInk)
                        }
                        .font(.caption2.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .tint(WatchTheme.accent)
                    }
                }
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(0.10))
                        .frame(width: 56, height: 56)
                    Image(systemName: "music.note")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(WatchTheme.accent)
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
                            .foregroundStyle(WatchTheme.accentInk)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(WatchTheme.accent)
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

/// Relative positions keep the transport inside the curved display edges
/// on the 40 mm watch as well as larger cases.
private struct WatchPlayerLayout {
    let size: CGSize

    var width: CGFloat { size.width }
    var height: CGFloat { size.height }
    var scale: CGFloat { min(width / 198, height / 242) }
    var centerX: CGFloat { width / 2 }
    var edgeX: CGFloat { max(24, width * 0.154) }

    var statusY: CGFloat { height * 0.254 }
    var artworkWidth: CGFloat { width * 0.632 }
    var artworkBottom: CGFloat { height * 0.57 }
    var volumeX: CGFloat { width - edgeX + 15 * scale }
    var metadataY: CGFloat { height * 0.681 }
    var transportY: CGFloat { height * 0.865 }

    var sideDiameter: CGFloat { 36 * scale }
    var playDiameter: CGFloat { 47 * scale }

    func artworkHeight(hasStatus: Bool) -> CGFloat {
        height * (hasStatus ? 0.245 : 0.322)
    }

    func volumeY(hasStatus: Bool) -> CGFloat {
        artworkBottom - artworkHeight(hasStatus: hasStatus) + 7 * scale
    }
}

private struct WatchPlayerControlStyle: ButtonStyle {
    let diameter: CGFloat
    var prominent = false

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(WatchTheme.primaryText.opacity(isEnabled ? 1 : 0.40))
            .frame(width: diameter, height: diameter)
            .background {
                Circle()
                    .fill(fillColor(isPressed: configuration.isPressed))
                    .overlay {
                        Circle().strokeBorder(
                            LinearGradient(
                                stops: [
                                    .init(color: .white.opacity(0.60), location: 0),
                                    .init(color: .black.opacity(0.30), location: 0.48),
                                    .init(color: .white.opacity(0.52), location: 1)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: prominent ? 2 : 0.8
                        )
                    }
            }
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .frame(width: max(44, diameter), height: max(44, diameter))
            .contentShape(Circle())
    }

    private func fillColor(isPressed: Bool) -> Color {
        if reduceTransparency || isLuminanceReduced {
            return .black.opacity(0.85)
        }
        return .white.opacity(isPressed ? 0.27 : (prominent ? 0.19 : 0.10))
    }
}
