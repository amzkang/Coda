import Foundation

/// Homepage discovery resource types shared between HomeDiscoveryModel and PlatformMusicAPI.
enum HomeDiscoveryContent {
    case playlists([PlaylistSummary])
    case songs([Track])

    var isEmpty: Bool {
        switch self {
        case .playlists(let values): return values.isEmpty
        case .songs(let values): return values.isEmpty
        }
    }
}

enum HomeDiscoverySlot: String, CaseIterable, Hashable {
    case playlists, trending, newSongs, regional, radios
    /// Kugou Concept Edition recommendation cards: 专属好歌, 小众宝藏.
    case forYou, hiddenGems

    var title: String {
        switch self {
        case .playlists: return String(localized: "推荐歌单")
        case .trending: return String(localized: "近期热播")
        case .newSongs: return String(localized: "新歌速递")
        case .regional: return String(localized: "分地区热门")
        case .radios: return String(localized: "电台")
        case .forYou: return String(localized: "专属好歌")
        case .hiddenGems: return String(localized: "小众宝藏")
        }
    }

    var showsSongRows: Bool {
        ![.playlists, .radios].contains(self)
    }

    func requiresLogin(on provider: MusicProvider) -> Bool {
        false
    }
}
