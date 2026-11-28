// Adapted from XIaodou0416/Beans-Music (MIT); see ThirdPartyNotices/Beans-Music.md.
import Foundation

/// 音质等级。
enum ProviderAudioQuality: String, CaseIterable, Identifiable {
    case standard
    case higher
    case exhigh
    case lossless
    case hires

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .standard: return providerLocalized("标准", "Standard")
        case .higher: return providerLocalized("较高", "Higher")
        case .exhigh: return providerLocalized("极高", "Very High")
        case .lossless: return providerLocalized("无损", "Lossless")
        case .hires: return "Hi-Res"
        }
    }

    var level: String { rawValue }

    static var current: ProviderAudioQuality {
        let raw = Self.exhigh.rawValue
        return ProviderAudioQuality(rawValue: raw) ?? .hires
    }
}

/// 歌曲来源（仅酷狗概念版）
enum ProviderSongSource: String, Codable, Sendable {
    case kugou

    init(from decoder: Decoder) throws {
        _ = try? decoder.singleValueContainer().decode(String.self)
        self = .kugou
    }
}

struct KugouCloudReference: Hashable, Codable, Sendable {
    let ownerID: String
    let fileID: String
    let audioID: String
    let name: String
    let byteCount: Int64
}

struct ProviderSong: Identifiable, Hashable, Codable, Sendable {
    let id: Int
    let name: String
    let artists: String
    let album: String
    let coverURL: URL?
    let duration: TimeInterval
    let source: ProviderSongSource
    let kugouHash: String?
    let kugouAlbumAudioId: String?
    let kugouMixSongID: String?
    let kugouAlbumId: String?
    let kugouQualityHashes: [String: String]?
    let kugouCloud: KugouCloudReference?
    let fee: Int

    var identityKey: String { "kugou-\(id)" }

    init(id: Int, name: String, artists: String, album: String, coverURL: URL?, duration: TimeInterval,
         source: ProviderSongSource = .kugou, kugouHash: String? = nil, kugouAlbumAudioId: String? = nil,
         kugouMixSongID: String? = nil, kugouAlbumId: String? = nil,
         kugouQualityHashes: [String: String]? = nil, kugouCloud: KugouCloudReference? = nil, fee: Int = 0) {
        self.id = id
        self.name = name
        self.artists = artists
        self.album = album
        self.coverURL = coverURL
        self.duration = duration
        self.source = source
        self.kugouHash = kugouHash
        self.kugouAlbumAudioId = kugouAlbumAudioId
        self.kugouMixSongID = kugouMixSongID
        self.kugouAlbumId = kugouAlbumId
        self.kugouQualityHashes = kugouQualityHashes
        self.kugouCloud = kugouCloud
        self.fee = fee
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, artists, album, coverURL, duration, source
        case kugouHash, kugouAlbumAudioId, kugouMixSongID, kugouAlbumId, kugouQualityHashes, kugouCloud, fee
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        artists = try c.decodeIfPresent(String.self, forKey: .artists) ?? ""
        album = try c.decodeIfPresent(String.self, forKey: .album) ?? ""
        coverURL = try c.decodeIfPresent(URL.self, forKey: .coverURL)
        duration = try c.decodeIfPresent(TimeInterval.self, forKey: .duration) ?? 0
        source = try c.decodeIfPresent(ProviderSongSource.self, forKey: .source) ?? .kugou
        kugouHash = try c.decodeIfPresent(String.self, forKey: .kugouHash)
        kugouAlbumAudioId = try c.decodeIfPresent(String.self, forKey: .kugouAlbumAudioId)
        kugouMixSongID = try c.decodeIfPresent(String.self, forKey: .kugouMixSongID)
        kugouAlbumId = try c.decodeIfPresent(String.self, forKey: .kugouAlbumId)
        kugouQualityHashes = try c.decodeIfPresent([String: String].self, forKey: .kugouQualityHashes)
        kugouCloud = try c.decodeIfPresent(KugouCloudReference.self, forKey: .kugouCloud)
        fee = try c.decodeIfPresent(Int.self, forKey: .fee) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(artists, forKey: .artists)
        try c.encode(album, forKey: .album)
        try c.encodeIfPresent(coverURL, forKey: .coverURL)
        try c.encode(duration, forKey: .duration)
        try c.encode(source, forKey: .source)
        try c.encodeIfPresent(kugouHash, forKey: .kugouHash)
        try c.encodeIfPresent(kugouAlbumAudioId, forKey: .kugouAlbumAudioId)
        try c.encodeIfPresent(kugouMixSongID, forKey: .kugouMixSongID)
        try c.encodeIfPresent(kugouAlbumId, forKey: .kugouAlbumId)
        try c.encodeIfPresent(kugouQualityHashes, forKey: .kugouQualityHashes)
        try c.encodeIfPresent(kugouCloud, forKey: .kugouCloud)
        try c.encode(fee, forKey: .fee)
    }
}

struct ProviderArtist: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let name: String
    let coverURL: URL?
    let source: ProviderSongSource
}

struct ProviderAlbum: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let name: String
    let artistName: String
    let coverURL: URL?
    let source: ProviderSongSource
    var trackCount: Int?
    var releaseType: String? = nil
    var releaseDateMS: Int? = nil
}

struct ProviderPlaylist: Identifiable, Hashable, Codable, Sendable {
    var kugouGlobalCollectionID: String? = nil
    var kugouCreateUserID: String? = nil
    var kugouCreateListID: String? = nil
    var kugouCreateGID: String? = nil
    /// Sent back unchanged by modify_list, which rewrites every listed field.
    var kugouIntro: String? = nil
    var kugouTags: String? = nil
    var kugouSort: Int? = nil
    var ownerID: String? = nil
    var isOwned: Bool? = nil
    var isSubscribed: Bool? = nil
    let id: Int
    var name: String
    var coverURL: URL?
    let trackCount: Int
    let creatorName: String
    let specialType: Int
    let source: ProviderSongSource

    init(id: Int, name: String, coverURL: URL?, trackCount: Int = 0, source: ProviderSongSource = .kugou) {
        self.id = id
        self.name = name
        self.coverURL = coverURL
        self.trackCount = trackCount
        self.creatorName = ""
        self.specialType = 0
        self.source = source
    }
}

/// 酷狗官方排行榜总览项
struct KugouTopInfo: Identifiable, Hashable {
    let id: Int
    let name: String
    let updateFrequency: String
    let coverURL: URL?
}

// MARK: - 歌曲评论

struct ProviderSongComment: Identifiable, Hashable {
    let id: Int
    let content: String
    let nickname: String
    let avatarURL: URL?
    let time: Date
    let likedCount: Int
    let isHot: Bool

    init(id: Int, content: String, nickname: String, avatarURL: URL?, time: Date, likedCount: Int, isHot: Bool = false) {
        self.id = id
        self.content = content
        self.nickname = nickname
        self.avatarURL = avatarURL
        self.time = time
        self.likedCount = likedCount
        self.isHot = isHot
    }
}
