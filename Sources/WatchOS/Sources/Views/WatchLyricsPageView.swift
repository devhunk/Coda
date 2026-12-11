import ComusicMusicKit
import SwiftUI

struct WatchLyricsPageView: View {
    @EnvironmentObject private var coordinator: WatchPlaybackCoordinator
    @EnvironmentObject private var lyrics: WatchLyricsController
    @EnvironmentObject private var router: WatchNavigationRouter
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    @State private var crownLineValue: Double = 0
    @State private var isManualScrolling = false
    @State private var lockResetTask: Task<Void, Never>?
    @State private var suppressedCrownValue: Double?
    @State private var crownSuppressionResetTask: Task<Void, Never>?
    @State private var lastElapsedSyncDate = Date()
    @State private var lastSyncedElapsed: TimeInterval = 0
    @State private var showOptionsSheet = false
    @State private var seekHapticTrigger = 0
    @State private var snapBackTrigger = 0

    private var isLyricsPageVisible: Bool {
        router.isShowingNowPlaying && router.nowPlayingSubPage == .lyrics
    }

    private var maxLineIndex: Double {
        Double(max(lyrics.lines.count - 1, 0))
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

            VStack(spacing: 0) {
                if !isLuminanceReduced {
                    lyricsHeaderBar
                }

                lyricsBody
            }
        }
        .sensoryFeedback(.selection, trigger: seekHapticTrigger)
        .sheet(isPresented: $showOptionsSheet) {
            lyricsOptionsSheet
        }
        .onChange(of: coordinator.elapsed, initial: true) { _, newValue in
            lastSyncedElapsed = newValue
            lastElapsedSyncDate = Date()
        }
        .onChange(of: coordinator.isPlaying) { _, _ in
            lastSyncedElapsed = coordinator.elapsed
            lastElapsedSyncDate = Date()
        }
        .onDisappear {
            lockResetTask?.cancel()
            lockResetTask = nil
            crownSuppressionResetTask?.cancel()
            crownSuppressionResetTask = nil
            suppressedCrownValue = nil
            isManualScrolling = false
        }
    }

    // MARK: - Top Header & Translation / Romaji Menu

    private var lyricsHeaderBar: some View {
        HStack(spacing: 6) {
            Text(coordinator.currentTrack?.name ?? "歌词")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.68))
                .lineLimit(1)

            Spacer(minLength: 4)

            if isManualScrolling {
                Button("回到当前") {
                    snapBackToActiveLine()
                }
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(WatchAppleMusicTheme.accent, in: Capsule())
                .buttonStyle(.plain)
                .accessibilityLabel("回到当前歌词")
            }

            Button {
                showOptionsSheet = true
            } label: {
                Image(systemName: "captions.bubble")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle((lyrics.showTranslation || lyrics.showRomaji) ? WatchAppleMusicTheme.accent : .white.opacity(0.82))
                    .frame(width: 26, height: 26)
                    .background(Color.white.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("歌词显示选项")
            .accessibilityHint("切换翻译与罗马音显示")
        }
        .padding(.horizontal, 10)
        .padding(.top, 2)
        .padding(.bottom, 2)
    }

    // MARK: - Apple Music Live Lyrics Stream

    @ViewBuilder
    private var lyricsBody: some View {
        if coordinator.currentTrack == nil {
            emptyState(text: "播放歌曲后显示实时歌词")
        } else if lyrics.isLoading {
            VStack(spacing: 6) {
                ProgressView()
                Text("正在载入歌词…")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
        } else if let errorMessage = lyrics.errorMessage {
            VStack(spacing: 8) {
                Text(errorMessage)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("重试") {
                    lyrics.load(
                        for: coordinator.currentTrack,
                        catalog: coordinator.catalog,
                        playbackTime: coordinator.elapsed
                    )
                }
                .font(.caption2.weight(.semibold))
                .buttonStyle(.bordered)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if lyrics.isInstrumental {
            emptyState(text: "纯音乐，请欣赏")
        } else if lyrics.lines.isEmpty {
            emptyState(text: "这首歌暂无同步歌词")
        } else {
            karaokeScrollView
        }
    }

    private var karaokeScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Spacer(minLength: 28)

                    ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { index, line in
                        let isActive = lyrics.activeLineIDs.contains(line.id) || lyrics.highlightedLineID == line.id
                        let isPast = (lyrics.highlightedIndex ?? -1) > index

                        WatchKaraokeLyricLineRow(
                            line: line,
                            segments: isActive ? lyrics.wordSegments(for: line) : [],
                            translation: lyrics.translationText(for: line),
                            romaji: lyrics.romajiText(for: line),
                            isActive: isActive,
                            isPast: isPast,
                            isAOD: isLuminanceReduced,
                            isPlaying: coordinator.isPlaying && !coordinator.isBuffering,
                            isPageVisible: isLyricsPageVisible,
                            elapsedAtSync: lastSyncedElapsed,
                            elapsedSyncDate: lastElapsedSyncDate,
                            playbackDuration: coordinator.duration,
                            controller: lyrics
                        )
                        .equatable()
                        .id(line.id)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            seekHapticTrigger += 1
                            coordinator.seek(to: line.time)
                            snapBackToActiveLine()
                        }
                    }

                    Spacer(minLength: 48)
                }
                .padding(.horizontal, 10)
            }
            // Keep the system scroll thumb out of the lyrics page. The crown
            // drives `scrollTo` continuously, and a visible thumb re-animates
            // on every one of those programmatic moves.
            .scrollIndicators(.hidden)
            // Swipes belong to the vertical page TabView. Lyrics are browsed
            // with the Digital Crown, matching Apple Music on watchOS.
            .scrollDisabled(true)
            .focusable(isLyricsPageVisible)
            .digitalCrownRotation(
                $crownLineValue,
                from: 0,
                through: maxLineIndex,
                by: 1.0,
                sensitivity: .medium,
                isContinuous: false,
                isHapticFeedbackEnabled: true
            )
            .onChange(of: crownLineValue) { _, newValue in
                guard !lyrics.lines.isEmpty else { return }
                if let suppressed = suppressedCrownValue {
                    suppressedCrownValue = nil
                    // The crown binding also changes when the auto-follow
                    // above writes it. Treat that echo as programmatic; only
                    // a value the app did not write is a real crown turn.
                    if abs(newValue - suppressed) < 0.5 { return }
                }
                let targetIndex = min(max(Int(newValue.rounded()), 0), lyrics.lines.count - 1)
                isManualScrolling = true
                let targetID = lyrics.lines[targetIndex].id
                withAnimation(crownScrollAnimation) {
                    proxy.scrollTo(targetID, anchor: .center)
                }
                scheduleAutoLockSnapBack(proxy: proxy)
            }
            .onChange(of: lyrics.highlightedLineID) { _, newLineID in
                guard !isManualScrolling, let newLineID else { return }
                syncCrownToHighlightedIndex()
                withAnimation(autoFollowScrollAnimation) {
                    proxy.scrollTo(newLineID, anchor: .center)
                }
            }
            .onChange(of: isLyricsPageVisible) { _, visible in
                if visible, let activeID = lyrics.highlightedLineID {
                    isManualScrolling = false
                    syncCrownToHighlightedIndex()
                    proxy.scrollTo(activeID, anchor: .center)
                }
            }
            .onChange(of: snapBackTrigger) { _, _ in
                if let activeID = lyrics.highlightedLineID {
                    withAnimation(autoFollowScrollAnimation) {
                        proxy.scrollTo(activeID, anchor: .center)
                    }
                }
            }
            .onAppear {
                syncCrownToHighlightedIndex()
                if let activeID = lyrics.highlightedLineID {
                    proxy.scrollTo(activeID, anchor: .center)
                }
            }
        }
    }

    // MARK: - Options Sheet (Translation / Romaji)

    private var lyricsOptionsSheet: some View {
        List {
            Section("歌词辅助显示") {
                Toggle(isOn: $lyrics.showTranslation) {
                    Label("显示翻译", systemImage: "character.book.closed")
                }
                .tint(WatchAppleMusicTheme.accent)
                .accessibilityHint(lyrics.hasTranslation ? "开启或关闭歌词翻译" : "当前歌曲暂无翻译")

                Toggle(isOn: $lyrics.showRomaji) {
                    Label("显示罗马音", systemImage: "textformat.abc")
                }
                .tint(WatchAppleMusicTheme.accent)
                .accessibilityHint(lyrics.hasRomaji ? "开启或关闭罗马音注音" : "当前歌曲暂无罗马音")
            }

            Section {
                HStack {
                    Text("同步模式")
                    Spacer()
                    Text(lyrics.hasWordTiming ? "逐字歌词" : "逐行同步")
                        .foregroundStyle(.secondary)
                }
                .font(.caption2)
                .accessibilityElement(children: .combine)
            }
        }
        .navigationTitle("歌词选项")
    }

    // MARK: - Helpers

    /// Crown browsing reacts per detent, so it needs a shorter curve than the
    /// once-per-line auto follow. The two are mutually exclusive: crown input
    /// sets `isManualScrolling`, which pauses auto follow, so they never
    /// animate the same scroll offset at once.
    private var crownScrollAnimation: Animation {
        .easeOut(duration: 0.12)
    }

    private var autoFollowScrollAnimation: Animation {
        .easeInOut(duration: 0.26)
    }

    private func emptyState(text: String) -> some View {
        VStack {
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func syncCrownToHighlightedIndex() {
        guard let index = lyrics.highlightedIndex else { return }
        let clamped = min(max(Double(index), 0), maxLineIndex)
        // Nothing to write when the detent already sits on this line.
        guard crownLineValue != clamped else { return }
        // Writes to a Digital Crown binding are echoed through
        // `.onChange(of: crownLineValue)`. Remember the exact value we wrote
        // so the echo cannot be mistaken for a manual crown turn and flip
        // the page into manual mode (which stops auto-follow and schedules
        // an extra snap-back scroll).
        suppressedCrownValue = clamped
        crownLineValue = clamped
        crownSuppressionResetTask?.cancel()
        crownSuppressionResetTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            suppressedCrownValue = nil
        }
    }

    private func scheduleAutoLockSnapBack(proxy: ScrollViewProxy) {
        lockResetTask?.cancel()
        lockResetTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            isManualScrolling = false
            syncCrownToHighlightedIndex()
            if let activeID = lyrics.highlightedLineID {
                withAnimation(autoFollowScrollAnimation) {
                    proxy.scrollTo(activeID, anchor: .center)
                }
            }
        }
    }

    private func snapBackToActiveLine() {
        lockResetTask?.cancel()
        lockResetTask = nil
        isManualScrolling = false
        syncCrownToHighlightedIndex()
        snapBackTrigger += 1
    }
}

