import Foundation
import os

enum NeteaseAPIError: LocalizedError {
    case needLogin
    case http(Int)
    case decoding(String)
    case business(code: Int, message: String?)

    var errorDescription: String? {
        switch self {
        case .needLogin: return String(localized: "请先登录酷狗概念版账号")
        case .http(let code): return String(localized: "网络请求失败（HTTP \(code)）")
        case .decoding(let detail): return String(localized: "数据解析失败：\(detail)")
        case .business(_, let message): return message ?? String(localized: "请求失败，请稍后重试")
        }
    }
}

/// Unified API facade kept for shared UI call sites; every operation routes directly
/// to `PlatformMusicAPI` / `KugouMusicAPI`.
enum NeteaseAPI {
    struct CodeOnly: Decodable { let code: Int }

    struct UserDetailResponse: Decodable {
        struct Profile: Decodable {
            let follows: Int?
            let followeds: Int?
            let playlistCount: Int?
        }
        let level: Int?
        let listenSongs: Int?
        let profile: Profile?
    }

    static func userDetail(uid: Int) async throws -> UserDetailResponse {
        throw MusicProviderError.unsupported
    }

    // MARK: - User library

    static func userPlaylists(uid: Int, limit: Int = 2000, offset: Int = 0) async throws -> [PlaylistSummary] {
        try await PlatformMusicAPI.shared.userPlaylists()
    }

    static func likedTrackIDs(uid: Int) async throws -> [Int] {
        try await PlatformMusicAPI.shared.favorites().map(\.id)
    }

    static func likeTrack(id: Int, like: Bool) async throws {
        try await PlatformMusicAPI.shared.like(id: id, liked: like)
    }

    static func likedAlbums(limit: Int = 500, offset: Int = 0) async throws -> [AlbumSummary] {
        []
    }

    static func likedArtists(limit: Int = 500, offset: Int = 0) async throws -> [ArtistSummary] {
        try await PlatformMusicAPI.shared.followedKugouArtists()
    }

    static func playRecords(uid: Int, week: Bool) async throws -> [PlayRecordItem] {
        try await PlatformMusicAPI.shared.playRecords(week: week)
    }

    static func recentSongs(limit: Int = 100) async throws -> [RecentSongPlayRecord] {
        try await PlatformMusicAPI.shared.recentSongs(limit: limit)
    }

    struct CloudResponse: Decodable {
        let data: [CloudSongItem]?
        let hasMore: Bool?
        let size: Int64?
        let maxSize: Int64?

        init(data: [CloudSongItem], hasMore: Bool, size: Int64?, maxSize: Int64?) {
            self.data = data; self.hasMore = hasMore; self.size = size; self.maxSize = maxSize
        }
    }

    static func cloudSongs(limit: Int = 1000, offset: Int = 0) async throws -> CloudResponse {
        try await PlatformMusicAPI.shared.cloudSongs()
    }

    static func cloudUpload(fileAt url: URL) async throws {
        try await PlatformMusicAPI.shared.cloudUpload(fileAt: url)
    }

    static func cloudDelete(id: Int) async throws {
        throw MusicProviderError.unsupported
    }

    // MARK: - Playlists & Discovery

    static func homeDiscovery(refresh: Bool = false) async throws -> [HomeDiscoverySlot: HomeDiscoveryContent] {
        try await PlatformMusicAPI.shared.homeDiscovery()
    }

    static func homeTopSongs(areaID: Int = 0) async throws -> [Track] {
        []
    }

    static func personalizedPlaylists(limit: Int = 30) async throws -> [PlaylistSummary] {
        try await PlatformMusicAPI.shared.recommendedPlaylists(limit: limit)
    }

    static func recommendResource() async throws -> [PlaylistSummary] {
        try await PlatformMusicAPI.shared.recommendedPlaylists()
    }

    static func dailyRecommendSongs(afresh: Bool = false) async throws -> [Track] {
        try await PlatformMusicAPI.shared.recommendations()
    }

