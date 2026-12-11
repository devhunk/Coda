import ComusicMusicKit
import SwiftUI

struct WatchQueueOutputView: View {
    @EnvironmentObject private var coordinator: WatchPlaybackCoordinator
    @EnvironmentObject private var offlineManager: WatchOfflineManager
    @EnvironmentObject private var router: WatchNavigationRouter
    @StateObject private var audioRouteMonitor = WatchAudioOutputRouteMonitor()

    @State private var actionHapticTrigger = 0
    @State private var boundaryHapticTrigger = 0

    private var repeatModeLabel: String {
        switch coordinator.repeatMode {
        case .off: return "循环"
        case .all: return "列表循环"
        case .one: return "单曲循环"
        }
    }

    private var repeatModeIcon: String {
        coordinator.repeatMode == .one ? "repeat.1" : "repeat"
    }

    var body: some View {
        ZStack {
            WatchNowPlayingBackdrop(
                artworkURL: coordinator.currentTrack?.album.picUrl,
                cgImage: coordinator.artworkImage,
                artworkRGB: coordinator.artworkRGB,
                isPlaying: coordinator.isPlaying,
                dimmed: true
            )

            List {
                playingNextHeaderSection
                outputAndRouteSection
                queueSection
            }
            .scrollContentBackground(.hidden)
        }
        .sensoryFeedback(.selection, trigger: actionHapticTrigger)
        .sensoryFeedback(.impact(weight: .light), trigger: boundaryHapticTrigger)
    }

    // MARK: - Apple Music "待播清单" Top Shuffle & Repeat Pills

    private var playingNextHeaderSection: some View {
        Section("待播清单") {
            HStack(spacing: 8) {
                Button {
                    actionHapticTrigger += 1
                    coordinator.toggleShuffle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "shuffle")
                            .font(.system(size: 12, weight: .semibold))
                        Text("随机")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(coordinator.isShuffleEnabled ? .white : .white.opacity(0.86))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(
                        coordinator.isShuffleEnabled ? WatchAppleMusicTheme.accent : WatchAppleMusicTheme.secondarySurface,
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("随机播放")
                .accessibilityValue(coordinator.isShuffleEnabled ? "已开启" : "已关闭")

                Button {
                    actionHapticTrigger += 1
                    coordinator.cycleRepeatMode()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: repeatModeIcon)
                            .font(.system(size: 12, weight: .semibold))
                        Text(repeatModeLabel)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(coordinator.repeatMode != .off ? .white : .white.opacity(0.86))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(
                        coordinator.repeatMode != .off ? WatchAppleMusicTheme.accent : WatchAppleMusicTheme.secondarySurface,
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("循环模式：\(repeatModeLabel)")
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .listRowBackground(Color.clear)
        }
    }

    // MARK: - Playback Device & Audio Output

    private var outputAndRouteSection: some View {
        Section("音频输出") {
            HStack(spacing: 6) {
                routeToggleButton(
                    title: "手表播放",
                    icon: "applewatch",
                    selected: coordinator.route == .local
                ) {
                    actionHapticTrigger += 1
                    coordinator.switchRoute(to: .local)
                }

                routeToggleButton(
                    title: "控制 iPhone",
                    icon: "iphone",
                    selected: coordinator.route == .remoteIPhone
                ) {
                    actionHapticTrigger += 1
                    coordinator.switchRoute(to: .remoteIPhone)
                }
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .listRowBackground(Color.clear)

            if coordinator.route == .local {
                Button {
                    actionHapticTrigger += 1
                    Task { await coordinator.handoffToIPhone() }
                } label: {
                    HStack {
                        Label("接力到 iPhone", systemImage: "iphone.and.arrow.forward")
                        Spacer()
                        if coordinator.isHandingOff {
                            ProgressView()
                        }
                    }
                }
                .disabled(coordinator.currentTrack == nil || coordinator.isHandingOff)
                .accessibilityLabel("接力到 iPhone")
            } else {
                Button {
                    actionHapticTrigger += 1
                    Task { await coordinator.handoffToWatch() }
                } label: {
                    HStack {
                        Label("接力到手表", systemImage: "applewatch.and.arrow.forward")
                        Spacer()
                        if coordinator.isHandingOff {
                            ProgressView()
                        }
                    }
                }
                .disabled(coordinator.isHandingOff)
                .accessibilityLabel("接力到手表")
            }

            Button {
                actionHapticTrigger += 1
                Task { await audioRouteMonitor.presentSystemRoutePicker() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: audioRouteMonitor.currentOutputSymbol)
                        .foregroundStyle(WatchAppleMusicTheme.accent)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("AirPlay / AirPods")
                            .font(.caption.weight(.semibold))
                        Text(audioRouteMonitor.currentOutputName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if audioRouteMonitor.isPresentingPicker {
                        ProgressView()
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("音频输出设备，当前为 \(audioRouteMonitor.currentOutputName)")

            if let feedback = audioRouteMonitor.pickerFeedback {
                Text(feedback)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if coordinator.route == .remoteIPhone {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Label("iPhone 音量", systemImage: "speaker.wave.2")
                            .font(.caption2)
                        Spacer()
                        Text("\(Int((coordinator.remoteVolume * 100).rounded()))%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(coordinator.remoteVolume) },
                            set: { coordinator.setRemoteVolume(Float($0)) }
                        ),
                        in: 0...1,
                        step: 0.05
                    )
                    .tint(WatchAppleMusicTheme.accent)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("iPhone 音量")
            }
        }
    }

    private func routeToggleButton(
        title: String,
        icon: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.footnote.weight(.semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(selected ? .white : .white.opacity(0.65))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                selected ? WatchAppleMusicTheme.accent : WatchAppleMusicTheme.secondarySurface,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(selected ? "已选中" : "未选中")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    // MARK: - Queue Section

    private var queueSection: some View {
        Section("播放队列 (\(coordinator.queue.count))") {
            if coordinator.queue.isEmpty {
                Text("队列为空")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(coordinator.queue.enumerated()), id: \.offset) { index, track in
                    Button {
                        actionHapticTrigger += 1
                        coordinator.jump(to: index)
                        router.nowPlayingSubPage = .controls
                    } label: {
                        WatchTrackRowView(
                            track: track,
                            isCurrent: index == coordinator.currentIndex,
                            showsProvider: true,
                            isOffline: offlineManager.isOffline(track),
                            downloadProgress: offlineManager.activeDownloads[track.id]
                        )
                    }
                    .onAppear {
                        if index == 0 || index == coordinator.queue.count - 1 {
                            boundaryHapticTrigger += 1
                        }
                    }
                }
            }
        }
    }
}
