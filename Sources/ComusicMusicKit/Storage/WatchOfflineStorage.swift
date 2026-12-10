import Foundation
import SQLite3

/// Persistent metadata for a single track stored offline for Apple Watch playback.
public struct WatchOfflineItem: Codable, Equatable, Identifiable, Sendable {
    public var id: Int { track.id }
    public let track: Track
    public let provider: MusicProvider
    public let quality: String
    public let format: OfflineAudioFormat
    public let byteCount: Int64
    public let duration: TimeInterval
    public var playlistIDs: Set<Int>
    public var isPinned: Bool
    public var lastPlayedAt: Date?
    public let addedAt: Date
    public var hasLyrics: Bool

    public init(
        track: Track,
        provider: MusicProvider? = nil,
        quality: String,
        format: OfflineAudioFormat,
        byteCount: Int64,
        duration: TimeInterval,
        playlistIDs: Set<Int> = [],
        isPinned: Bool = true,
        lastPlayedAt: Date? = nil,
        addedAt: Date = Date(),
        hasLyrics: Bool = false
    ) {
        self.track = track
        self.provider = provider ?? track.provider
        self.quality = quality
        self.format = format
        self.byteCount = byteCount
        self.duration = duration
        self.playlistIDs = playlistIDs
        self.isPinned = isPinned
        self.lastPlayedAt = lastPlayedAt
        self.addedAt = addedAt
        self.hasLyrics = hasLyrics
    }

    public func makeDescriptor() -> OfflineAudioDescriptor {
        let identity = OfflineAudioIdentity(
            accountScope: "watch:\(provider.rawValue)",
            trackID: track.id,
            source: provider.rawValue,
            quality: quality,
            format: format,
            contentMD5: ""
        )
        return OfflineAudioDescriptor(identity: identity, byteCount: byteCount, duration: max(duration, 0.1))
    }
}

