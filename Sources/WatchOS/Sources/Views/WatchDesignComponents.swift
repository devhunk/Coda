import AVFoundation
import ComusicMusicKit
import SwiftUI
import WatchKit

// MARK: - Apple Music watchOS Design Tokens

enum WatchAppleMusicTheme {
    /// Apple Music signature crimson-pink (`#FA2D48`).
    static let accent = Color(red: 0.98, green: 0.176, blue: 0.282)
    static let accentUI = UIColor(red: 0.98, green: 0.176, blue: 0.282, alpha: 1.0)
    static let secondarySurface = Color.white.opacity(0.14)
    static let elevatedSurface = Color.white.opacity(0.22)
    static let cardCornerRadius: CGFloat = 14
    static let artworkCornerRatio: CGFloat = 0.16
}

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
    var cornerRadiusRatio: CGFloat = WatchAppleMusicTheme.artworkCornerRatio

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
                colors: [Color(white: 0.20), Color(white: 0.11)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "music.note")
                .font(.system(size: size * 0.36, weight: .semibold))
                .foregroundStyle(WatchAppleMusicTheme.accent)
        }
    }
}

// MARK: - Full-Bleed Blurred Artwork Backdrop (Apple Music Now Playing Style)

struct WatchNowPlayingBackdrop: View {
    let artworkURL: String?
    let cgImage: CGImage?
    let artworkRGB: [Double]?
    let isPlaying: Bool
    var dimmed: Bool = false

    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    var body: some View {
        if isLuminanceReduced {
            Color.black
                .ignoresSafeArea()
                .allowsHitTesting(false)
        } else {
            ZStack {
                WatchAmbientBackground(
                    artworkRGB: artworkRGB,
                    isPlaying: isPlaying,
                    dimmed: dimmed
                )

                blurredArtworkLayer
                    .opacity(dimmed ? 0.42 : 0.72)

                // Vertical readability scrim keeping white Apple Music controls crisp.
                LinearGradient(
                    colors: [
                        Color.black.opacity(dimmed ? 0.46 : 0.24),
                        Color.black.opacity(dimmed ? 0.58 : 0.36),
                        Color.black.opacity(dimmed ? 0.80 : 0.70)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var blurredArtworkLayer: some View {
        if let cgImage {
            Image(decorative: cgImage, scale: 1.0)
                .resizable()
                .scaledToFill()
                .scaleEffect(1.28)
                .saturation(1.35)
                .blur(radius: dimmed ? 32 : 24)
        } else if let artworkURL, let url = URL(string: artworkURL) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image
                        .resizable()
                        .scaledToFill()
                        .scaleEffect(1.28)
                        .saturation(1.35)
                        .blur(radius: dimmed ? 32 : 24)
                }
            }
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
            return WatchAppleMusicTheme.accent
        }
        return Color(
            red: min(max(rgb[0], 0), 1),
            green: min(max(rgb[1], 0), 1),
            blue: min(max(rgb[2], 0), 1)
        )
    }

    private var secondaryColor: Color {
        guard let rgb = artworkRGB, rgb.count >= 3 else {
            return Color(red: 0.48, green: 0.10, blue: 0.22)
        }
        return Color(
            red: min(max(rgb[0] * 0.65 + 0.06, 0), 1),
            green: min(max(rgb[1] * 0.55 + 0.04, 0), 1),
            blue: min(max(rgb[2] * 0.85 + 0.10, 0), 1)
        )
    }

    var body: some View {
        if isLuminanceReduced {
            Color.black
                .ignoresSafeArea()
                .allowsHitTesting(false)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 12.0, paused: !isPlaying)) { context in
                let phase = context.date.timeIntervalSinceReferenceDate * 0.22
                let driftX = 0.5 + 0.16 * sin(phase)
                let driftY = 0.26 + 0.12 * cos(phase * 0.7)
                let intensity = dimmed ? 0.30 : 0.54

                ZStack {
                    Color.black
                    RadialGradient(
                        colors: [
                            baseColor.opacity(intensity),
                            secondaryColor.opacity(intensity * 0.55),
                            Color.black.opacity(0.95)
                        ],
                        center: UnitPoint(x: driftX, y: driftY),
                        startRadius: 8,
                        endRadius: 165
                    )
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - Top-Right Now Playing Toolbar Button (Apple Music watchOS 10+)

struct WatchNowPlayingToolbarButton: View {
    @EnvironmentObject private var coordinator: WatchPlaybackCoordinator
    @EnvironmentObject private var router: WatchNavigationRouter

    private var hasActiveTrack: Bool {
        coordinator.currentTrack != nil
    }

    var body: some View {
        Button {
            router.openNowPlaying(subPage: .controls)
        } label: {
            Image(systemName: hasActiveTrack ? "waveform" : "play.fill")
                .font(.system(size: 13, weight: .semibold))
                // watchOS 26+ tints the toolbar item's circular glass with the
                // app accent. An accent-colored glyph then disappears into its
                // own background, so keep the glyph white on both old and new
                // toolbar styles.
                .foregroundStyle(.white)
                .symbolEffect(.variableColor.iterative, options: .repeating, isActive: coordinator.isPlaying && hasActiveTrack)
        }
        .accessibilityLabel("正在播放")
        .accessibilityHint("轻点打开正在播放控制界面")
    }
}

// MARK: - Unified Track Row (Apple Music Style)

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
        HStack(spacing: 9) {
            WatchArtworkView(urlString: track.album.picUrl, size: 38)

            VStack(alignment: .leading, spacing: 2) {
                Text(track.name)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .foregroundStyle(isCurrent ? WatchAppleMusicTheme.accent : .primary)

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
                .tint(WatchAppleMusicTheme.accent)
        } else if isCurrent {
            Image(systemName: "waveform")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(WatchAppleMusicTheme.accent)
        } else if isOffline {
            Image(systemName: "arrow.down.circle.fill")
                .font(.caption2)
                .foregroundStyle(.secondary)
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
                    .tint(WatchAppleMusicTheme.accent)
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
