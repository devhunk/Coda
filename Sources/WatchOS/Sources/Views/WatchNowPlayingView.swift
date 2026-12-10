import ComusicMusicKit
import SwiftUI
import WatchKit

struct WatchNowPlayingView: View {
    @EnvironmentObject private var coordinator: WatchPlaybackCoordinator
    @EnvironmentObject private var router: WatchNavigationRouter

    var body: some View {
        TabView(selection: $router.nowPlayingSubPage) {
            WatchNowPlayingControlsPage()
                .tag(WatchNowPlayingSubPage.controls)

            WatchLyricsPageView()
                .tag(WatchNowPlayingSubPage.lyrics)

            WatchQueueOutputView()
                .tag(WatchNowPlayingSubPage.queueOutput)
        }
        .tabViewStyle(.verticalPage)
    }
}

// MARK: - Sub-Page 1: Now Playing Controls

private struct WatchNowPlayingControlsPage: View {
    @EnvironmentObject private var coordinator: WatchPlaybackCoordinator
    @EnvironmentObject private var offlineManager: WatchOfflineManager
    @EnvironmentObject private var router: WatchNavigationRouter
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    @State private var skipHapticTrigger = 0
    @State private var playPauseHapticTrigger = 0
    @State private var favoriteHapticTrigger = 0
    @State private var isLoadingQuickStart = false

    private var shouldFocusVolumeCrown: Bool {
        router.selectedPage == .nowPlaying && router.nowPlayingSubPage == .controls && !isLuminanceReduced
    }

    private var volumeOrigin: WKInterfaceVolumeControl.Origin {
        coordinator.route == .remoteIPhone ? .companion : .local
    }

    private var sourceBadgeInfo: (label: String, icon: String, tint: Color) {
        if coordinator.route == .remoteIPhone {
            return ("iPhone", "iphone", .blue)
        }
        if coordinator.isCurrentTrackOffline {
            return ("离线", "arrow.down.circle.fill", .teal)
        }
        return ("手表", "applewatch", .orange)
    }

    private var progressFraction: Double {
        guard coordinator.duration > 0 else { return 0 }
        return min(max(coordinator.elapsed / coordinator.duration, 0), 1)
    }

