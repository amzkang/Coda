import Combine
import SwiftUI

extension Notification.Name {
    static let showDownloadedMusic = Notification.Name("Coda.showDownloadedMusic")
    static let showSettings = Notification.Name("Coda.showSettings")
}

private struct OpenLoginKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

private struct PopDestinationKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

private struct OpenDestinationKey: EnvironmentKey {
    static let defaultValue: (Destination) -> Void = { _ in }
}

extension EnvironmentValues {
    var popDestination: (() -> Void)? {
        get { self[PopDestinationKey.self] }
        set { self[PopDestinationKey.self] = newValue }
    }

    var openLogin: () -> Void {
        get { self[OpenLoginKey.self] }
        set { self[OpenLoginKey.self] = newValue }
    }

    var openDestination: (Destination) -> Void {
        get { self[OpenDestinationKey.self] }
        set { self[OpenDestinationKey.self] = newValue }
    }
}

struct PlayerChromeModifier: ViewModifier {
    @EnvironmentObject private var player: PlayerService
    let geometry: MainColumnGeometry

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .trailing) {
                rightPanel
            }
            .animation(AppAnimation.standard, value: player.activePanel)
    }

    @ViewBuilder
    private var rightPanel: some View {
        if let panel = player.activePanel {
            Group {
                switch panel {
                case .lyrics:
                    LyricsPanel()
                case .queue:
                    QueuePanel()
                }
            }
            .padding(.top, 12)
            .padding(.bottom, Theme.Layout.playerChromeClearance + 10)
            .padding(.trailing, 16)
            .transition(.move(edge: .trailing).combined(with: .opacity))
        }
    }
}

enum SidebarItem: Hashable {
    case downloaded
    case home
    case fm
    case search
    case account
    case settings
    case likedSongs
    case daily
    case recents
    case collections
    case cloud
    case playlist(Int)
}

enum Destination: Hashable {
    case sidebar(SidebarItem)
    case downloaded, downloadTasks
    case openSourceLicenses
    case playlist(Int)
    case radarPlaylist(Int)
    case album(Int)
    case artist(Int)
    case artistSection(Int, ArtistSection)
    case daily
    case toplists
    case newAlbums
    case recommendedArtists
    case homeRecommendation(HomeRecommendationPage)
    case recents
    case playRanking
    case collections
    case librarySection(LibrarySection)
    case cloud
    case search(String)
    case exploreCategory(String)
}

extension Destination {
    var sidebarRoot: SidebarItem? {
        guard case .sidebar(let item) = self else { return nil }
        return item
    }
}

extension Array where Element == Destination {
    mutating func appendIfNotCurrent(_ destination: Destination) {
        guard last != destination else { return }
        append(destination)
    }
}

/// Registers all shared navigation destinations on a stack.
struct DestinationsModifier: ViewModifier {
    @Environment(\.compactWindowLayout) private var compactWindowLayout
    @EnvironmentObject private var account: AccountStore
    @Environment(\.sceneScrollPage) private var scrollPage
    @Environment(\.mainColumnGeometry) private var mainColumnGeometry

    func body(content: Content) -> some View {
        content.navigationDestination(for: Destination.self) { destination in
            sizedDestinationView(for: destination)
                .id(destination)
                .environment(\.sceneScrollPage, .init(section: scrollPage?.section ?? .home,
                                                    path: [destination]))
                .playerContentInset()
                .appNavigationBarBackground()
        }
    }

    @ViewBuilder
    private func sizedDestinationView(for destination: Destination) -> some View {
        if compactWindowLayout {
            destinationView(for: destination)
                .navigationBarBackButtonHidden(false)
        } else if let mainColumnGeometry {
            IPadDetailColumnContent(geometry: mainColumnGeometry) {
                destinationView(for: destination)
                    .iPadDestinationBackButton()
            }
        } else {
            destinationView(for: destination)
                .iPadDestinationBackButton()
        }
    }

