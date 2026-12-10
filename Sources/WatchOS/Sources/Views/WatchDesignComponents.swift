import AVFoundation
import ComusicMusicKit
import SwiftUI
import WatchKit

// MARK: - Formatting Helpers

enum WatchFormatters {
    static func timestamp(_ seconds: TimeInterval) -> String {
        let clamped = seconds.isFinite ? Int(min(max(seconds, 0), 359_999)) : 0
        return String(format: "%d:%02d", clamped / 60, clamped % 60)
    }

    static func byteCount(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }
}

// MARK: - Artwork View

struct WatchArtworkView: View {
    let urlString: String?
    var cgImage: CGImage? = nil
    let size: CGFloat
    var cornerRadiusRatio: CGFloat = 0.18

    private var url: URL? {
        guard let urlString, !urlString.isEmpty else { return nil }
        return URL(string: urlString)
    }

    var body: some View {
        Group {
            if let cgImage {
                Image(decorative: cgImage, scale: 1.0)
                    .resizable()
                    .scaledToFill()
            } else {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .scaledToFill()
                    } else {
                        placeholder
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: size * cornerRadiusRatio, style: .continuous))
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [Color.orange.opacity(0.28), Color.orange.opacity(0.10)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "music.note")
                .font(.system(size: size * 0.36, weight: .semibold))
                .foregroundStyle(.orange)
        }
    }
}

// MARK: - Adaptive Ambient Background (AOD-Safe)

struct WatchAmbientBackground: View {
    let artworkRGB: [Double]?
    let isPlaying: Bool
    var dimmed: Bool = false

    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    private var baseColor: Color {
        guard let rgb = artworkRGB, rgb.count >= 3 else {
            return Color.orange
        }
        return Color(
            red: min(max(rgb[0], 0), 1),
            green: min(max(rgb[1], 0), 1),
            blue: min(max(rgb[2], 0), 1)
        )
    }

    private var secondaryColor: Color {
        guard let rgb = artworkRGB, rgb.count >= 3 else {
            return Color(red: 0.72, green: 0.34, blue: 0.12)
        }
        return Color(
            red: min(max(rgb[0] * 0.65 + 0.08, 0), 1),
            green: min(max(rgb[1] * 0.55 + 0.04, 0), 1),
            blue: min(max(rgb[2] * 0.85 + 0.12, 0), 1)
        )
    }