// MARK: - Apple Music Word-by-Word Karaoke Line Row

private struct WatchKaraokeLyricLineRow: View, Equatable {
    let line: TimedLyricLine
    let segments: [WatchLyricWordSegment]
    let translation: String?
    let romaji: String?
    let isActive: Bool
    let isPast: Bool
    let isAOD: Bool
    let isPlaying: Bool
    let isPageVisible: Bool
    let elapsedAtSync: TimeInterval
    let elapsedSyncDate: Date
    let playbackDuration: TimeInterval
    let controller: WatchLyricsController

    static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.line == rhs.line,
              lhs.segments == rhs.segments,
              lhs.translation == rhs.translation,
              lhs.romaji == rhs.romaji,
              lhs.isActive == rhs.isActive,
              lhs.isPast == rhs.isPast,
              lhs.isAOD == rhs.isAOD else { return false }
        // Only the active row consumes playback sync state; inactive rows
        // must not re-render on every progress tick.
        guard lhs.isActive else { return true }
        return lhs.isPlaying == rhs.isPlaying
            && lhs.isPageVisible == rhs.isPageVisible
            && lhs.elapsedAtSync == rhs.elapsedAtSync
            && lhs.elapsedSyncDate == rhs.elapsedSyncDate
            && lhs.playbackDuration == rhs.playbackDuration
    }

    private var accessibilityText: String {
        var parts = [line.text]
        if let translation { parts.append(translation) }
        if let romaji { parts.append(romaji) }
        return parts.joined(separator: "，")
    }

    var body: some View {
        Group {
            if isActive && !isAOD {
                // Only the active line needs a display-linked clock. Keeping
                // the TimelineView here avoids rebuilding the whole lyric
                // ScrollView 30 times per second.
                TimelineView(.animation(
                    minimumInterval: 1.0 / 30.0,
                    paused: !isPlaying || !isPageVisible
                )) { context in
                    lineContent(playbackTime: livePlaybackTime(at: context.date))
                }
            } else {
                lineContent(playbackTime: elapsedAtSync)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityValue(isActive ? "当前唱句" : "")
        .accessibilityHint("轻点跳转到这句歌词")
    }

    @ViewBuilder
    private func lineContent(playbackTime: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if isActive && !isAOD && line.isSyllableSynced && !segments.isEmpty {
                wordKaraokeText(at: playbackTime)
            } else if isActive && !isAOD {
                lineRevealText(at: playbackTime)
            } else {
                Text(line.text)
                    .font(isActive ? .system(size: 16, weight: .bold) : .system(size: 14, weight: .semibold))
                    .foregroundStyle(isActive ? .white : Color.white.opacity(isPast ? 0.30 : 0.42))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let romaji {
                Text(romaji)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(isActive ? 0.72 : 0.34))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let translation {
                Text(translation)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(isActive ? 0.80 : 0.38))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .scaleEffect(isActive ? 1.03 : 1.0, anchor: .leading)
    }

    private func wordKaraokeText(at playbackTime: TimeInterval) -> Text {
        segments.reduce(Text("")) { partial, segment in
            let progress = controller.wordRevealProgress(for: segment, at: playbackTime)
            let opacity = 0.36 + 0.64 * progress
            return partial + Text(segment.text)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(Color.white.opacity(opacity))
        }
    }

    private func lineRevealText(at playbackTime: TimeInterval) -> some View {
        let progress = controller.lineRevealProgress(for: line, at: playbackTime)
        return Text(line.text)
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(
                LinearGradient(
                    stops: [
                        .init(color: .white, location: 0),
                        .init(color: .white, location: max(0.01, progress)),
                        .init(color: .white.opacity(0.40), location: min(1.0, progress + 0.08)),
                        .init(color: .white.opacity(0.40), location: 1.0)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .fixedSize(horizontal: false, vertical: true)
    }

    private func livePlaybackTime(at date: Date) -> TimeInterval {
        guard isPlaying else { return elapsedAtSync }
        let delta = max(0, min(date.timeIntervalSince(elapsedSyncDate), 1.0))
        let candidate = elapsedAtSync + delta
        if playbackDuration > 0 {
            return min(candidate, playbackDuration)
        }
        return candidate
    }
}