    var body: some View {
        ZStack {
            WatchAmbientBackground(
                artworkRGB: coordinator.artworkRGB,
                isPlaying: coordinator.isPlaying
            )

            if let track = coordinator.currentTrack {
                activePlayerContent(track: track)
            } else {
                emptyPlayerContent
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: skipHapticTrigger)
        .sensoryFeedback(.selection, trigger: playPauseHapticTrigger)
        .sensoryFeedback(.success, trigger: favoriteHapticTrigger)
    }

    // MARK: - Active Track Layout

    private func activePlayerContent(track: Track) -> some View {
        GeometryReader { geo in
            let artworkSize = min(max(geo.size.height * 0.34, 58), 86)

            VStack(spacing: 5) {
                if coordinator.isHandingOff, let handoffMessage = coordinator.handoffMessage {
                    handoffStatusPill(handoffMessage)
                } else if shouldShowIPhoneBanner, let summary = coordinator.iPhoneRemoteTrackSummary {
                    iPhoneActiveBanner(summary: summary)
                } else {
                    topStatusBar
                }

                WatchArtworkView(
                    urlString: track.album.picUrl,
                    cgImage: coordinator.artworkImage,
                    size: artworkSize,
                    cornerRadiusRatio: 0.18
                )
                .shadow(color: .black.opacity(isLuminanceReduced ? 0 : 0.45), radius: 8, y: 4)

                VStack(spacing: 1) {
                    Text(track.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(track.artistNames)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 6)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("当前播放 \(track.name)，歌手 \(track.artistNames)")

                if let errorMessage = coordinator.errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                } else {
                    progressBar
                }

                transportRow(track: track)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .padding(.horizontal, 6)
            .padding(.top, 2)
            .padding(.bottom, 4)
        }
    }

    private var shouldShowIPhoneBanner: Bool {
        coordinator.isIPhoneActivelyPlaying && coordinator.route == .local && !isLuminanceReduced
    }

    // MARK: - Top Status Bar (Source Badge + Crown Volume)

    private var topStatusBar: some View {
        HStack(spacing: 6) {
            let badge = sourceBadgeInfo
            HStack(spacing: 3) {
                Image(systemName: badge.icon)
                    .font(.system(size: 9, weight: .semibold))
                Text(badge.label)
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(badge.tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(badge.tint.opacity(0.18), in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("播放来源：\(badge.label)")

            Spacer(minLength: 2)

            // Digital Crown system volume indicator (visually synced on watchOS).
            WatchSystemVolumeControl(
                origin: volumeOrigin,
                tintColor: .orange,
                isFocused: shouldFocusVolumeCrown
            )
            .id(volumeOrigin)
            .frame(width: 24, height: 20)
            .accessibilityLabel("系统音量")
            .accessibilityHint("旋转数码表冠调节音量")
        }
        .padding(.horizontal, 2)
    }

    // MARK: - Gentle iPhone Active Banner ("接力到手表" / "控制")

    private func iPhoneActiveBanner(summary: WatchRemoteTrackSummary) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "iphone.radiowaves.left.and.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.blue)
                .accessibilityHidden(true)

            Text(summary.title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)

            Spacer(minLength: 2)

            Button("控制") {
                playPauseHapticTrigger += 1
                coordinator.switchRoute(to: .remoteIPhone)
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.blue.opacity(0.65), in: Capsule())
            .buttonStyle(.plain)
            .accessibilityLabel("切换到控制 iPhone")
            .accessibilityHint("在手表上遥控 iPhone 正在播放的歌曲")

            Button("接力到手表") {
                playPauseHapticTrigger += 1
                Task { await coordinator.handoffToWatch() }
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.black)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.orange, in: Capsule())
            .buttonStyle(.plain)
            .accessibilityLabel("接力到手表")
            .accessibilityHint("将 iPhone 当前歌曲和进度接力到手表独立播放")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.ultraThinMaterial, in: Capsule())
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
        .background(Color.orange.opacity(0.28), in: Capsule())
        .accessibilityElement(children: .combine)
    }

    // MARK: - Compact Progress Bar

    private var progressBar: some View {
        VStack(spacing: 2) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.18))
                    Capsule()
                        .fill(Color.orange)
                        .frame(width: max(2, proxy.size.width * progressFraction))
                }
            }
            .frame(height: 3)

            HStack {
                Text(WatchFormatters.timestamp(coordinator.elapsed))
                Spacer()
                Text(WatchFormatters.timestamp(coordinator.duration))
            }
            .font(.system(size: 9, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.58))
        }
        .padding(.horizontal, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("播放进度")
        .accessibilityValue("已播放 \(WatchFormatters.timestamp(coordinator.elapsed))，总时长 \(WatchFormatters.timestamp(coordinator.duration))")
    }

    // MARK: - Transport & Favorite Controls

    private func transportRow(track: Track) -> some View {
        HStack(spacing: 8) {
            Button {
                favoriteHapticTrigger += 1
                coordinator.toggleFavorite()
            } label: {
                Image(systemName: coordinator.isFavorite ? "heart.fill" : "heart")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(coordinator.isFavorite ? Color.orange : Color.white.opacity(0.75))
                    .frame(width: 28, height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(coordinator.isFavorite ? "取消喜欢" : "喜欢")
            .accessibilityValue(coordinator.isFavorite ? "已喜欢" : "未喜欢")
            .accessibilityHint("轻点切换收藏状态")

            Button {
                skipHapticTrigger += 1
                coordinator.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(coordinator.canGoBack ? .white : .white.opacity(0.32))
                    .frame(width: 30, height: 36)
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
                        .fill(Color.orange)
                    if coordinator.isBuffering {
                        ProgressView()
                            .tint(.black)
                            .accessibilityHidden(true)
                    } else {
                        Image(systemName: coordinator.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.black)
                            .offset(x: coordinator.isPlaying ? 0 : 1)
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
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(coordinator.canAdvance ? .white : .white.opacity(0.32))
                    .frame(width: 30, height: 36)
            }
            .buttonStyle(.plain)
            .disabled(!coordinator.canAdvance)
            .accessibilityLabel("下一首")
            .accessibilityHint("轻点切换下一首歌曲")
        }
        .padding(.top, 1)
    }

    // MARK: - Empty Now Playing State

    private var emptyPlayerContent: some View {
        VStack(spacing: 8) {
            // Keep volume crown ready even when idle on Now Playing.
            HStack {
                Spacer()
                WatchSystemVolumeControl(
                    origin: volumeOrigin,
                    tintColor: .orange,
                    isFocused: shouldFocusVolumeCrown
                )
                .id(volumeOrigin)
                .frame(width: 24, height: 20)
                .accessibilityLabel("系统音量")
            }

            if coordinator.isIPhoneActivelyPlaying, let summary = coordinator.iPhoneRemoteTrackSummary {
                VStack(spacing: 6) {
                    Label("iPhone 正在播放", systemImage: "iphone.radiowaves.left.and.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.blue)
                    Text(summary.title)
                        .font(.headline)
                        .lineLimit(1)
                    Text(summary.artist)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Button("控制 iPhone") {
                            playPauseHapticTrigger += 1
                            coordinator.switchRoute(to: .remoteIPhone)
                        }
                        .font(.caption2.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)

                        Button("接力到手表") {
                            playPauseHapticTrigger += 1
                            Task { await coordinator.handoffToWatch() }
                        }
                        .font(.caption2.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                    }
                }
            } else {
                Image(systemName: "music.note.house.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)

                Text("尚未播放音乐")
                    .font(.headline)

                HStack(spacing: 6) {
                    Button {
                        startQuickPlayback { await coordinator.playPersonalFM() }
                    } label: {
                        Label("漫游", systemImage: "dot.radiowaves.left.and.right")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .disabled(isLoadingQuickStart)
                    .accessibilityLabel("开始私人漫游")

                    Button {
                        if offlineManager.items.isEmpty {
                            startQuickPlayback { await coordinator.playDailyRecommendations() }
                        } else {
                            playPauseHapticTrigger += 1
                            coordinator.playOfflineLibrary()
                        }
                    } label: {
                        Label(
                            offlineManager.items.isEmpty ? "日推" : "离线",
                            systemImage: offlineManager.items.isEmpty ? "sparkles" : "arrow.down.circle.fill"
                        )
                        .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .disabled(isLoadingQuickStart)
                    .accessibilityLabel(offlineManager.items.isEmpty ? "播放每日推荐" : "播放离线曲库")
                }

                Text("左滑发现 · 右滑曲库")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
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
