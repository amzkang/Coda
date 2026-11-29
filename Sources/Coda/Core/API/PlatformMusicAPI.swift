import CryptoKit
import Foundation

/// Converts Kugou Concept Edition models into unified UI models and keeps a local catalog
/// mapping stable negative IDs to Kugou metadata.
@MainActor
final class PlatformMusicAPI {
    static let shared = PlatformMusicAPI()

    struct Catalog: Codable, Sendable {
        var songs: [Int: ProviderSong] = [:]
        var playlists: [Int: ProviderPlaylist] = [:]
        var artists: [Int: ProviderArtist] = [:]
        var albums: [Int: ProviderAlbum] = [:]
        var charts: Set<Int> = []
        var pendingCreated: [Int: ProviderPlaylist]? = nil
        var pendingDeleted: [String: Set<Int>]? = nil
    }

    private let url = CodaPaths.applicationSupport.appendingPathComponent("platform-catalog.json")
    private var loadedCatalog: Catalog?
    private var catalogLoad: Task<Catalog, Never>?
    private let catalogWriter = DispatchQueue(label: "com.amzkang.musicgo.platform-catalog", qos: .utility)
    private var saveTask: Task<Void, Never>?
    private var saveAfter: ContinuousClock.Instant = .now

    private init() {}

    private nonisolated static func readCatalog(at url: URL) -> Catalog {
        guard let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode(Catalog.self, from: data) else { return Catalog() }
        return saved
    }

    private func prepareCatalog() async {
        guard loadedCatalog == nil else { return }
        let load = catalogLoad ?? Task.detached(priority: .utility) { [url] in Self.readCatalog(at: url) }
        catalogLoad = load
        let saved = await load.value
        if loadedCatalog == nil { loadedCatalog = saved }
        catalogLoad = nil
    }

    private var catalog: Catalog {
        get {
            if loadedCatalog == nil { loadedCatalog = Self.readCatalog(at: url) }
            return loadedCatalog!
        }
        _modify {
            if loadedCatalog == nil { loadedCatalog = Self.readCatalog(at: url) }
            yield &loadedCatalog!
        }
    }

    nonisolated static func identifier(provider: MusicProvider = .kugou, kind: String, value: String) -> Int {
        let digest = SHA256.hash(data: Data("\(provider.rawValue):\(kind):\(value)".utf8))
        let number = digest.prefix(7).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return -Int(number + 1)
    }

    var provider: MusicProvider { .kugou }

