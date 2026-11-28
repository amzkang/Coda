import Foundation

/// Semantic operations supported by Kugou Concept Edition.
enum MusicServiceFeature: String, CaseIterable {
    case login, profile, profileStatistics, playRanking, accountSync
    case recommendedPlaylists, recommendedSongs, personalizedSuggestions, regionalSongs, radarPlaylists
    case dailySongs, recommendationFeedback, personalFM, fmFeedback, intelligenceList, newAlbums, topArtists
    case toplists, toplistSongs, highQualityPlaylists, playlistDetail, songDetails
    case userPlaylists, likedSongs, favoriteChanges, collectionAlbums, collectionArtists
    case searchSongs, searchArtists, searchAlbums, searchPlaylists, searchSuggestions
    case albumDetail, artistDetail, artistAlbums, similarArtists
    case playback, playbackReporting, audioQualities, lyrics, comments, commentChanges
    case playlistCreation, playlistDeletion, playlistTrackAddition, playlistChanges, playlistSubscriptions, recentPlays, cloud, cloudChanges, downloads
}

struct MusicServiceMapping {
    let kugou: String?
    var kugouNote = ""

    func endpoint(for provider: MusicProvider) -> String? { kugou }
}

enum MusicServiceCatalog {
    static let mappings: [MusicServiceFeature: MusicServiceMapping] = [
        .login: .init(kugou: "qrKey / pollQR / credential import"),
        .profile: .init(kugou: "KugouMusicAuth / v3/get_my_info"),
        .profileStatistics: .init(kugou: nil),
        .playRanking: .init(kugou: "listeningRanking / v2/get_list"),
        .accountSync: .init(kugou: nil),
        .recommendedPlaylists: .init(kugou: "recommendPlaylists"),
        .recommendedSongs: .init(kugou: "everydayRecommend"),
        .personalizedSuggestions: .init(kugou: nil),
        .regionalSongs: .init(kugou: nil),
        .radarPlaylists: .init(kugou: nil),
        .dailySongs: .init(kugou: "everydayRecommend"),
        .recommendationFeedback: .init(kugou: nil),
        .fmFeedback: .init(kugou: nil),
        .highQualityPlaylists: .init(kugou: nil),
        .similarArtists: .init(kugou: nil),
        .personalFM: .init(kugou: "personalFM"),
        .intelligenceList: .init(kugou: nil),
        .newAlbums: .init(kugou: "newAlbums / mobile_newalbum_sp", kugouNote: "每个地区仅返回少量新碟，不支持翻页"),
        .topArtists: .init(kugou: "hotSingers / ocean/v6/singer/list"),
        .toplists: .init(kugou: "topLists"),
        .toplistSongs: .init(kugou: "rankSongs"),
        .playlistDetail: .init(kugou: "playlistSongs"),
        .songDetails: .init(kugou: "catalog / embedded platformSong", kugouNote: "从已返回的歌曲元数据恢复"),
        .userPlaylists: .init(kugou: "userPlaylists", kugouNote: "区分创建与收藏的账号歌单"),
        .likedSongs: .init(kugou: "userPlaylists → playlistSongs"),
        .favoriteChanges: .init(kugou: "我喜欢 list: v6/add_song / v4/delete_songs"),
        .collectionAlbums: .init(kugou: nil),
        .collectionArtists: .init(kugou: "v4/follow_list / followservice/v3/(un)follow_singer"),
        .searchSongs: .init(kugou: "searchSongs"),
        .searchArtists: .init(kugou: "searchArtists"),
        .searchAlbums: .init(kugou: "searchAlbums"),
        .searchPlaylists: .init(kugou: "searchPlaylists / v1/search/special"),
        .searchSuggestions: .init(kugou: "hotWords / v2/getSearchTip"),
        .albumDetail: .init(kugou: "albumSongs / v1/album_audio/lite"),
        .artistDetail: .init(kugou: "artistSongs"),
        .artistAlbums: .init(kugou: "searchAlbums → artist-name match"),
        .playback: .init(kugou: "songURL (hash / album_audio_id)"),
        .playbackReporting: .init(kugou: "KugouPlaybackReporter / CSCC / upload_songs"),
        .audioQualities: .init(kugou: "songAudioQualities / songURL(quality:)"),
        .lyrics: .init(kugou: "lyric(hash:duration:)"),
        .comments: .init(kugou: "comments(mixSongID:hash:)"),
        .commentChanges: .init(kugou: nil),
        .playlistCreation: .init(kugou: "createPlaylist / v5/add_list"),
        .playlistDeletion: .init(kugou: "deleteKugouPlaylist / v2/delete_list"),
        .playlistTrackAddition: .init(kugou: "addSongs / v6/add_song"),
        .playlistChanges: .init(kugou: "v4/delete_songs / v1/modify_list"),
        .playlistSubscriptions: .init(kugou: "createPlaylist(type: 1) / unsubscribePlaylist"),
        .recentPlays: .init(kugou: "recentSongPlays / playhistory/v1/get_songs"),
        .cloud: .init(kugou: "cloudLibrary / userCloudURL"),
        .cloudChanges: .init(kugou: "uploadCloudFile / deleteCloudSongs (add_files / del_files)"),
        .downloads: .init(kugou: "downloadResource / v5/url"),
    ]
}

extension MusicProvider {
    func supports(_ feature: MusicServiceFeature) -> Bool {
        MusicServiceCatalog.mappings[feature]?.endpoint(for: self) != nil
    }
    var homeDiscoverySlots: [HomeDiscoverySlot] {
        [.playlists, .trending, .forYou, .newSongs, .hiddenGems]
    }
    var dailySongsTitle: String { String(localized: "每日推荐") }
    var playlistSectionTitle: String { String(localized: "我的歌单") }
}