/// SQLite-backed offline storage for all 5 `MusicProvider` sources under
/// `ComusicPaths.applicationSupport/WatchOffline/` (`isExcludedFromBackup = true`).
///
/// Guarantees:
/// - Never stores files in `Caches/` or `QishuiAudio.directory`.
/// - Supports APFS copy-on-write (`copyItem`) imports so Qishui decrypted tracks can be saved
///   before `discardWatchPreparation`.
/// - `acquireOfflinePlayback` returns a lease whose release NEVER deletes an active offline file.
/// - Enforces configurable storage quotas with LRU eviction of unpinned tracks only.
public actor WatchOfflineStore {
    public static let defaultMinimumFreeBytes: Int64 = 256_000_000

    public nonisolated let directory: URL
    private let minimumFreeBytes: Int64
    private let validateAudio: @Sendable (URL, OfflineAudioDescriptor) async throws -> Void
    private let freeSpace: @Sendable (URL) throws -> Int64

    private var database: WatchOfflineDatabase?
    private var activeLeases: [UUID: Int] = [:]
    private var pendingDeletion: Set<Int> = []

    public init(
        directory: URL = ComusicPaths.applicationSupport.appendingPathComponent("WatchOffline", isDirectory: true),
        minimumFreeBytes: Int64 = WatchOfflineStore.defaultMinimumFreeBytes,
        validateAudio: @escaping @Sendable (URL, OfflineAudioDescriptor) async throws -> Void = { url, descriptor in
            try await Task.detached(priority: .utility) {
                try OfflineAudioValidator.validate(url: url, descriptor: descriptor)
            }.value
        },
        freeSpace: @escaping @Sendable (URL) throws -> Int64 = { url in
            let values = try FileManager.default.attributesOfFileSystem(forPath: url.path)
            guard let free = values[.systemFreeSize] as? NSNumber else {
                throw OfflineAudioError.insufficientSpace
            }
            return free.int64Value
        }
    ) {
        self.directory = directory
        self.minimumFreeBytes = minimumFreeBytes
        self.validateAudio = validateAudio
        self.freeSpace = freeSpace
    }

    // MARK: - Queries

    public func allItems() throws -> [WatchOfflineItem] {
        let db = try preparedDatabase()
        return try db.allItems().filter { !pendingDeletion.contains($0.id) }
    }

    public func item(trackID: Int) throws -> WatchOfflineItem? {
        guard !pendingDeletion.contains(trackID) else { return nil }
        return try preparedDatabase().item(trackID: trackID)
    }

    public func totalUsedBytes() throws -> Int64 {
        try allItems().reduce(0) { $0 + $1.byteCount }
    }

    public func audioFileURL(for item: WatchOfflineItem) -> URL {
        audioURL(trackID: item.id, format: item.format)
    }

    public func lyrics(for trackID: Int) -> LyricResponse? {
        let url = lyricsURL(trackID: trackID)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(LyricResponse.self, from: data)
    }

    // MARK: - Import & Save

    /// Imports an audio file into `WatchOffline/audio/`, validates it, optionally saves lyrics,
    /// and enforces `storageLimit`.
    ///
    /// Pass `copySource: true` for Qishui decrypted temp files so APFS copy-on-write clones the
    /// file safely without touching `QishuiAudio.directory`.
    @discardableResult
    public func importAudio(
        from sourceURL: URL,
        track: Track,
        provider: MusicProvider? = nil,
        quality: String,
        format: OfflineAudioFormat,
        duration: TimeInterval,
        lyrics: LyricResponse? = nil,
        playlistID: Int? = nil,
        isPinned: Bool = true,
        copySource: Bool = true,
        storageLimit: WatchStorageLimit = .twoGB,
        now: Date = Date()
    ) async throws -> WatchOfflineItem {
        let db = try preparedDatabase()
        try makeDirectory(audioDirectory)
        try makeDirectory(stagingDirectory)
        try makeDirectory(lyricsDirectory)

        let attrs = try sourceURL.resourceValues(forKeys: [.fileSizeKey])
        guard let rawSize = attrs.fileSize, rawSize > 0 else {
            throw OfflineAudioError.incomplete
        }
        let byteCount = Int64(rawSize)
        if minimumFreeBytes > 0 {
            let free = try freeSpace(directory)
            guard free - byteCount >= minimumFreeBytes else {
                throw OfflineAudioError.insufficientSpace
            }
        }

        let resolvedProvider = provider ?? track.provider
        let resolvedDuration = duration > 0 ? duration : max(track.duration, 1)
        let identity = OfflineAudioIdentity(
            accountScope: "watch:\(resolvedProvider.rawValue)",
            trackID: track.id,
            source: resolvedProvider.rawValue,
            quality: quality.isEmpty ? AudioQuality.standard.rawValue : quality,
            format: format,
            contentMD5: ""
        )
        let descriptor = OfflineAudioDescriptor(identity: identity, byteCount: byteCount, duration: resolvedDuration)
        try descriptor.validateForWatch()

        let staging = stagingDirectory.appendingPathComponent("\(track.id)-\(UUID().uuidString).\(format.rawValue)")
        defer { try? FileManager.default.removeItem(at: staging) }

        if copySource {
            try FileManager.default.copyItem(at: sourceURL, to: staging)
        } else {
            do {
                try FileManager.default.moveItem(at: sourceURL, to: staging)
            } catch {
                try FileManager.default.copyItem(at: sourceURL, to: staging)
                try? FileManager.default.removeItem(at: sourceURL)
            }
        }

        try await validateAudio(staging, descriptor)

        let destination = audioURL(trackID: track.id, format: format)
        if let existing = try db.item(trackID: track.id), existing.format != format {
            let oldURL = audioURL(trackID: existing.id, format: existing.format)
            if FileManager.default.fileExists(atPath: oldURL.path) {
                try? FileManager.default.removeItem(at: oldURL)
            }
        }
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: staging, to: destination)
        try protect(destination)

        var playlistIDs = (try db.item(trackID: track.id))?.playlistIDs ?? []
        if let playlistID {
            playlistIDs.insert(playlistID)
        }
        let existingPinned = (try db.item(trackID: track.id))?.isPinned ?? false
        let existingLastPlayed = (try db.item(trackID: track.id))?.lastPlayedAt
        var hasLyrics = (try db.item(trackID: track.id))?.hasLyrics ?? false
        if let lyrics {
            try writeLyrics(lyrics, trackID: track.id)
            hasLyrics = true
        }

        pendingDeletion.remove(track.id)
        let item = WatchOfflineItem(
            track: track,
            provider: resolvedProvider,
            quality: identity.quality,
            format: format,
            byteCount: byteCount,
            duration: resolvedDuration,
            playlistIDs: playlistIDs,
            isPinned: isPinned || existingPinned,
            lastPlayedAt: existingLastPlayed,
            addedAt: now,
            hasLyrics: hasLyrics
        )
        try db.save(item)
        try enforceQuota(limit: storageLimit)
        return item
    }

    public func saveLyrics(_ lyrics: LyricResponse, for trackID: Int) throws {
        let db = try preparedDatabase()
        try makeDirectory(lyricsDirectory)
        try writeLyrics(lyrics, trackID: trackID)
        if var existing = try db.item(trackID: trackID), !existing.hasLyrics {
            existing.hasLyrics = true
            try db.save(existing)
        }
    }

    // MARK: - Safe Playback Leases

    /// Acquires a read-only playback lease for an offline track and updates `lastPlayedAt`.
    public func acquirePlaybackLease(trackID: Int, now: Date = Date()) throws -> OfflinePlaybackLease? {
        guard !pendingDeletion.contains(trackID) else { return nil }
        let db = try preparedDatabase()
        guard var item = try db.item(trackID: trackID) else { return nil }
        let fileURL = audioURL(trackID: item.id, format: item.format)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            try db.remove(trackID: trackID)
            return nil
        }
        item.lastPlayedAt = now
        try db.save(item)
        let token = UUID()
        activeLeases[token] = trackID
        return OfflinePlaybackLease(token: token, descriptor: item.makeDescriptor(), url: fileURL)
    }

    /// Releases an active offline playback lease.
    ///
    /// NEVER deletes the offline audio file unless the user explicitly requested deletion
    /// while that track was playing.
    public func releasePlaybackLease(_ lease: OfflinePlaybackLease) throws {
        guard let trackID = activeLeases.removeValue(forKey: lease.token) else { return }
        guard pendingDeletion.contains(trackID), !activeLeases.values.contains(trackID) else { return }
        pendingDeletion.remove(trackID)
        try deleteFilesAndRecord(trackID: trackID)
    }

    // MARK: - Deletion & LRU Quota Eviction

    public func removeTrack(trackID: Int) throws {
        if activeLeases.values.contains(trackID) {
            pendingDeletion.insert(trackID)
            return
        }
        try deleteFilesAndRecord(trackID: trackID)
    }

    public func removePlaylist(playlistID: Int) throws {
        let db = try preparedDatabase()
        for var item in try db.allItems() where item.playlistIDs.contains(playlistID) {
            item.playlistIDs.remove(playlistID)
            if item.playlistIDs.isEmpty {
                try removeTrack(trackID: item.id)
            } else {
                try db.save(item)
            }
        }
    }

    @discardableResult
    public func clearUnpinned() throws -> Int {
        let db = try preparedDatabase()
        var removed = 0
        for item in try db.allItems() where !item.isPinned {
            guard !activeLeases.values.contains(item.id) else { continue }
            try deleteFilesAndRecord(trackID: item.id)
            removed += 1
        }
        return removed
    }

    public func setPinned(_ pinned: Bool, for trackID: Int) throws {
        let db = try preparedDatabase()
        guard var item = try db.item(trackID: trackID) else { return }
        item.isPinned = pinned
        try db.save(item)
    }

    /// Evicts the least-recently-played unpinned tracks until total used bytes fit within `limit`.
    /// Pinned tracks and tracks with active playback leases are never evicted.
    @discardableResult
    public func enforceQuota(limit: WatchStorageLimit) throws -> [Int] {
        guard let maxBytes = limit.maxBytes else { return [] }
        return try enforceQuota(maxBytes: maxBytes)
    }

    /// Evicts the least-recently-played unpinned tracks until total used bytes <= `maxBytes`.
    @discardableResult
    public func enforceQuota(maxBytes: Int64) throws -> [Int] {
        guard maxBytes >= 0 else { return [] }
        let db = try preparedDatabase()
        let items = try db.allItems().filter { !pendingDeletion.contains($0.id) }
        var total = items.reduce(Int64(0)) { $0 + $1.byteCount }
        guard total > maxBytes else { return [] }

        let evictable = items
            .filter { !$0.isPinned && !activeLeases.values.contains($0.id) }
            .sorted { lhs, rhs in
                let lhsDate = lhs.lastPlayedAt ?? lhs.addedAt
                let rhsDate = rhs.lastPlayedAt ?? rhs.addedAt
                if lhsDate != rhsDate { return lhsDate < rhsDate }
                return lhs.id < rhs.id
            }

        var evicted: [Int] = []
        for candidate in evictable {
            guard total > maxBytes else { break }
            try deleteFilesAndRecord(trackID: candidate.id)
            total -= candidate.byteCount
            evicted.append(candidate.id)
        }
        return evicted
    }

    // MARK: - Private Helpers

    private var audioDirectory: URL { directory.appendingPathComponent("audio", isDirectory: true) }
    private var stagingDirectory: URL { directory.appendingPathComponent("staging", isDirectory: true) }
    private var lyricsDirectory: URL { directory.appendingPathComponent("lyrics", isDirectory: true) }

    private func audioURL(trackID: Int, format: OfflineAudioFormat) -> URL {
        audioDirectory.appendingPathComponent("\(trackID).\(format.rawValue)")
    }

    private func lyricsURL(trackID: Int) -> URL {
        lyricsDirectory.appendingPathComponent("\(trackID).json")
    }

    private func writeLyrics(_ lyrics: LyricResponse, trackID: Int) throws {
        let data = try JSONEncoder().encode(lyrics)
        let url = lyricsURL(trackID: trackID)
        try data.write(to: url, options: .atomic)
        try protect(url)
    }

    private func deleteFilesAndRecord(trackID: Int) throws {
        let db = try preparedDatabase()
        if let item = try db.item(trackID: trackID) {
            let audio = audioURL(trackID: item.id, format: item.format)
            if FileManager.default.fileExists(atPath: audio.path) {
                try FileManager.default.removeItem(at: audio)
            }
        }
        let lyric = lyricsURL(trackID: trackID)
        if FileManager.default.fileExists(atPath: lyric.path) {
            try? FileManager.default.removeItem(at: lyric)
        }
        try db.remove(trackID: trackID)
    }

    private func preparedDatabase() throws -> WatchOfflineDatabase {
        if let database { return database }
        try makeDirectory(directory)
        let db = try WatchOfflineDatabase(url: directory.appendingPathComponent("watch-offline.sqlite"))
        database = db
        return db
    }

    private func makeDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try protect(url)
    }

    private func protect(_ url: URL) throws {
        var mutable = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try mutable.setResourceValues(values)
        #if os(iOS) || os(watchOS)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
        #endif
    }
}

