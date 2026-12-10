import Foundation

/// The one way every platform's track turns into something playable, on both
/// iOS and macOS: the track's own platform, then imported sources and the
/// other platforms, then the platform's preview. Every step that fails leaves
/// a reason.
@MainActor
enum PlaybackSourceResolver {
    struct Official {
        var data: SongURLData?
        var error: Error?

        var isConnectivityFailure: Bool { error.map(ConnectivityFailure.matches) ?? false }
    }

    struct Resolution {
        var url: URL?
        /// The platform's answer, when its stream is the one to play.
        var data: SongURLData?
        var unblock: ResolvedAudioSource?
        var attemptedSources: Set<AudioSourceID> = []
        var failure: PlaybackFailure

        var isTrial: Bool { unblock == nil && data?.freeTrialInfo != nil }
    }

    /// Asks the track's own platform.
    static func official(_ track: Track) async -> Official {
        let settings = SettingsManager.shared
        do {
            return Official(data: try await NeteaseAPI.preferredSongURL(
                id: track.id, quality: settings.preferredPlaybackQuality,
                alwaysHighest: settings.alwaysHighestAudioQuality))
        } catch {
            return Official(error: error)
        }
    }

    /// - Parameter official: the platform's answer when the caller already has
    ///   it; pass a failed one to go straight to the other sources.
    static func resolve(_ track: Track, official known: Official? = nil,
                        excluding excluded: Set<AudioSourceID> = [],
                        purpose: UnblockResolver.Purpose = .playback) async -> Resolution {
        let official: Official
        if let known { official = known } else { official = await Self.official(track) }
        let url = official.data?.url.flatMap { track.playbackURL($0) }
        var failure = PlaybackFailure(platform: platformName(track), official: reason(official, url: url, track: track))
        if let url, official.data?.freeTrialInfo == nil {
            return Resolution(url: url, data: official.data, failure: failure)
        }
        let replacement = await UnblockResolver.resolve(
            track, quality: SettingsManager.shared.preferredPlaybackQuality,
            excluding: excluded, purpose: purpose)
        failure.sources = replacement.failures
        if let source = replacement.source {
            return Resolution(url: source.url, unblock: source,
                              attemptedSources: replacement.attemptedSources, failure: failure)
        }
        return Resolution(url: url, data: url == nil ? nil : official.data,
                          attemptedSources: replacement.attemptedSources, failure: failure)
    }

    static func platformName(_ track: Track) -> String {
        (track.platformSong.flatMap { MusicProvider(rawValue: $0.source.rawValue) } ?? .netease).name
    }

    private static func reason(_ official: Official, url: URL?, track: Track) -> String? {
        if let error = official.error { return PlaybackFailure.describe(error) }
        if official.data?.freeTrialInfo != nil { return String(localized: "仅提供试听片段") }
        guard url == nil else { return nil }
        if let reason = track.playability(privilege: nil, isLoggedIn: AccountStore.shared.isLoggedIn,
                                          vipType: AccountStore.shared.vipType).reason { return reason }
        if track.platformSong == nil {
            return NeteaseRefusal.describe(code: official.data?.code, fee: official.data?.fee ?? 0)
        }
        return String(localized: "没有返回播放地址")
    }
}
