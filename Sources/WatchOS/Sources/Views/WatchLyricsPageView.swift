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
    @State private var isUpdatingCrownProgrammatically = false
    @State private var lastElapsedSyncDate = Date()
    @State private var lastSyncedElapsed: TimeInterval = 0
    @State private var showOptionsSheet = false
    @State private var seekHapticTrigger = 0
    @State private var snapBackTrigger = 0

    private var isLyricsPageVisible: Bool {
        router.selectedPage == .nowPlaying && router.nowPlayingSubPage == .lyrics
    }

    private var maxLineIndex: Double {
        Double(max(lyrics.lines.count - 1, 0))
    }

    var body: some View {
        ZStack {
            WatchAmbientBackground(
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
            isManualScrolling = false
        }
    }

    // MARK: - Top Header & Translation / Romaji Menu

    private var lyricsHeaderBar: some View {
        HStack(spacing: 6) {
            Text(coordinator.currentTrack?.name ?? "歌词")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.72))
                .lineLimit(1)

            Spacer(minLength: 4)

            if isManualScrolling {
                Button("回到当前") {
                    snapBackToActiveLine()
                }
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.orange)
                .buttonStyle(.plain)
                .accessibilityLabel("回到当前歌词")
            }

            Button {
                showOptionsSheet = true
            } label: {
                Image(systemName: "captions.bubble")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle((lyrics.showTranslation || lyrics.showRomaji) ? .orange : .white.opacity(0.72))
                    .padding(5)
                    .background(Color.white.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("歌词显示选项")
            .accessibilityHint("切换翻译与罗马音显示")
        }
        .padding(.horizontal, 8)
        .padding(.top, 2)
        .padding(.bottom, 2)
    }

    // MARK: - Karaoke Lyrics Stream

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
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: isLuminanceReduced || !coordinator.isPlaying)) { context in
                let liveTime = interpolatedPlaybackTime(at: context.date)
                karaokeScrollView(playbackTime: liveTime)
            }
        }
    }

    private func karaokeScrollView(playbackTime: TimeInterval) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 11) {
                    Spacer(minLength: 28)

                    ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { index, line in
                        let isActive = lyrics.activeLineIDs.contains(line.id) || lyrics.highlightedLineID == line.id
                        let isPast = (lyrics.highlightedIndex ?? -1) > index

                        WatchKaraokeLyricLineRow(
                            line: line,
                            segments: lyrics.wordSegments(for: line),
                            translation: lyrics.translationText(for: line),
                            romaji: lyrics.romajiText(for: line),
                            playbackTime: playbackTime,
                            isActive: isActive,
                            isPast: isPast,
                            isAOD: isLuminanceReduced,
                            controller: lyrics
                        )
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
                .padding(.horizontal, 8)
            }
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
                guard !isUpdatingCrownProgrammatically, !lyrics.lines.isEmpty else { return }
                let targetIndex = min(max(Int(newValue.rounded()), 0), lyrics.lines.count - 1)
                isManualScrolling = true
                let targetID = lyrics.lines[targetIndex].id
                withAnimation(.easeOut(duration: 0.14)) {
                    proxy.scrollTo(targetID, anchor: .center)
                }
                scheduleAutoLockSnapBack(proxy: proxy)
            }
            .onChange(of: lyrics.highlightedLineID) { _, newLineID in
                guard !isManualScrolling, let newLineID else { return }
                syncCrownToHighlightedIndex()
                withAnimation(.easeInOut(duration: 0.28)) {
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
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) {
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
                .tint(.orange)
                .accessibilityHint(lyrics.hasTranslation ? "开启或关闭歌词翻译" : "当前歌曲暂无翻译")

                Toggle(isOn: $lyrics.showRomaji) {
                    Label("显示罗马音", systemImage: "textformat.abc")
                }
                .tint(.orange)
                .accessibilityHint(lyrics.hasRomaji ? "开启或关闭罗马音注音" : "当前歌曲暂无罗马音")
            }

            Section {
                HStack {
                    Text("同步模式")
                    Spacer()
                    Text(lyrics.hasWordTiming ? "逐字卡拉OK" : "逐行同步")
                        .foregroundStyle(.secondary)
                }
                .font(.caption2)
                .accessibilityElement(children: .combine)
            }
        }
        .navigationTitle("歌词选项")
    }

    // MARK: - Helpers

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

    private func interpolatedPlaybackTime(at date: Date) -> TimeInterval {
        guard coordinator.isPlaying, !coordinator.isBuffering, !isLuminanceReduced else {
            return coordinator.elapsed
        }
        let delta = max(0, min(date.timeIntervalSince(lastElapsedSyncDate), 1.0))
        let candidate = lastSyncedElapsed + delta
        if coordinator.duration > 0 {
            return min(candidate, coordinator.duration)
        }
        return candidate
    }

    private func syncCrownToHighlightedIndex() {
        guard let index = lyrics.highlightedIndex else { return }
        isUpdatingCrownProgrammatically = true
        crownLineValue = Double(index)
        Task { @MainActor in
            isUpdatingCrownProgrammatically = false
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
                withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) {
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

// MARK: - Word-by-Word Karaoke Line Row

private struct WatchKaraokeLyricLineRow: View {
    let line: TimedLyricLine
    let segments: [WatchLyricWordSegment]
    let translation: String?
    let romaji: String?
    let playbackTime: TimeInterval
    let isActive: Bool
    let isPast: Bool
    let isAOD: Bool
    let controller: WatchLyricsController

    private var accessibilityText: String {
        var parts = [line.text]
        if let translation { parts.append(translation) }
        if let romaji { parts.append(romaji) }
        return parts.joined(separator: "，")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if isActive && !isAOD && line.isSyllableSynced && !segments.isEmpty {
                wordKaraokeText
            } else if isActive && !isAOD {
                lineRevealText
            } else {
                Text(line.text)
                    .font(isActive ? .headline.weight(.bold) : .footnote.weight(.medium))
                    .foregroundStyle(isActive ? Color.orange : Color.white.opacity(isPast ? 0.34 : 0.56))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let romaji {
                Text(romaji)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(isActive ? 0.78 : 0.40))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let translation {
                Text(translation)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(isActive ? 0.86 : 0.46))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .scaleEffect(isActive ? 1.02 : 1.0, anchor: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityValue(isActive ? "当前唱句" : "")
        .accessibilityHint("轻点跳转到这句歌词")
    }

    private var wordKaraokeText: Text {
        segments.reduce(Text("")) { partial, segment in
            let progress = controller.wordRevealProgress(for: segment, at: playbackTime)
            let wordColor: Color
            if progress >= 0.99 {
                wordColor = Color.orange
            } else if progress > 0.01 {
                wordColor = Color(
                    red: 1.0,
                    green: 0.58 + 0.36 * (1.0 - progress),
                    blue: 0.14 + 0.78 * (1.0 - progress),
                    opacity: 0.60 + 0.40 * progress
                )
            } else {
                wordColor = Color.white.opacity(0.42)
            }
            return partial + Text(segment.text)
                .font(.headline.weight(progress > 0.25 ? .bold : .semibold))
                .foregroundColor(wordColor)
        }
    }

    private var lineRevealText: some View {
        let progress = controller.lineRevealProgress(for: line, at: playbackTime)
        return Text(line.text)
            .font(.headline.weight(.bold))
            .foregroundStyle(
                LinearGradient(
                    stops: [
                        .init(color: .orange, location: 0),
                        .init(color: .orange, location: max(0.01, progress)),
                        .init(color: .white.opacity(0.48), location: min(1.0, progress + 0.08)),
                        .init(color: .white.opacity(0.48), location: 1.0)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .fixedSize(horizontal: false, vertical: true)
    }
}
