import ComusicMusicKit
import SwiftUI

struct WatchQueueOutputView: View {
    @EnvironmentObject private var coordinator: WatchPlaybackCoordinator
    @EnvironmentObject private var offlineManager: WatchOfflineManager
    @EnvironmentObject private var router: WatchNavigationRouter
    @StateObject private var audioRouteMonitor = WatchAudioOutputRouteMonitor()

    @State private var actionHapticTrigger = 0
    @State private var boundaryHapticTrigger = 0

    private var playModeLabel: String {
        if coordinator.isShuffleEnabled {
            return "随机播放"
        }
        switch coordinator.repeatMode {
        case .off: return "顺序播放"
        case .all: return "列表循环"
        case .one: return "单曲循环"
        }
    }

    private var playModeIcon: String {
        if coordinator.isShuffleEnabled {
            return "shuffle"
        }
        switch coordinator.repeatMode {
        case .off: return "arrow.right"
        case .all: return "repeat"
        case .one: return "repeat.1"
        }
    }

    var body: some View {
        List {
            outputAndRouteSection
            playbackModeSection
            queueSection
        }
        .sensoryFeedback(.selection, trigger: actionHapticTrigger)
        .sensoryFeedback(.impact(weight: .light), trigger: boundaryHapticTrigger)
    }

    // MARK: - Playback Device & Audio Output

    private var outputAndRouteSection: some View {
        Section("播放设备与输出") {
            HStack(spacing: 6) {
                routeToggleButton(
                    title: "手表播放",
                    icon: "applewatch",
                    selected: coordinator.route == .local,
                    tint: .orange
                ) {
                    actionHapticTrigger += 1
                    coordinator.switchRoute(to: .local)
                }

                routeToggleButton(
                    title: "控制 iPhone",
                    icon: "iphone",
                    selected: coordinator.route == .remoteIPhone,
                    tint: .blue
                ) {
                    actionHapticTrigger += 1
                    coordinator.switchRoute(to: .remoteIPhone)
                }
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .listRowBackground(Color.clear)

            // Seamless Handoff button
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
                .accessibilityValue(coordinator.isIPhoneReachable ? "iPhone 可连接" : "iPhone 暂不可达，将同步至 iCloud")
                .accessibilityHint("将手表当前队列和播放进度无缝转移到 iPhone")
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
                .accessibilityHint("将 iPhone 当前歌曲和进度接力到手表独立播放")
            }

            // AirPlay / AirPods native watchOS audio route picker
            Button {
                actionHapticTrigger += 1
                Task { await audioRouteMonitor.presentSystemRoutePicker() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: audioRouteMonitor.currentOutputSymbol)
                        .foregroundStyle(audioRouteMonitor.isExternalOutputConnected ? .teal : .orange)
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
            .accessibilityHint("轻点打开系统 AirPlay 与蓝牙耳机选择器")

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
                    .tint(.blue)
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
        tint: Color,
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
            .foregroundStyle(selected ? .white : .secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                selected ? tint : Color.white.opacity(0.10),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(selected ? "已选中" : "未选中")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    // MARK: - Playback Mode (Sequential / Shuffle / Repeat-One / Repeat-All)

    private var playbackModeSection: some View {
        Section("播放模式") {
            Button {
                actionHapticTrigger += 1
                cycleUnifiedPlaybackMode()
            } label: {
                HStack {
                    Label(playModeLabel, systemImage: playModeIcon)
                        .foregroundStyle(.orange)
                    Spacer()
                    Text("切换")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityLabel("播放模式：\(playModeLabel)")
            .accessibilityHint("轻点在顺序播放、随机播放、单曲循环与列表循环之间切换")
        }
    }

    /// Cycles cleanly across Sequential -> Shuffle -> Repeat-One -> Repeat-All -> Sequential.
    private func cycleUnifiedPlaybackMode() {
        if !coordinator.isShuffleEnabled && coordinator.repeatMode == .off {
            coordinator.setShuffle(true)
            coordinator.setRepeatMode(.off)
        } else if coordinator.isShuffleEnabled {
            coordinator.setShuffle(false)
            coordinator.setRepeatMode(.one)
        } else if coordinator.repeatMode == .one {
            coordinator.setShuffle(false)
            coordinator.setRepeatMode(.all)
        } else {
            coordinator.setShuffle(false)
            coordinator.setRepeatMode(.off)
        }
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
                        router.openNowPlaying(subPage: .controls)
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