    @ViewBuilder
    private func destinationView(for destination: Destination) -> some View {
        switch destination {
        case .sidebar(let item):
            SidebarDestinationView(item: item)
        case .downloaded:
            DownloadedMusicView()
        case .downloadTasks:
            DownloadTasksView()
        case .openSourceLicenses:
            OpenSourceLicensesView()
        case .playlist(let id):
            PlaylistDetailView(playlistID: id, isLikedList: id == account.likedSongsPlaylist?.id)
        case .radarPlaylist(let id):
            PlaylistDetailView(playlistID: id, recommendationContext: .radar)
        case .album(let id):
            AlbumDetailView(albumID: id)
        case .artist(let id):
            ArtistDetailView(artistID: id)
        case .artistSection(let id, let section):
            ArtistSectionView(artistID: id, section: section)
        case .daily:
            DailySongsView()
        case .toplists:
            ToplistsView()
        case .newAlbums:
            HomeBrowseView(kind: .albums)
        case .recommendedArtists:
            HomeBrowseView(kind: .artists)
        case .homeRecommendation(let page):
            HomeRecommendationPageView(page: page)
        case .recents:
            RecentsView()
        case .playRanking:
            AccountDetailsView(rankingOnly: true)
        case .collections:
            CollectionsView()
        case .librarySection(let section):
            LibrarySectionView(section: section)
        case .cloud:
            CloudView()
        case .search(let query):
            SearchView(query: query)
        case .exploreCategory(let category):
            ExploreCategoryView(category: category)
        }
    }
}

extension View {
    func desktopContentClearance() -> some View { self }

    func pageHeaderTopPadding(_ defaultPadding: CGFloat) -> some View {
        padding(.top, defaultPadding)
    }

    @ViewBuilder
    fileprivate func iPadDestinationBackButton() -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            safeAreaInset(edge: .top, alignment: .leading, spacing: 12) {
                IPadDestinationBackButton()
                    .padding(.leading, 20)
            }
        } else {
            self
        }
    }

    func playerChrome(geometry: MainColumnGeometry) -> some View {
        modifier(PlayerChromeModifier(geometry: geometry))
    }

    @ViewBuilder
    func playerContentInset() -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            modifier(IPadPlayerContentInset())
        } else {
            self
        }
    }

    func appDestinations() -> some View {
        appNavigationBarBackground()
            .modifier(DestinationsModifier())
    }
}

private struct IPadPlayerContentInset: ViewModifier {
    @Environment(\.compactWindowLayout) private var compactWindowLayout

    @ViewBuilder
    func body(content: Content) -> some View {
        if compactWindowLayout {
            content
        } else {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: Theme.Layout.iPadPlayerChromeClearance)
            }
        }
    }
}

private struct IPadDestinationBackButton: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.popDestination) private var popDestination

    var body: some View {
        Button {
            if let popDestination { popDestination() }
            else { dismiss() }
        } label: {
            Image(systemName: "chevron.backward")
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.accent)
        .liquidGlassCircle(interactive: true)
        .accessibilityLabel("返回")
        .accessibilityIdentifier("iPad.destination.back")
    }
}

@MainActor
final class PlayerChromeState: ObservableObject {
    static let shared = PlayerChromeState()
    @Published private(set) var hasCurrentTrack: Bool
    @Published private(set) var showNowPlaying: Bool

    private init() {
        let player = PlayerService.shared
        hasCurrentTrack = player.hasCurrentTrack
        showNowPlaying = player.showNowPlaying
        player.$currentTrack.map { $0 != nil }.removeDuplicates()
            .assign(to: &$hasCurrentTrack)
        player.$showNowPlaying.removeDuplicates()
            .assign(to: &$showNowPlaying)
    }
}

/// Trailing breathing spacer for scrollable pages on iOS 26+.
struct PlayerClearanceSpacer: View {
    var body: some View {
        Color.clear.frame(height: Theme.Layout.scrollBreathingMargin)
    }
}