    static func dislikeRecommendedSong(id: Int) async throws -> Track {
        throw MusicProviderError.unsupported
    }

    struct PlaylistDetailResponse: Decodable {
        let playlist: PlaylistDetail
        let privileges: [TrackPrivilege]?
    }

    static func playlistDetail(id: Int) async throws -> PlaylistDetailResponse {
        try await PlatformMusicAPI.shared.playlistDetail(id: id)
    }

    static func playlistCover(id: Int) async throws -> String? {
        try await PlatformMusicAPI.shared.playlistDetail(id: id).playlist.coverURL
    }

    static func toplistPreviewTracks(id: Int) async throws -> (tracks: [Track], previousRanks: [Int: Int], growthRatios: [Int: Double]) {
        try await PlatformMusicAPI.shared.toplistPreviewTracks(id: id)
    }

    struct RadarPlaylist: Identifiable, Hashable {
        let id: Int
        let title: String
        let subtitle: String?
        let coverURL: String?
    }

    static func radarPlaylists() async throws -> [RadarPlaylist] {
        []
    }

    struct SongDetailResponse: Decodable {
        let songs: [Track]
        let privileges: [TrackPrivilege]?
    }

    static func songDetails(ids: [Int]) async throws -> SongDetailResponse {
        .init(songs: try await MainActor.run { try ids.map { try PlatformMusicAPI.shared.register(PlatformMusicAPI.shared.song($0)) } }, privileges: nil)
    }

    struct TopPlaylistResponse: Decodable {
        let playlists: [PlaylistSummary]
        let total: Int?
        let more: Bool?
    }

    static func topPlaylists(category: String, order: String = "hot",
                             limit: Int = 50, offset: Int = 0) async throws -> TopPlaylistResponse {
        guard ["全部", "推荐歌单"].contains(category) else { throw MusicProviderError.unsupported }
        return .init(playlists: offset == 0 ? try await PlatformMusicAPI.shared.recommendedPlaylists(limit: limit) : [], total: nil, more: false)
    }

    struct HighQualityResponse: Decodable {
        let playlists: [PlaylistSummary]
        let lasttime: Int?
        let more: Bool?
    }

    static func highQualityPlaylists(category: String = "全部", limit: Int = 50, before: Int = 0) async throws -> HighQualityResponse {
        throw MusicProviderError.unsupported
    }

    static func toplists() async throws -> [ToplistItem] {
        try await PlatformMusicAPI.shared.topLists()
    }

    @discardableResult
    static func createPlaylist(name: String, isPrivate: Bool) async throws -> Int? {
        try await PlatformMusicAPI.shared.createKugouPlaylist(name: name, isPrivate: isPrivate)
    }

    static func deletePlaylist(id: Int) async throws {
        try await PlatformMusicAPI.shared.deleteKugouPlaylist(id: id)
        await MainActor.run { SidebarResources.libraryChanged() }
    }

    static func subscribePlaylist(id: Int, subscribe: Bool) async throws {
        try await PlatformMusicAPI.shared.subscribeKugouPlaylist(id: id, subscribe: subscribe)
    }

    static func playlistTracks(op: String, playlistID: Int, trackIDs: [Int]) async throws {
        guard op == "add" || op == "del" else { throw MusicProviderError.unsupported }
        if op == "add" {
            try await PlatformMusicAPI.shared.addKugouPlaylistTracks(id: playlistID, trackIDs: trackIDs)
        } else {
            try await PlatformMusicAPI.shared.removeKugouPlaylistTracks(id: playlistID, trackIDs: trackIDs)
        }
        await MainActor.run { SidebarResources.libraryChanged() }
    }

    static func intelligenceList(songID: Int, playlistID: Int) async throws -> [Track] {
        throw MusicProviderError.unsupported
    }

    // MARK: - Tracks & Playback

    static func songAudioQualityOptions(id: Int) async throws -> [AudioQualityOption] {
        try await PlatformMusicAPI.shared.songAudioQualityOptions(id: id)
    }