    private func persist() {
        saveAfter = .now + .milliseconds(500)
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            guard let self else { return }
            repeat {
                do { try await Task.sleep(until: self.saveAfter, clock: .continuous) }
                catch { self.saveTask = nil; return }
            } while ContinuousClock.now < self.saveAfter
            self.saveTask = nil
            self.catalogWriter.async { [url = self.url, snapshot = self.catalog] in
                do {
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
                } catch {}
            }
        }
    }

    static func decode<T: Decodable>(_ type: T.Type = T.self, _ object: [String: Any]) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: object))
    }

    func register(_ song: ProviderSong) throws -> Track {
        let handles = [song.kugouHash?.lowercased(), song.kugouAlbumAudioId]
        let value = handles.compactMap { $0 }.first(where: { !$0.isEmpty }) ?? String(song.id)
        let cloud = song.kugouCloud
        let id = Self.identifier(provider: .kugou, kind: cloud == nil ? "song" : "cloud",
                                 value: cloud.map { "\($0.ownerID):\($0.fileID):\(value)" } ?? value)
        registerKugouReferences(song)
        catalog.songs[id] = Self.preferredPlaybackMetadata(cached: catalog.songs[id], incoming: song)
        persist()
        let (artists, album) = Self.kugouReferences(song)
        return Track(id: id, song: song, artists: artists, album: album)
    }

    nonisolated static func kugouReferences(_ song: ProviderSong) -> ([ArtistRef], AlbumRef) {
        let artists = song.artists.split(separator: "/").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.map {
            ArtistRef(id: identifier(provider: .kugou, kind: "artist", value: $0), name: $0)
        }
        let value = song.kugouAlbumId.flatMap { $0.isEmpty || $0 == "0" ? nil : $0 } ?? "name:\(song.artists):\(song.album)"
        let album = AlbumRef(id: song.album.isEmpty ? 0 : identifier(provider: .kugou, kind: "album", value: value), name: song.album, picUrl: song.coverURL?.absoluteString)
        return (artists, album)
    }

    private func registerKugouReferences(_ song: ProviderSong) {
        let (artists, album) = Self.kugouReferences(song)
        for artist in artists where catalog.artists[artist.id] == nil {
            catalog.artists[artist.id] = ProviderArtist(id: artist.name, name: artist.name, coverURL: nil, source: .kugou)
        }
        if album.id != 0, catalog.albums[album.id] == nil {
            catalog.albums[album.id] = ProviderAlbum(id: song.kugouAlbumId ?? "", name: album.name, artistName: song.artists, coverURL: song.coverURL, source: .kugou)
        }
    }

    func restore(_ track: Track) {
        guard let song = track.platformSong else { return }
        registerKugouReferences(song)
        catalog.songs[track.id] = Self.preferredPlaybackMetadata(cached: catalog.songs[track.id], incoming: song)
    }

    static func preferredPlaybackMetadata(cached: ProviderSong?, incoming: ProviderSong) -> ProviderSong {
        guard let cached,
              cached.kugouCloud == incoming.kugouCloud,
              cached.kugouHash?.lowercased() == incoming.kugouHash?.lowercased(),
              cached.kugouHash?.isEmpty == false,
              cached.name == incoming.name, cached.artists == incoming.artists,
              cached.kugouAlbumId == incoming.kugouAlbumId else { return incoming }
        let cachedCount = KugouMusicAPI.metadataQualities(cached).count
        let incomingCount = KugouMusicAPI.metadataQualities(incoming).count
        return cachedCount > incomingCount ? cached : incoming
    }

    func song(_ id: Int) throws -> ProviderSong {
        guard let song = catalog.songs[id] else { throw MusicProviderError.missingTrack }
        return song
    }

    func tracks(_ songs: [ProviderSong]) throws -> [Track] { try songs.map(register) }

    func playlist(_ item: ProviderPlaylist, owned: Bool = false, liked: Bool = false, chart: Bool = false) throws -> PlaylistSummary {
        let id = Self.identifier(provider: .kugou, kind: chart ? "chart" : "playlist", value: String(item.id))
        catalog.playlists[id] = item
        if chart { catalog.charts.insert(id) }
        persist()
        var object: [String: Any] = ["id": id, "name": item.name, "coverImgUrl": item.coverURL?.absoluteString ?? "",
            "trackCount": item.trackCount, "specialType": liked ? 5 : 0]
        object["subscribed"] = item.isSubscribed ?? false
        if (item.isOwned ?? owned), let profile = AccountStore.shared.profile {
            object["creator"] = ["userId": profile.userId, "nickname": profile.nickname]
        }
        return try Self.decode(PlaylistSummary.self, object)
    }

    func recommendedPlaylists(limit: Int = 30) async throws -> [PlaylistSummary] {
        let ticket = MusicProviderContext.shared.ticket
        let items = try await KugouMusicAPI.shared.recommendPlaylists(limit: limit)
        try MusicProviderContext.shared.check(ticket)
        return try items.map { try playlist($0) }
    }

    func kugouSortedPlaylists(_ sort: KugouMusicAPI.PlaylistSort) async throws -> [PlaylistSummary] {
        let ticket = MusicProviderContext.shared.ticket
        let items = try await KugouMusicAPI.shared.sortedPlaylists(sort)
        try MusicProviderContext.shared.check(ticket)
        return try items.map { try playlist($0) }
    }

    func topLists() async throws -> [ToplistItem] {
        let ticket = MusicProviderContext.shared.ticket
        let items = try await KugouMusicAPI.shared.topLists().map {
            ProviderPlaylist(id: $0.id, name: $0.name, coverURL: $0.coverURL, source: .kugou)
        }
        await prepareCatalog()
        try MusicProviderContext.shared.check(ticket)
        return try items.map { item in
            let mapped = try playlist(item, chart: true)
            return try Self.decode(ToplistItem.self, ["id": mapped.id, "name": mapped.name, "coverImgUrl": mapped.coverURL ?? ""])
        }
    }

    func userPlaylists() async throws -> [PlaylistSummary] {
        let ticket = MusicProviderContext.shared.ticket
        var items = try await KugouMusicAPI.shared.userPlaylists()
        try MusicProviderContext.shared.check(ticket)
        let ownerID = KugouMusicAuth.shared.userId
        items = reconcileCreatedPlaylists(remote: items, ownerID: ownerID)
        let key = "kugou:\(ownerID)"
        let pending = catalog.pendingDeleted?[key] ?? []
        let reconciled = Self.reconcileDeletedPlaylists(remote: items, pending: pending)
        items = reconciled.visible
        var deleted = catalog.pendingDeleted ?? [:]; deleted[key] = reconciled.remaining; catalog.pendingDeleted = deleted
        return try items.map {
            try playlist($0, owned: true, liked: isFavoritesPlaylist($0))
        }
    }

    private func reconcileCreatedPlaylists(remote: [ProviderPlaylist], ownerID: String) -> [ProviderPlaylist] {
        let pending = catalog.pendingCreated ?? [:]
        let merged = Self.mergePendingPlaylists(remote: remote, pending: pending, ownerID: ownerID)
        catalog.pendingCreated = merged.remaining
        return merged.visible
    }

    private func isFavoritesPlaylist(_ item: ProviderPlaylist) -> Bool {
        ["我喜欢", "我的喜欢", "我喜欢的音乐", "喜欢的音乐"].contains(item.name)
    }

    func playlistDetail(id: Int) async throws -> NeteaseAPI.PlaylistDetailResponse {
        let ticket = MusicProviderContext.shared.ticket
        await prepareCatalog()
        try MusicProviderContext.shared.check(ticket)
        guard var item = catalog.playlists[id] else { throw MusicProviderError.missingTrack }
        if !catalog.charts.contains(id),
           item.ownerID != KugouMusicAuth.shared.userId,
           catalog.playlists.values.contains(where: { $0.isSubscribed == true && $0.ownerID == KugouMusicAuth.shared.userId }),
           let resolved = try? await KugouMusicAPI.shared.collectionSource(item) {
            try MusicProviderContext.shared.check(ticket)
            item = resolved
            item.isSubscribed = collectedKugouPlaylist(for: resolved) != nil
        }
        let songs: [ProviderSong]
        if catalog.charts.contains(id) {
            songs = try await KugouMusicAPI.shared.rankSongs(rankID: item.id)
        } else {
            songs = try await KugouMusicAPI.shared.playlistSongs(playlist: item)
        }
        try MusicProviderContext.shared.check(ticket)
        let mapped = try tracks(songs)
        let liked = isFavoritesPlaylist(item)
        let owned = item.isOwned == true || item.ownerID == KugouMusicAuth.shared.userId
        var detail = PlaylistDetail(summary: try playlist(item, owned: owned, liked: liked, chart: catalog.charts.contains(id)))
        detail.tracks = mapped
        detail.trackIds = mapped.map { TrackIDRef(id: $0.id) }
        detail.trackCount = mapped.count
        return .init(playlist: detail, privileges: nil)
    }

    func restoredPlaySource(_ source: PlaySource) -> PlaySource { source }

    func toplistPreviewTracks(id: Int) async throws -> (tracks: [Track], previousRanks: [Int: Int], growthRatios: [Int: Double]) {
        (Array(try await playlistDetail(id: id).playlist.tracks.prefix(10)), [:], [:])
    }

    func recommendations(fm: Bool = false) async throws -> [Track] {
        let ticket = MusicProviderContext.shared.ticket
        let songs = try await (fm ? KugouMusicAPI.shared.personalFM() : KugouMusicAPI.shared.everydayRecommend())
        try MusicProviderContext.shared.check(ticket)
        return try tracks(songs)
    }

    private func registerProviderAlbums(_ items: [ProviderAlbum]) throws -> [AlbumSummary] {
        let result = try items.map { item in
            let id = Self.identifier(provider: .kugou, kind: "album", value: item.id)
            catalog.albums[id] = item
            return try Self.decode(AlbumSummary.self, ["id": id, "name": item.name, "artist": ["name": item.artistName],
                "picUrl": item.coverURL?.absoluteString ?? "", "size": item.trackCount ?? 0, "publishTime": item.releaseDateMS ?? 0])
        }
        persist()
        return result
    }

    private func registerProviderArtists(_ items: [ProviderArtist]) throws -> [ArtistSummary] {
        let result = try items.map { item in
            let id = Self.identifier(provider: .kugou, kind: "artist", value: item.id)
            catalog.artists[id] = item
            return try Self.decode(ArtistSummary.self, ["id": id, "name": item.name, "picUrl": item.coverURL?.absoluteString ?? ""])
        }
        persist()
        return result
    }

    func kugouNewAlbums(limit: Int, offset: Int) async throws -> [AlbumSummary] {
        guard offset == 0 else { return [] }
        let ticket = MusicProviderContext.shared.ticket
        let items = try await KugouMusicAPI.shared.newAlbums(limit: limit)
        try MusicProviderContext.shared.check(ticket)
        return try registerProviderAlbums(items)
    }

    func kugouSingers(limit: Int) async throws -> [ArtistSummary] {
        let ticket = MusicProviderContext.shared.ticket
        let items = try await KugouMusicAPI.shared.hotSingers(limit: limit)
        try MusicProviderContext.shared.check(ticket)
        return try registerProviderArtists(items)
    }

    func favorites() async throws -> [Track] {
        let lists = try await userPlaylists()
        guard let liked = lists.first(where: \.isLikedSongsList) else { return [] }
        return try await playlistDetail(id: liked.id).playlist.tracks
    }

    func like(id: Int, liked: Bool) async throws {
        let item = try song(id)
        let ticket = MusicProviderContext.shared.ticket
        let list = try await kugouLikedList()
        if liked { try await KugouMusicAPI.shared.addSongs(listID: list.id, songs: [item]) }
        else { try await KugouMusicAPI.shared.deleteSongs(listID: list.id, songs: [item]) }
        try MusicProviderContext.shared.check(ticket)
    }

    func search(_ keyword: String, type: NeteaseAPI.SearchType, limit: Int, offset: Int) async throws -> NeteaseAPI.SearchResult {
        let ticket = MusicProviderContext.shared.ticket
        var songs: [Track]?, artists: [ArtistSummary]?, albums: [AlbumSummary]?
        switch type {
        case .songs:
            let items = try await KugouMusicAPI.shared.searchSongs(keyword: keyword, limit: limit + offset)
            try MusicProviderContext.shared.check(ticket)
            songs = try tracks(Array(items.dropFirst(offset).prefix(limit)))
        case .artists:
            let items = try await KugouMusicAPI.shared.searchArtists(keyword: keyword, limit: limit + offset)
            try MusicProviderContext.shared.check(ticket)
            artists = try items.dropFirst(offset).prefix(limit).map { item in
                let id = Self.identifier(provider: .kugou, kind: "artist", value: item.id)
                catalog.artists[id] = item
                return try Self.decode(ArtistSummary.self, ["id": id, "name": item.name, "picUrl": item.coverURL?.absoluteString ?? ""])
            }
        case .albums:
            let items = try await KugouMusicAPI.shared.searchAlbums(keyword: keyword, limit: limit + offset)
            try MusicProviderContext.shared.check(ticket)
            albums = try items.dropFirst(offset).prefix(limit).map { item in
                let id = Self.identifier(provider: .kugou, kind: "album", value: item.id)
                catalog.albums[id] = item
                return try Self.decode(AlbumSummary.self, ["id": id, "name": item.name, "artist": ["name": item.artistName], "picUrl": item.coverURL?.absoluteString ?? "", "size": item.trackCount ?? 0, "subType": item.releaseType ?? ""])
            }
        case .playlists:
            let pageSize = min(max(limit, 1), 30)
            let items = try await KugouMusicAPI.shared.searchPlaylists(keyword: keyword, page: offset / pageSize + 1, limit: pageSize)
            try MusicProviderContext.shared.check(ticket)
            persist()
            return .init(songs: nil, albums: nil, artists: nil, playlists: try items.map { try playlist($0) },
                         songCount: nil, albumCount: nil, artistCount: nil, playlistCount: nil)
        }
        persist()
        return .init(songs: songs, albums: albums, artists: artists, playlists: nil, songCount: nil, albumCount: nil, artistCount: nil, playlistCount: nil)
    }

    func artist(id: Int) async throws -> NeteaseAPI.ArtistResponse {
        for song in Array(catalog.songs.values) { registerKugouReferences(song) }
        guard var item = catalog.artists[id] else { throw MusicProviderError.missingTrack }
        let ticket = MusicProviderContext.shared.ticket
        if Int(item.id) == nil || item.coverURL == nil {
            let candidates = try await KugouMusicAPI.shared.searchArtists(keyword: item.name)
            try MusicProviderContext.shared.check(ticket)
            if let resolved = candidates.first(where: { ($0.id == item.id || $0.name.localizedCaseInsensitiveCompare(item.name) == .orderedSame) && Int($0.id) != nil && $0.coverURL != nil }) {
                item = resolved
                catalog.artists[id] = resolved
                persist()
            }
        }
        var songs: [ProviderSong]
        if Int(item.id) == nil {
            songs = try await KugouMusicAPI.shared.searchSongs(keyword: item.name, limit: 100).filter {
                Self.kugouReferences($0).0.contains { $0.name.localizedCaseInsensitiveCompare(item.name) == .orderedSame }
            }
        } else {
            songs = try await KugouMusicAPI.shared.artistSongs(authorID: item.id)
        }
        if songs.isEmpty {
            songs = try await KugouMusicAPI.shared.searchSongs(keyword: item.name, limit: 100).filter {
                Self.kugouReferences($0).0.contains { $0.name.localizedCaseInsensitiveCompare(item.name) == .orderedSame }
            }
        }
        try MusicProviderContext.shared.check(ticket)
        let summary = try Self.decode(ArtistSummary.self, ["id": id, "name": item.name, "picUrl": item.coverURL?.absoluteString ?? ""])
        return .init(artist: summary, hotSongs: try tracks(songs))
    }

    func songAudioQualityOptions(id: Int) async throws -> [AudioQualityOption] {
        let item = try song(id)
        if item.kugouCloud != nil { return [] }
        let ticket = MusicProviderContext.shared.ticket
        let metadata = await KugouMusicAPI.shared.playbackMetadata(for: item)
        try MusicProviderContext.shared.check(ticket)
        catalog.songs[id] = metadata
        persist()
        let options = try await KugouMusicAPI.shared.qualityOptions(song: metadata)
        try MusicProviderContext.shared.check(ticket)
        return options
    }

    func songAudioQualities(id: Int) async throws -> [AudioQuality] {
        let item = try song(id)
        guard item.kugouCloud == nil else { return [] }
        let ticket = MusicProviderContext.shared.ticket
        let metadata = await KugouMusicAPI.shared.playbackMetadata(for: item)
        try MusicProviderContext.shared.check(ticket)
        catalog.songs[id] = metadata
        persist()
        return KugouMusicAPI.metadataQualities(metadata).compactMap { AudioQuality(rawValue: $0.rawValue) }
    }

    func songURLs(ids: [Int], level: String) async throws -> [SongURLData] {
        let ticket = MusicProviderContext.shared.ticket
        var result: [SongURLData] = []
        let quality = ProviderAudioQuality(rawValue: level) ?? .hires
        for id in ids {
            let item = try song(id)
            let url: String?
            var actualLevel: String?
            if item.kugouCloud != nil {
                url = try await KugouMusicAPI.shared.userCloudURL(song: item)
            } else {
                // Ensure the first daily Concept VIP claim settles before resolving
                // a track URL; already-claimed days return immediately without I/O.
                if let claim = await KugouMusicAPI.shared.ensureDailyConceptVIPBeforePlayback(
                    mixSongID: item.kugouMixSongID ?? item.kugouAlbumAudioId
                ), claim.didClaimNow {
                    Task.detached(priority: .utility) {
                        await MusicAccountManager.shared.refreshMemberships()
                    }
                }
                let resolved = try await KugouMusicAPI.shared.songURLResult(song: item, quality: quality)
                url = resolved?.url
                actualLevel = resolved?.quality?.rawValue
            }
            try MusicProviderContext.shared.check(ticket)
            var object: [String: Any] = ["id": id, "time": Int(item.duration * 1000), "code": url == nil ? 404 : 200]
            object["url"] = url
            object["level"] = actualLevel
            result.append(try Self.decode(SongURLData.self, object))
        }
        return result
    }

    func recentSongs(limit: Int = 500) async throws -> [RecentSongPlayRecord] {
        let ticket = MusicProviderContext.shared.ticket
        let entries = try await KugouMusicAPI.shared.recentSongPlays(limit: limit)
        try MusicProviderContext.shared.check(ticket)
        return try entries.map { .init(song: try register($0.song), playedAt: $0.playedAt) }
    }

    func playRecords(week: Bool) async throws -> [PlayRecordItem] {
        let ticket = MusicProviderContext.shared.ticket
        let entries = try await KugouMusicAPI.shared.listeningRanking(week: week)
        try MusicProviderContext.shared.check(ticket)
        return try entries.map { .init(song: try register($0.song), playCount: $0.count) }
    }

    func cloudSongs() async throws -> NeteaseAPI.CloudResponse {
        let ticket = MusicProviderContext.shared.ticket
        let library = try await KugouMusicAPI.shared.cloudLibrary()
        try MusicProviderContext.shared.check(ticket)
        let items = try library.songs.map { CloudSongItem(track: try register($0), fileSize: Int($0.kugouCloud?.byteCount ?? 0)) }
        return .init(data: items, hasMore: false, size: library.usedBytes, maxSize: library.maxBytes)
    }

    func cloudUpload(fileAt url: URL) async throws {
        let ticket = MusicProviderContext.shared.ticket
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let file = try await CloudUploadFile.prepare(url)
        defer { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
        try MusicProviderContext.shared.check(ticket)
        try await KugouMusicAPI.shared.uploadCloudFile(.init(url: file.url, md5: file.md5, size: file.size,
            ext: file.ext.isEmpty ? "mp3" : file.ext, title: file.title, artist: file.taggedArtist, durationMS: file.durationMS))
        try MusicProviderContext.shared.check(ticket)
    }

    func cloudDelete(track: Track) async throws {
        let ticket = MusicProviderContext.shared.ticket
        restore(track)
        let item = try song(track.id)
        guard item.kugouCloud != nil else { throw MusicProviderError.missingTrack }
        try await KugouMusicAPI.shared.deleteCloudSongs([item])
        try MusicProviderContext.shared.check(ticket)
    }

    func downloadResource(track: Track, level: String, accountScope: String) async throws -> OfflineAudioResource {
        guard accountScope == AccountStore.shared.offlineScope else { throw MusicProviderError.unsupported }
        let ticket = MusicProviderContext.shared.ticket
        restore(track)
        let item = try song(track.id)
        let result = try await KugouMusicAPI.shared.downloadResource(song: item, track: track, level: level, accountScope: accountScope)
        try MusicProviderContext.shared.check(ticket)
        guard accountScope == AccountStore.shared.offlineScope else { throw CancellationError() }
        return result
    }

    func lyric(id: Int) async throws -> LyricResponse {
        let ticket = MusicProviderContext.shared.ticket
        let item = try song(id)
        let raw = await KugouMusicAPI.shared.lyric(song: item)
        try MusicProviderContext.shared.check(ticket)
        return try Self.decode(LyricResponse.self, ["lrc": ["lyric": raw], "nolyric": raw.isEmpty])
    }

    func artistAlbums(id: Int, limit: Int, offset: Int) async throws -> NeteaseAPI.ArtistAlbumsResponse {
        guard let artist = catalog.artists[id] else { throw MusicProviderError.missingTrack }
        let ticket = MusicProviderContext.shared.ticket
        let fetched = try await KugouMusicAPI.shared.searchAlbums(keyword: artist.name, limit: offset + limit)
            .filter { $0.artistName.localizedCaseInsensitiveContains(artist.name) }
        let items = Array(fetched.dropFirst(offset).prefix(limit))
        let hasMore = fetched.count > offset + limit
        try MusicProviderContext.shared.check(ticket)
        let albums = try items.map { item in
            let key = Self.identifier(provider: .kugou, kind: "album", value: item.id)
            catalog.albums[key] = item
            return try Self.decode(AlbumSummary.self, ["id": key, "name": item.name,
                "picUrl": item.coverURL?.absoluteString ?? "", "artist": ["name": item.artistName],
                "size": item.trackCount ?? 0, "subType": item.releaseType ?? "", "publishTime": item.releaseDateMS ?? 0])
        }
        persist()
        return .init(hotAlbums: albums, more: hasMore)
    }

    func album(id: Int) async throws -> AlbumDetailResponse {
        for song in Array(catalog.songs.values) { registerKugouReferences(song) }
        guard let item = catalog.albums[id] else { throw MusicProviderError.missingTrack }
        let ticket = MusicProviderContext.shared.ticket
        let songs = try await KugouMusicAPI.shared.albumSongs(album: item)
        try MusicProviderContext.shared.check(ticket)
        let detail = try Self.decode(AlbumDetail.self, ["id": id, "name": item.name, "picUrl": item.coverURL?.absoluteString ?? "", "size": songs.count,
            "artist": ["id": Self.identifier(provider: .kugou, kind: "artist", value: item.artistName), "name": item.artistName]])
        return .init(album: detail, songs: try tracks(songs))
    }

    func comments(id: Int, sort: SongCommentSort, offset: Int, limit: Int) async throws -> SongCommentsPage {
        let ticket = MusicProviderContext.shared.ticket
        let item = try song(id)
        let page = try await KugouMusicAPI.shared.comments(mixSongID: item.kugouAlbumAudioId ?? "", hash: item.kugouHash, page: offset / max(1, limit) + 1, limit: limit)
        try MusicProviderContext.shared.check(ticket)
        let mapped: [[String: Any]] = page.comments.map { comment in
            ["commentId": comment.id, "content": comment.content, "time": comment.time.timeIntervalSince1970 * 1000,
             "likedCount": comment.likedCount, "user": ["userId": 0, "nickname": comment.nickname, "avatarUrl": comment.avatarURL?.absoluteString ?? ""]]
        }
        return try Self.decode(SongCommentsPage.self, ["comments": mapped, "hotComments": mapped, "total": page.total, "more": !mapped.isEmpty && offset + mapped.count < page.total])
    }

    func homeDiscovery() async throws -> [HomeDiscoverySlot: HomeDiscoveryContent] {
        let ticket = MusicProviderContext.shared.ticket
        let api = KugouMusicAPI.shared
        async let playlists = try? recommendedPlaylists(limit: 30)
        async let hot = try? api.cardSongs(.hot)
        async let forYou = try? api.cardSongs(.forYou)
        async let gems = try? api.cardSongs(.hiddenGems)
        async let fresh = try? api.newSongs()
        let (lists, hotSongs, forYouSongs, gemSongs, newSongs) = await (playlists, hot, forYou, gems, fresh)
        try MusicProviderContext.shared.check(ticket)
        var content: [HomeDiscoverySlot: HomeDiscoveryContent] = [:]
        if let lists { content[.playlists] = .playlists(lists) }
        if let hotSongs, !hotSongs.isEmpty { content[.trending] = .songs(try tracks(hotSongs)) }
        if let forYouSongs, !forYouSongs.isEmpty { content[.forYou] = .songs(try tracks(forYouSongs)) }
        if let newSongs, !newSongs.isEmpty { content[.newSongs] = .songs(try tracks(newSongs)) }
        if let gemSongs, !gemSongs.isEmpty { content[.hiddenGems] = .songs(try tracks(gemSongs)) }
        guard !content.isEmpty else { throw URLError(.cannotLoadFromNetwork) }
        return content
    }

    // MARK: - Kugou Playlist Mutations

    func createKugouPlaylist(name: String, isPrivate: Bool) async throws -> Int {
        let ticket = MusicProviderContext.shared.ticket
        let item = try await KugouMusicAPI.shared.createPlaylist(name: name, isPrivate: isPrivate)
        try MusicProviderContext.shared.check(ticket)
        var pending = catalog.pendingCreated ?? [:]
        pending[Self.identifier(provider: .kugou, kind: "playlist", value: String(item.id))] = item
        catalog.pendingCreated = pending
        return try playlist(item).id
    }

    func deleteKugouPlaylist(id: Int) async throws {
        guard let item = catalog.playlists[id],
              item.isOwned == true, item.ownerID == KugouMusicAuth.shared.userId,
              !catalog.charts.contains(id) else { throw MusicProviderError.missingTrack }
        let ticket = MusicProviderContext.shared.ticket
        try await KugouMusicAPI.shared.unsubscribePlaylist(listID: item.id)
        try MusicProviderContext.shared.check(ticket)
        let key = "kugou:\(item.ownerID ?? "")"
        var deleted = catalog.pendingDeleted ?? [:]; deleted[key, default: []].insert(item.id); catalog.pendingDeleted = deleted
        catalog.pendingCreated = catalog.pendingCreated?.filter { !($0.value.ownerID == item.ownerID && $0.value.id == item.id) }
        catalog.playlists[id] = nil
        persist()
    }

    func addKugouPlaylistTracks(id: Int, trackIDs: [Int]) async throws {
        guard let item = catalog.playlists[id],
              item.isOwned == true, item.ownerID == KugouMusicAuth.shared.userId,
              !catalog.charts.contains(id) else { throw MusicProviderError.missingTrack }
        let ticket = MusicProviderContext.shared.ticket
        let songs = try trackIDs.map(song)
        try await KugouMusicAPI.shared.addSongs(listID: item.id, songs: songs)
        try MusicProviderContext.shared.check(ticket)
    }

    private func ownedKugouPlaylist(_ id: Int) throws -> ProviderPlaylist {
        guard let item = catalog.playlists[id],
              item.isOwned == true, item.ownerID == KugouMusicAuth.shared.userId,
              !catalog.charts.contains(id) else { throw MusicProviderError.missingTrack }
        return item
    }

    func removeKugouPlaylistTracks(id: Int, trackIDs: [Int]) async throws {
        let item = try ownedKugouPlaylist(id)
        let ticket = MusicProviderContext.shared.ticket
        try await KugouMusicAPI.shared.deleteSongs(listID: item.id, songs: try trackIDs.map(song))
        try MusicProviderContext.shared.check(ticket)
        AccountStore.shared.invalidateLibrary()
    }

    func renamePlaylist(id: Int, name: String) async throws -> String {
        try await renameKugouPlaylist(id: id, name: name)
    }

    func renameKugouPlaylist(id: Int, name: String) async throws -> String {
        var item = try ownedKugouPlaylist(id)
        guard !isFavoritesPlaylist(item) else { throw MusicProviderError.unsupported }
        let ticket = MusicProviderContext.shared.ticket
        let verified = try await KugouMusicAPI.shared.renamePlaylist(item, name: name)
        try MusicProviderContext.shared.check(ticket)
        item.name = verified
        catalog.playlists[id] = item
        persist()
        AccountStore.shared.renameCreatedPlaylist(id: id, name: verified)
        return verified
    }

    private func kugouLikedList() async throws -> ProviderPlaylist {
        let owner = KugouMusicAuth.shared.userId
        if let item = catalog.playlists.values.first(where: { $0.ownerID == owner && $0.isOwned == true && isFavoritesPlaylist($0) }) {
            return item
        }
        _ = try await userPlaylists()
        guard let item = catalog.playlists.values.first(where: { $0.ownerID == owner && $0.isOwned == true && isFavoritesPlaylist($0) }) else {
            throw ProviderRequestError.unknown("未找到酷狗「我喜欢」歌单，请刷新音乐库后重试")
        }
        return item
    }

    func followKugouArtist(id: Int, follow: Bool) async throws {
        guard var item = catalog.artists[id] else { throw MusicProviderError.missingTrack }
        let ticket = MusicProviderContext.shared.ticket
        if Int(item.id) == nil {
            let candidates = try await KugouMusicAPI.shared.searchArtists(keyword: item.name)
            guard let resolved = candidates.first(where: { $0.name.localizedCaseInsensitiveCompare(item.name) == .orderedSame && Int($0.id) != nil }) else {
                throw ProviderRequestError.unknown("未能确定酷狗歌手编号，请从搜索结果打开歌手页")
            }
            item = resolved
            catalog.artists[id] = resolved
            persist()
        }
        try await KugouMusicAPI.shared.setFollowed(singerID: Int(item.id) ?? 0, follow: follow)
        try MusicProviderContext.shared.check(ticket)
    }

    func followedKugouArtists() async throws -> [ArtistSummary] {
        let ticket = MusicProviderContext.shared.ticket
        let items = try await KugouMusicAPI.shared.followedSingers()
        try MusicProviderContext.shared.check(ticket)
        return try registerProviderArtists(items)
    }

    func subscribeKugouPlaylist(id: Int, subscribe: Bool) async throws {
        guard let item = catalog.playlists[id],
              !catalog.charts.contains(id), item.isOwned != true else { throw MusicProviderError.missingTrack }
        let ticket = MusicProviderContext.shared.ticket
        let api = KugouMusicAPI.shared
        var updated = item
        if subscribe {
            let source = try await api.collectionSource(item)
            updated = source
            try MusicProviderContext.shared.check(ticket)
            let library = try await userPlaylists()
            try MusicProviderContext.shared.check(ticket)
            if Self.matchingKugouCollection(source: source, lists: library.compactMap { catalog.playlists[$0.id] },
                ownerID: KugouMusicAuth.shared.userId) == nil {
                let saved = try await api.createPlaylist(name: item.name, isPrivate: false, source: source)
                try MusicProviderContext.shared.check(ticket)
                let mapped = try playlist(saved)
                var pending = catalog.pendingCreated ?? [:]; pending[mapped.id] = saved; catalog.pendingCreated = pending
            }
        } else {
            let saved: ProviderPlaylist
            if item.ownerID == KugouMusicAuth.shared.userId { saved = item }
            else {
                let lists = try await api.userPlaylists()
                try MusicProviderContext.shared.check(ticket)
                let source = try await api.collectionSource(item)
                try MusicProviderContext.shared.check(ticket)
                guard let match = Self.matchingKugouCollection(source: source, lists: lists, ownerID: KugouMusicAuth.shared.userId) else {
                    throw ProviderRequestError.unknown("未找到已收藏的酷狗歌单，请刷新歌单列表")
                }
                saved = match
            }
            try await api.unsubscribePlaylist(listID: saved.id)
            try MusicProviderContext.shared.check(ticket)
            catalog.pendingCreated = catalog.pendingCreated?.filter { $0.value.id != saved.id }
            catalog.playlists = catalog.playlists.filter { !($0.value.ownerID == saved.ownerID && $0.value.id == saved.id) }
            let key = "kugou:\(KugouMusicAuth.shared.userId)"
            var deleted = catalog.pendingDeleted ?? [:]; deleted[key, default: []].insert(saved.id); catalog.pendingDeleted = deleted
        }
        try MusicProviderContext.shared.check(ticket)
        updated.isSubscribed = subscribe
        catalog.playlists[id] = updated; persist()
    }

    private func collectedKugouPlaylist(for source: ProviderPlaylist) -> ProviderPlaylist? {
        let ownerID = KugouMusicAuth.shared.userId
        let deleted = catalog.pendingDeleted?["kugou:\(ownerID)"] ?? []
        return Self.matchingKugouCollection(source: source,
            lists: catalog.playlists.values.filter { !deleted.contains($0.id) }, ownerID: ownerID)
    }

    static func matchingKugouCollection(source: ProviderPlaylist, lists: [ProviderPlaylist], ownerID: String) -> ProviderPlaylist? {
        guard !ownerID.isEmpty else { return nil }
        return lists.first { saved in
            guard saved.ownerID == ownerID, saved.isSubscribed == true else { return false }
            let globalID = source.kugouGlobalCollectionID ?? ""
            let sameGlobalID = !globalID.isEmpty && !globalID.hasPrefix("gcid_") &&
                (saved.kugouGlobalCollectionID == globalID || saved.kugouCreateGID == globalID)
            let sameCreator = source.kugouCreateUserID?.isEmpty == false && source.kugouCreateListID?.isEmpty == false &&
                saved.kugouCreateUserID == source.kugouCreateUserID && saved.kugouCreateListID == source.kugouCreateListID
            return sameGlobalID || sameCreator
        }
    }

    static func reconcileDeletedPlaylists(remote: [ProviderPlaylist], pending: Set<Int>)
        -> (visible: [ProviderPlaylist], remaining: Set<Int>) {
        (remote.filter { !pending.contains($0.id) }, pending.intersection(Set(remote.map(\.id))))
    }

    static func mergePendingPlaylists(remote: [ProviderPlaylist], pending: [Int: ProviderPlaylist], ownerID: String)
        -> (visible: [ProviderPlaylist], remaining: [Int: ProviderPlaylist]) {
        let ids = Set(remote.map(\.id))
        var remaining = pending
        for (id, item) in pending where item.ownerID == ownerID && ids.contains(item.id) { remaining[id] = nil }
        return (remote + remaining.values.filter { $0.ownerID == ownerID }.sorted { $0.id < $1.id }, remaining)
    }
}
