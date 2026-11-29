import Combine
import Foundation

/// Login state and the user's Kugou Concept Edition library: profile, liked track IDs, playlists.
@MainActor
final class AccountStore: ObservableObject {
    static let shared = AccountStore()

    @Published private(set) var provider: MusicProvider = .kugou
    @Published private(set) var sessionRevision = UUID()
    @Published var profile: UserProfile?
    @Published var likedTrackIDs: Set<Int> = []
    @Published var userPlaylists: [PlaylistSummary] = []
    @Published var likedAlbums: [AlbumSummary] = []
    @Published var likedArtists: [ArtistSummary] = []
    @Published var isBootstrapped = false

    var isLoggedIn: Bool { hasAuthCookie && profile != nil }
    var hasAuthCookie: Bool { KugouMusicAuth.shared.isLoggedIn }
    var authenticatedAccountID: Int? { nil }
    var vipType: Int { profile?.vipType ?? 0 }
    var displayUserID: String { KugouMusicAuth.shared.userId }

    private var currentAuthenticationFingerprint: String? {
        guard hasAuthCookie else { return nil }
        return "kugou:\(MusicProviderContext.shared.ticket)"
    }

    var offlineScope: String? {
        guard hasAuthCookie else { return "kugou:guest" }
        guard profileBinding == currentAuthenticationFingerprint else { return nil }
        return profile.map { "kugou:\($0.userId)" }
    }

    private let libraryRefresh = PanelRefreshGate()
    private let sublistsRefresh = PanelRefreshGate()
    @Published private(set) var sublistsError: String?
    @Published private(set) var libraryRevision = 0
    private var mutationRevision = 0
    private var pendingLikes = 0
    private var profileBinding: String?
    private var bootstrapGeneration = 0
    private var networkObserver: AnyCancellable?

    var likedSongsPlaylist: PlaylistSummary? {
        userPlaylists.first(where: \.isLikedSongsList)
    }

    var createdPlaylists: [PlaylistSummary] {
        guard let uid = profile?.userId else { return [] }
        return userPlaylists.filter { $0.creator?.userId == uid && !$0.isLikedSongsList }
    }

    var subscribedPlaylists: [PlaylistSummary] {
        guard let uid = profile?.userId else { return [] }
        return userPlaylists.filter { $0.creator?.userId != uid }
    }

    private init() {}

    func changeProvider(_ value: MusicProvider) async {
        bootstrapGeneration += 1
        provider = .kugou
        sessionRevision = UUID()
        profileBinding = nil
        profile = nil
        likedTrackIDs = []; userPlaylists = []; likedAlbums = []; likedArtists = []
        libraryRefresh.invalidate(); sublistsRefresh.invalidate()
        SidebarResources.resetAccount()
        PlayerService.shared.activateAccount(scope: offlineScope)
        DownloadManager.shared.activate(accountScope: offlineScope)
        await bootstrap()
    }

    func bootstrap() async {
        observeLibraryNetwork()
        bootstrapGeneration += 1
        let generation = bootstrapGeneration
        defer { if generation == bootstrapGeneration { isBootstrapped = true } }
        guard hasAuthCookie else { applyProfile(nil, binding: nil); return }
        guard let cached = platformProfile(), generation == bootstrapGeneration else { return }
        applyProfile(cached, binding: currentAuthenticationFingerprint)
        try? MusicAccountManager.shared.rememberCurrent()

        // Start daily Concept Edition 1-day VIP auto-claim immediately so playback
        // initiated right after launch shares this in-flight claim instead of racing.
        Task.detached(priority: .userInitiated) {
            let claimed = await KugouMusicAPI.shared.claimDailyConceptVIPIfNeeded(mixSongID: nil)
            if claimed.didClaimNow {
                await MusicAccountManager.shared.refreshMemberships()
            }
        }

        // Refresh profile (nickname / avatar) from Kugou usercenter, especially useful after token import.
        if await KugouMusicAPI.shared.refreshUserProfile(), generation == bootstrapGeneration, hasAuthCookie {
            if let refreshed = platformProfile(), refreshed != cached {
                applyProfile(refreshed, binding: currentAuthenticationFingerprint)
                try? MusicAccountManager.shared.rememberCurrent()
            }
        }

        await refreshPlatformLibrary(force: true)
        if generation == bootstrapGeneration {
            await refreshSublists(force: true)
        }
    }

    func refreshLibrary(force: Bool = true) async {
        await refreshPlatformLibrary(force: force)
    }