    static func songAudioQualities(id: Int) async throws -> [AudioQuality] {
        try await PlatformMusicAPI.shared.songAudioQualities(id: id)
    }

    static func preferredSongURL(id: Int, quality: AudioQuality, alwaysHighest: Bool) async throws -> SongURLData? {
        let requested: AudioQuality = alwaysHighest ? .hires : quality
        return try await PlatformMusicAPI.shared.songURLs(ids: [id], level: requested.rawValue).first
    }

    static func songURL(ids: [Int], level: String) async throws -> [SongURLData] {
        try await PlatformMusicAPI.shared.songURLs(ids: ids, level: level)
    }

    static func songDownloadResource(track: Track, level: String, accountScope: String) async throws -> OfflineAudioResource {
        try await PlatformMusicAPI.shared.downloadResource(track: track, level: level, accountScope: accountScope)
    }

    static func lyric(id: Int) async throws -> LyricResponse {
        try await PlatformMusicAPI.shared.lyric(id: id)
    }

    static func personalFM() async throws -> [Track] {
        try await PlatformMusicAPI.shared.recommendations(fm: true)
    }

    static func fmTrash(id: Int) async throws {
        throw MusicProviderError.unsupported
    }

    static func similarSongs(id: Int, limit: Int = 30) async throws -> [Track] {
        throw MusicProviderError.unsupported
    }

    // MARK: - Albums & Artists

    static func album(id: Int) async throws -> AlbumDetailResponse {
        try await PlatformMusicAPI.shared.album(id: id)
    }

    static func newAlbums(area: String = "ALL", limit: Int = 30, offset: Int = 0) async throws -> [AlbumSummary] {
        try await PlatformMusicAPI.shared.kugouNewAlbums(limit: limit, offset: offset)
    }

    struct AlbumDynamicResponse: Decodable {
        let isSub: Bool?
        let subCount: Int?
    }

    static func albumDynamic(id: Int) async throws -> AlbumDynamicResponse {
        throw MusicProviderError.unsupported
    }

    static func subscribeAlbum(id: Int, subscribe: Bool) async throws {
        throw MusicProviderError.unsupported
    }

    struct ArtistResponse: Decodable {
        let artist: ArtistSummary
        let hotSongs: [Track]
    }

    static func artist(id: Int) async throws -> ArtistResponse {
        try await PlatformMusicAPI.shared.artist(id: id)
    }

    static func artistAliases(id: Int) async throws -> [String] {
        []
    }

    struct ArtistAlbumsResponse: Decodable {
        let hotAlbums: [AlbumSummary]
        let more: Bool?
    }

    static func artistAlbums(id: Int, limit: Int = 100, offset: Int = 0) async throws -> ArtistAlbumsResponse {
        try await PlatformMusicAPI.shared.artistAlbums(id: id, limit: limit, offset: offset)
    }

    static func subscribeArtist(id: Int, subscribe: Bool) async throws {
        try await PlatformMusicAPI.shared.followKugouArtist(id: id, follow: subscribe)
    }

    static func topArtists(limit: Int = 100) async throws -> [ArtistSummary] {
        try await PlatformMusicAPI.shared.kugouSingers(limit: limit)
    }

    static func similarArtists(id: Int) async throws -> [ArtistSummary] {
        throw MusicProviderError.unsupported
    }

    // MARK: - Search

    enum SearchType: Int {
        case songs = 1
        case albums = 10
        case artists = 100
        case playlists = 1000
    }

    struct SearchResult: Decodable {
        let songs: [Track]?
        let albums: [AlbumSummary]?
        let artists: [ArtistSummary]?
        let playlists: [PlaylistSummary]?
        let songCount: Int?
        let albumCount: Int?
        let artistCount: Int?
        let playlistCount: Int?
    }

    static func search(_ keywords: String, type: SearchType,
                       limit: Int = 30, offset: Int = 0) async throws -> SearchResult {
        try await PlatformMusicAPI.shared.search(keywords, type: type, limit: limit, offset: offset)
    }
}