    var body: some View {
        if isLuminanceReduced {
            // Minimal static dark background in Always-On Display (1 Hz budget).
            Color.black
                .ignoresSafeArea()
                .allowsHitTesting(false)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 12.0, paused: !isPlaying)) { context in
                let phase = context.date.timeIntervalSinceReferenceDate * 0.22
                let driftX = 0.5 + 0.18 * sin(phase)
                let driftY = 0.22 + 0.12 * cos(phase * 0.7)
                let intensity = dimmed ? 0.26 : 0.44

                ZStack {
                    Color.black
                    RadialGradient(
                        colors: [
                            baseColor.opacity(intensity),
                            secondaryColor.opacity(intensity * 0.48),
                            Color.black.opacity(0.95)
                        ],
                        center: UnitPoint(x: driftX, y: driftY),
                        startRadius: 6,
                        endRadius: 155
                    )
                    LinearGradient(
                        colors: [
                            baseColor.opacity(dimmed ? 0.12 : 0.20),
                            Color.clear,
                            Color.black.opacity(0.65)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - Unified Track Row (Combined VoiceOver Element)

struct WatchTrackRowView: View {
    let track: Track
    var isCurrent: Bool = false
    var showsProvider: Bool = false
    var isOffline: Bool = false
    var downloadProgress: Double? = nil

    private var subtitle: String {
        var parts: [String] = []
        if !track.artistNames.isEmpty {
            parts.append(track.artistNames)
        }
        if showsProvider {
            parts.append(track.provider.name)
        }
        return parts.joined(separator: " · ")
    }

    private var accessibilityDescription: String {
        var parts = [track.name]
        if !track.artistNames.isEmpty { parts.append(track.artistNames) }
        if showsProvider { parts.append(track.provider.name) }
        if isCurrent { parts.append("正在播放") }
        if isOffline { parts.append("已离线缓存") }
        else if let downloadProgress {
            parts.append("正在下载 \(Int(downloadProgress * 100))%")
        }
        return parts.joined(separator: "，")
    }

    var body: some View {
        HStack(spacing: 8) {
            WatchArtworkView(urlString: track.album.picUrl, size: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(track.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(isCurrent ? Color.orange : .primary)

                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            trailingBadge
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityDescription)
        .accessibilityAddTraits(isCurrent ? [.isSelected] : [])
    }

    @ViewBuilder
    private var trailingBadge: some View {
        if let progress = downloadProgress {
            ProgressView(value: progress)
                .progressViewStyle(.circular)
                .frame(width: 16, height: 16)
                .tint(.orange)
        } else if isCurrent {
            Image(systemName: "waveform")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.orange)
        } else if isOffline {
            Image(systemName: "arrow.down.circle.fill")
                .font(.caption2)
                .foregroundStyle(.teal)
        }
    }
}

// MARK: - WatchKit System Volume Control (Digital Crown)

struct WatchSystemVolumeControl: WKInterfaceObjectRepresentable {
    let origin: WKInterfaceVolumeControl.Origin
    let tintColor: UIColor
    let isFocused: Bool

    func makeWKInterfaceObject(context: Context) -> WKInterfaceVolumeControl {
        let control = WKInterfaceVolumeControl(origin: origin)
        control.setTintColor(tintColor)
        if isFocused {
            control.focus()
        }
        return control
    }

    func updateWKInterfaceObject(_ wkInterfaceObject: WKInterfaceVolumeControl, context: Context) {
        wkInterfaceObject.setTintColor(tintColor)
        if isFocused {
            wkInterfaceObject.focus()
        } else {
            wkInterfaceObject.resignFocus()
        }
    }
}

// MARK: - watchOS 11+ Double-Tap Primary Action Gesture

struct WatchPrimaryActionGestureModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(watchOS 11.0, *) {
            content.handGestureShortcut(.primaryAction)
        } else {
            content
        }
    }
}

extension View {
    func watchPrimaryHandGesture() -> some View {
        modifier(WatchPrimaryActionGestureModifier())
    }

    func watchTrackOfflineActions(
        track: Track,
        playlistID: Int? = nil,
        isOffline: Bool,
        onDownload: @escaping () -> Void,
        onRemove: @escaping () -> Void
    ) -> some View {
        modifier(
            WatchTrackOfflineActionsModifier(
                track: track,
                isOffline: isOffline,
                onDownload: onDownload,
                onRemove: onRemove
            )
        )
    }
}

private struct WatchTrackOfflineActionsModifier: ViewModifier {
    let track: Track
    let isOffline: Bool
    let onDownload: () -> Void
    let onRemove: () -> Void

    @State private var showActionDialog = false

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if isOffline {
                    Button(role: .destructive, action: onRemove) {
                        Label("移除缓存", systemImage: "trash")
                    }
                } else {
                    Button(action: onDownload) {
                        Label("下载到手表", systemImage: "arrow.down.circle")
                    }
                    .tint(.teal)
                }
            }
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                    showActionDialog = true
                }
            )
            .confirmationDialog(track.name, isPresented: $showActionDialog, titleVisibility: .visible) {
                if isOffline {
                    Button("移除离线缓存", role: .destructive, action: onRemove)
                } else {
                    Button("下载到手表", action: onDownload)
                }
            }
    }
}

// MARK: - Watch Audio Route Observer & System Route Picker Helper

@MainActor
final class WatchAudioOutputRouteMonitor: ObservableObject {
    @Published private(set) var currentOutputName: String = "手表扬声器"
    @Published private(set) var currentOutputSymbol: String = "applewatch.radiowaves.left.and.right"
    @Published private(set) var isExternalOutputConnected: Bool = false
    @Published private(set) var isPresentingPicker: Bool = false
    @Published private(set) var pickerFeedback: String?

    private var routeObserver: NSObjectProtocol?

    init() {
        refreshCurrentRoute()
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshCurrentRoute()
            }
        }
    }

    deinit {
        if let routeObserver {
            NotificationCenter.default.removeObserver(routeObserver)
        }
    }

    func refreshCurrentRoute() {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        guard let output = outputs.first else {
            currentOutputName = "选择音频输出"
            currentOutputSymbol = "airplayaudio"
            isExternalOutputConnected = false
            return
        }

        currentOutputName = output.portName.isEmpty ? "蓝牙音频" : output.portName
        switch output.portType {
        case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE:
            currentOutputSymbol = output.portName.localizedCaseInsensitiveContains("AirPods")
                ? "airpodspro"
                : "headphones"
            isExternalOutputConnected = true
        case .airPlay:
            currentOutputSymbol = "airplayaudio"
            isExternalOutputConnected = true
        case .builtInSpeaker:
            currentOutputSymbol = "applewatch.radiowaves.left.and.right"
            isExternalOutputConnected = false
        default:
            currentOutputSymbol = "hifispeaker.fill"
            isExternalOutputConnected = true
        }
    }

    /// Triggers the watchOS system Bluetooth / AirPlay audio output picker via
    /// `AVAudioSession` `.longFormAudio` activation (the native watchOS equivalent of `AVRoutePickerView`).
    func presentSystemRoutePicker() async {
        guard !isPresentingPicker else { return }
        isPresentingPicker = true
        pickerFeedback = nil
        defer {
            isPresentingPicker = false
            refreshCurrentRoute()
        }

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
            try await session.activate(options: [])
            refreshCurrentRoute()
        } catch {
            pickerFeedback = error.localizedDescription
        }
    }
}