    private func observeLibraryNetwork() {
        guard networkObserver == nil else { return }
        networkObserver = DownloadManager.shared.$network.map(\.connected).removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] connected in
                guard let self, connected else { return }
                Task { await self.refreshLibrary() }
            }
    }

    func refreshSublists(force: Bool = true) async {
        guard isLoggedIn, let scope = offlineScope,
              let ticket = sublistsRefresh.begin(key: scope, lifetime: 300, force: force) else {
            if !isLoggedIn { likedAlbums = []; likedArtists = [] }
            return
        }
        var success = false
        defer { sublistsRefresh.finish(ticket, success: success) }
        do {
            let artists = try await NeteaseAPI.likedArtists()
            guard sublistsRefresh.accepts(ticket), scope == offlineScope else { return }
            likedAlbums = []
            likedArtists = artists
            sublistsError = nil
            success = true
        } catch is CancellationError { return }
        catch {
            guard sublistsRefresh.accepts(ticket), scope == offlineScope else { return }
            sublistsError = String(localized: "收藏加载失败，请重试")
        }
    }

    func invalidateLibrary() {
        mutationRevision += 1
        libraryRefresh.invalidate()
        sublistsRefresh.invalidate()
        libraryRevision += 1
    }

    func insertCreatedPlaylist(_ playlist: PlaylistSummary) {
        libraryRefresh.invalidate()
        userPlaylists = [playlist] + userPlaylists.filter { $0.id != playlist.id }
    }

    func renameCreatedPlaylist(id: Int, name: String) {
        invalidateLibrary()
        if let index = userPlaylists.firstIndex(where: { $0.id == id }) { userPlaylists[index].name = name }
    }

    func removeCreatedPlaylist(id: Int) {
        invalidateLibrary()
        userPlaylists.removeAll { $0.id == id }
    }

    func isLiked(_ trackID: Int) -> Bool {
        likedTrackIDs.contains(trackID)
    }

    func toggleLike(trackID: Int) async {
        guard isLoggedIn else {
            ToastCenter.shared.show(String(localized: "登录后即可收藏歌曲"))
            return
        }
        let session = sessionRevision
        mutationRevision += 1
        pendingLikes += 1
        defer {
            pendingLikes -= 1
            mutationRevision += 1
            libraryRefresh.invalidate()
        }
        libraryRefresh.invalidate()
        let like = !likedTrackIDs.contains(trackID)
        let scope = offlineScope
        if like { likedTrackIDs.insert(trackID) } else { likedTrackIDs.remove(trackID) }
        do {
            try await NeteaseAPI.likeTrack(id: trackID, like: like)
        } catch {
            guard session == sessionRevision, scope == offlineScope else { return }
            if like { likedTrackIDs.remove(trackID) } else { likedTrackIDs.insert(trackID) }
            ToastCenter.shared.show(error.localizedDescription)
        }
        guard session == sessionRevision, scope == offlineScope else { return }
        libraryRevision += 1
        NowPlayingManager.shared.refreshLikeState()
    }

    func logout() async throws {
        try MusicAccountManager.shared.forgetCurrent()
        PlayerService.shared.resetForMusicAccountChange()
        KugouMusicAuth.shared.logout()
        MusicProviderContext.shared.activate(.kugou)
        await changeProvider(.kugou)
    }

    private func platformProfile() -> UserProfile? {
        let userID = KugouMusicAuth.shared.userId
        let nickname = KugouMusicAuth.shared.nickname
        let avatar = KugouMusicAuth.shared.avatarURL?.absoluteString
        let vip = KugouMusicAuth.shared.vipType
        let id = PlatformMusicAPI.identifier(provider: .kugou, kind: "account", value: userID)
        var object: [String: Any] = ["userId": id, "nickname": nickname.isEmpty ? "酷狗用户 \(userID)" : nickname, "vipType": vip]
        object["avatarUrl"] = avatar
        return try? PlatformMusicAPI.decode(UserProfile.self, object)
    }

    private func refreshPlatformLibrary(force: Bool) async {
        guard isLoggedIn else { return }
        let mutation = mutationRevision
        let ticket = MusicProviderContext.shared.ticket
        guard let refresh = libraryRefresh.begin(key: "\(ticket)", lifetime: 300, force: force) else { return }
        var success = false
        defer { libraryRefresh.finish(refresh, success: success) }
        do {
            let playlists = try await PlatformMusicAPI.shared.userPlaylists()
            try MusicProviderContext.shared.check(ticket)
            guard libraryRefresh.accepts(refresh) else { return }
            userPlaylists = playlists
            if let liked = playlists.first(where: \.isLikedSongsList) {
                let favorites = try await PlatformMusicAPI.shared.playlistDetail(id: liked.id).playlist.tracks
                try MusicProviderContext.shared.check(ticket)
                guard libraryRefresh.accepts(refresh), mutation == mutationRevision else { return }
                likedTrackIDs = Set(favorites.map(\.id))
            }
            NowPlayingManager.shared.refreshLikeState()
            success = true
            sublistsError = nil
            libraryRevision += 1
        } catch is CancellationError { return }
        catch { sublistsError = error.localizedDescription }
    }

    private func applyProfile(_ value: UserProfile?, binding: String?) {
        let oldID = profile?.userId
        profile = value
        profileBinding = binding
        if oldID != value?.userId {
            libraryRefresh.invalidate(); sublistsRefresh.invalidate()
            SidebarResources.resetAccount()
            sublistsError = nil
            libraryRevision += 1
            likedTrackIDs = []
            userPlaylists = []
            likedAlbums = []
            likedArtists = []
            PlayerService.shared.activateAccount(scope: offlineScope)
        }
        DownloadManager.shared.activate(accountScope: offlineScope)
    }
}

// MARK: - Toasts

struct Toast: Identifiable, Equatable {
    let id = UUID()
    let message: String
}

@MainActor
final class ToastCenter: ObservableObject {
    static let shared = ToastCenter()

    @Published var current: Toast?
    private var dismissTask: Task<Void, Never>?

    private init() {}

    func show(_ message: String) {
        current = Toast(message: message)
        dismissTask?.cancel()
        dismissTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            current = nil
        }
    }
}
