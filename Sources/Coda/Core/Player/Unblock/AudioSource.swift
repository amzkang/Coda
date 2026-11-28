import Foundation

enum AudioSourceID: String, CaseIterable, Hashable, Sendable {
    case kugou

    init?(platform: MusicProvider) { self = .kugou }
    var platform: MusicProvider? { .kugou }
    var displayName: String { "酷狗概念版" }
    var isImported: Bool { false }
}

struct UnblockStream: Sendable, Equatable {
    let url: URL
    let quality: AudioQuality?
    var bitrate: Int? = nil
    var title: String? = nil
}

struct ResolvedAudioSource: Sendable {
    let id: AudioSourceID
    let url: URL
    let quality: AudioQuality?
    let bitrate: Int?
    let title: String?

    var displayName: String { id.displayName }
}

struct UnblockQuery: Sendable, Hashable {
    let origin: MusicProvider
    let title: String
    let artists: [String]
    let album: String
    let durationMS: Int
    var platformSongID: Int? = nil
    var kugouHash: String? = nil
    var kugouAlbumAudioID: String? = nil

    init(track: Track) {
        origin = .kugou
        title = track.name
        artists = track.artists.map(\.name).filter { !$0.isEmpty }
        album = track.album.name
        durationMS = track.durationMS
        if let song = track.platformSong {
            platformSongID = song.id
            kugouHash = song.kugouHash
            kugouAlbumAudioID = song.kugouAlbumAudioId
        }
    }

    var keyword: String {
        "\(title) \(artists.first ?? "")".trimmingCharacters(in: .whitespaces)
    }
}

struct UnblockCandidate<Payload> {
    let title: String
    let artist: String
    let album: String
    let durationMS: Int
    let payload: Payload
}

enum AudioSourceProviderError: LocalizedError {
    case invalidResponse, invalidURL, missingBitrate, missingStreamURL

    var errorDescription: String? {
        switch self {
        case .invalidResponse: return "Invalid audio-source response"
        case .invalidURL: return "Invalid audio-source URL"
        case .missingBitrate: return "Audio-source response has no bitrate"
        case .missingStreamURL: return "Audio-source response has no stream URL"
        }
    }
}