// MARK: - Dedicated SQLite Table for Watch Offline Assets

private final class WatchOfflineDatabase {
    private var handle: OpaquePointer?
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(url: URL) throws {
        guard sqlite3_open(url.path, &handle) == SQLITE_OK else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Cannot open watch offline index"
            sqlite3_close(handle)
            handle = nil
            throw OfflineAudioError.database(message)
        }
        sqlite3_busy_timeout(handle, 5_000)
        try execute("PRAGMA journal_mode=WAL")
        try execute("PRAGMA synchronous=FULL")
        try execute("""
            CREATE TABLE IF NOT EXISTS watch_assets (
                track_id INTEGER PRIMARY KEY,
                provider TEXT NOT NULL,
                is_pinned INTEGER NOT NULL,
                last_played REAL,
                added_at REAL NOT NULL,
                byte_count INTEGER NOT NULL,
                payload BLOB NOT NULL
            )
            """)
        try execute("CREATE INDEX IF NOT EXISTS watch_assets_evict ON watch_assets(is_pinned, last_played, added_at)")
    }

    deinit {
        sqlite3_close(handle)
    }

    func save(_ item: WatchOfflineItem) throws {
        let data = try JSONEncoder().encode(item)
        try statement("""
            INSERT INTO watch_assets (track_id, provider, is_pinned, last_played, added_at, byte_count, payload)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(track_id) DO UPDATE SET
                provider=excluded.provider,
                is_pinned=excluded.is_pinned,
                last_played=excluded.last_played,
                added_at=excluded.added_at,
                byte_count=excluded.byte_count,
                payload=excluded.payload
            """) { stmt in
            guard sqlite3_bind_int64(stmt, 1, Int64(item.id)) == SQLITE_OK else { throw failure() }
            try bind(item.provider.rawValue, to: stmt, at: 2)
            guard sqlite3_bind_int(stmt, 3, item.isPinned ? 1 : 0) == SQLITE_OK else { throw failure() }
            if let lastPlayed = item.lastPlayedAt {
                guard sqlite3_bind_double(stmt, 4, lastPlayed.timeIntervalSince1970) == SQLITE_OK else { throw failure() }
            } else {
                guard sqlite3_bind_null(stmt, 4) == SQLITE_OK else { throw failure() }
            }
            guard sqlite3_bind_double(stmt, 5, item.addedAt.timeIntervalSince1970) == SQLITE_OK else { throw failure() }
            guard sqlite3_bind_int64(stmt, 6, item.byteCount) == SQLITE_OK else { throw failure() }
            let blobStatus = data.withUnsafeBytes {
                sqlite3_bind_blob(stmt, 7, $0.baseAddress, Int32($0.count), transient)
            }
            guard blobStatus == SQLITE_OK, sqlite3_step(stmt) == SQLITE_DONE else { throw failure() }
        }
    }

    func item(trackID: Int) throws -> WatchOfflineItem? {
        try statement("SELECT payload FROM watch_assets WHERE track_id=?") { stmt in
            guard sqlite3_bind_int64(stmt, 1, Int64(trackID)) == SQLITE_OK else { throw failure() }
            let step = sqlite3_step(stmt)
            if step == SQLITE_DONE { return nil }
            guard step == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 0) else { throw failure() }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))
            return try JSONDecoder().decode(WatchOfflineItem.self, from: data)
        }
    }

    func allItems() throws -> [WatchOfflineItem] {
        try statement("SELECT payload FROM watch_assets ORDER BY added_at DESC") { stmt in
            var rows: [WatchOfflineItem] = []
            while true {
                let step = sqlite3_step(stmt)
                if step == SQLITE_DONE { return rows }
                guard step == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 0) else { throw failure() }
                let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))
                rows.append(try JSONDecoder().decode(WatchOfflineItem.self, from: data))
            }
        }
    }

    func remove(trackID: Int) throws {
        try statement("DELETE FROM watch_assets WHERE track_id=?") { stmt in
            guard sqlite3_bind_int64(stmt, 1, Int64(trackID)) == SQLITE_OK else { throw failure() }
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure() }
        }
    }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }

    private func bind(_ text: String, to stmt: OpaquePointer, at index: Int32) throws {
        guard sqlite3_bind_text(stmt, index, text, -1, transient) == SQLITE_OK else { throw failure() }
    }

    private func statement<T>(_ sql: String, _ body: (OpaquePointer) throws -> T) throws -> T {
        var pointer: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &pointer, nil) == SQLITE_OK, let pointer else { throw failure() }
        defer { sqlite3_finalize(pointer) }
        return try body(pointer)
    }

    private func failure() -> OfflineAudioError {
        .database(handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Watch offline index is closed")
    }
}
