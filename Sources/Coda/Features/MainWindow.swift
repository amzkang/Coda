import SwiftUI

/// Native iOS 26 iPad split-view / compact-tab shell for MusicGo.
struct MainWindow: View {
    private let externalPath: Binding<[Destination]>?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.nowPlayingTransitionNamespace) private var compactPlayerNamespace
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var activeSizeClass: UserInterfaceSizeClass?
    @StateObject private var scrollPositions = SceneScrollPositionStore()
    @State private var viewportSize = SceneViewportSize()

    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var settings: SettingsManager
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var artworkStore: NowPlayingArtworkStore

    @State private var compactWindowLayout = false
    @State private var compactSelectedTab: IOSTab = .home
    @State private var selection: SidebarItem = .home
    @State private var sidebarSearchFocusRequested = false
    @State private var localPath: [Destination] = []
    @State private var showLogin = false
    @State private var mainColumnGeometry = MainColumnGeometry()

    init(path: Binding<[Destination]>? = nil) {
        externalPath = path
    }

    private var path: [Destination] {
        get { externalPath?.wrappedValue ?? localPath }
        nonmutating set {
            if let externalPath { externalPath.wrappedValue = newValue }
            else { localPath = newValue }
        }
    }

    private var pathBinding: Binding<[Destination]> {
        externalPath ?? $localPath
    }

    private var sidebarSelection: Binding<SidebarItem> {
        Binding(get: { selection }, set: selectSidebarItem)
    }

    private func selectSidebarItem(_ item: SidebarItem) {
        path = []
        selection = item
    }

    private func navigate(to destination: Destination) {
        if compactWindowLayout {
            path.appendIfNotCurrent(destination)
        } else if let item = destination.sidebarRoot {
            selectSidebarItem(item)
        } else {
            path.appendIfNotCurrent(destination)
        }
    }

    var body: some View {
        GeometryReader { viewport in
            let size = viewportSize.resolved(viewport.size, active: scenePhase == .active)
            windowContent
                .environment(\.sceneScrollStore, scrollPositions)
                .environment(\.horizontalSizeClass,
                    UIDevice.current.userInterfaceIdiom == .pad ? (compactWindowLayout ? .compact : .regular) :
                        (scenePhase == .active ? horizontalSizeClass : (activeSizeClass ?? horizontalSizeClass)))
                .frame(width: size.width, height: size.height)
                .onAppear {
                    if scenePhase == .active { compactWindowLayout = viewport.size.width < WindowLayout.compactWidth }
                    viewportSize.record(viewport.size, active: scenePhase == .active)
                    if scenePhase == .active { activeSizeClass = horizontalSizeClass }
                }
                .onChange(of: horizontalSizeClass) { _, sizeClass in
                    if scenePhase == .active { activeSizeClass = sizeClass }
                }
                .onChange(of: viewport.size) { _, size in
                    if scenePhase == .active { compactWindowLayout = size.width < WindowLayout.compactWidth }
                    viewportSize.record(size, active: scenePhase == .active)
                }
                .onChange(of: scenePhase) { _, phase in
                    viewportSize.record(viewport.size, active: phase == .active)
                    if phase == .active {
                        compactWindowLayout = viewport.size.width < WindowLayout.compactWidth
                        activeSizeClass = horizontalSizeClass
                    }
                }
        }
        .modifier(IPadSplitStyle())
        .background {
            if !compactWindowLayout {
                IPadMainColumnGeometryReader(geometry: mainColumnGeometry)
            }
        }
        .backgroundPreferenceValue(AppPageBackgroundKey.self) { color in
            (color ?? Theme.LikedMusic.background(colorScheme))
                .ignoresSafeArea(.container)
        }
        .coordinateSpace(name: "mainWindow")
        .playerChrome(geometry: mainColumnGeometry)
        .environment(\.compactWindowLayout, compactWindowLayout)
        .environment(\.openLogin, { showLogin = true })
        .environment(\.openDestination, openDestination)
        .onReceive(NotificationCenter.default.publisher(for: .showDownloadedMusic)) { _ in
            openDestination(.downloaded)
        }
        .onReceive(NotificationCenter.default.publisher(for: .showSettings)) { _ in
            player.showNowPlaying = false
            selectSidebarItem(.settings)
        }
        .task {
            await DownloadManager.shared.start()
            if CodaPaths.isOfflineUITest { selection = .downloaded }
            await account.bootstrap()
        }
        .onChange(of: account.sessionRevision) { _, _ in
            path = []
            if selection != .settings { selection = .home }
        }
        .sheet(isPresented: $showLogin) {
            LoginSheet()
        }
        .modifier(FirstLaunchOnboarding())
    }

    @ViewBuilder
    private var windowContent: some View {
        if compactWindowLayout {
            compactTabInterface
        } else {
            ZStack(alignment: .bottom) {
                splitInterface
                IPadMainColumnPlayerBar(geometry: mainColumnGeometry)
            }
        }
    }

    private var compactTabInterface: some View {
        TabView(selection: $compactSelectedTab) {
            Tab("推荐", systemImage: "sparkles", value: .home) {
                NavigationStack(path: pathBinding) {
                    HomeView().appDestinations()
                }
            }
            Tab("我的", systemImage: "music.note.house.fill", value: .library) {
                NavigationStack(path: pathBinding) {
                    LibraryView(showLogin: $showLogin).appDestinations()
                }
            }
            Tab(value: .search, role: .search) {
                NavigationStack(path: pathBinding) {
                    SearchView(query: "").id(account.sessionRevision).appDestinations()
                }
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory {
            CompactIPadMiniPlayerAccessory(transitionNamespace: compactPlayerNamespace)
        }
    }

    private var splitInterface: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            SidebarView(selection: sidebarSelection, onSearchSelected: {
                path = []
                sidebarSearchFocusRequested = true
            })
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            IPadDetailColumnContent(geometry: mainColumnGeometry) {
                detailStack
            }
            .overlay {
                if settings.showMainWindowAmbientBackground {
                    MainWindowAmbientBackground(
                        colors: artworkStore.colors,
                        intensity: settings.mainWindowAmbientBackgroundIntensity
                    )
                    .ignoresSafeArea(.container, edges: [.top, .bottom])
                }
            }
        }
    }

    private var detailStack: some View {
        NavigationStack(path: pathBinding) {
            SidebarDestinationView(item: selection, searchFocusRequested: $sidebarSearchFocusRequested, onPlaylistDeleted: { selection = .home })
                .environment(\.sceneScrollPage, .init(section: selection, path: []))
                .playerContentInset()
                .appDestinations()
        }
        .environment(\.mainColumnGeometry, mainColumnGeometry)
        .environment(\.popDestination, {
            guard !path.isEmpty else { return }
            path.removeLast()
        })
        .environment(\.sceneScrollPage, .init(section: selection, path: []))
        .onChange(of: path) { _, destinations in
            if !compactWindowLayout, let item = destinations.last?.sidebarRoot {
                selectSidebarItem(item)
            }
            if !destinations.isEmpty { sidebarSearchFocusRequested = false }
            scrollPositions.offsets = scrollPositions.offsets.filter { key, _ in
                key.page.section != selection || key.page.path.isEmpty
                    || key.page.path.allSatisfy { destinations.contains($0) }
            }
        }
        .onChange(of: selection) { _, next in
            if next != .search { sidebarSearchFocusRequested = false }
            path = []
        }
    }

    private func openDestination(_ destination: Destination) {
        player.showNowPlaying = false
        navigate(to: destination)
    }
}

private struct CompactIPadMiniPlayerAccessory: View {
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    let transitionNamespace: Namespace.ID?

    var body: some View {
        let isInline = placement.map { $0 == .inline } ?? false
        IOSMiniPlayerBar(presentation: isInline ? .inlineAccessory : .bottomAccessory)
            .nowPlayingTransitionSource(in: transitionNamespace)
    }
}

// MARK: - Toast

struct ToastView: View {
    let toast: Toast

    var body: some View {
        Text(toast.message)
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .liquidGlassCapsule(interactive: false)
            .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
    }
}

struct ToastOverlay: ViewModifier {
    @ObservedObject private var center = ToastCenter.shared
    var enabled = true
    var topPadding: CGFloat = 8

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            ZStack {
                if enabled, let toast = center.current {
                    ToastView(toast: toast)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .padding(.top, topPadding)
                }
            }
            .allowsHitTesting(false)
            .animation(.spring(duration: 0.3), value: center.current)
        }
    }
}

/// Shared root / destination view for iPad sidebar items.
struct SidebarDestinationView: View {
    let item: SidebarItem
    var searchFocusRequested: Binding<Bool> = .constant(false)
    var onPlaylistDeleted: (() -> Void)? = nil
    @EnvironmentObject private var account: AccountStore
    @Environment(\.openLogin) private var openLogin

    @ViewBuilder
    var body: some View {
        switch item {
        case .downloaded:
            DownloadedMusicView()
        case .home:
            HomeView()
        case .fm:
            FMView()
        case .account:
            AccountDetailsView()
        case .settings:
            SettingsView()
                .navigationTitle("设置")
        case .search:
            SearchView(query: "", focusRequested: searchFocusRequested).id(account.sessionRevision)
        case .likedSongs:
            if let playlist = account.likedSongsPlaylist {
                PlaylistDetailView(playlistID: playlist.id, isLikedList: true)
                    .id(playlist.id)
            } else {
                loginPrompt
            }
        case .daily:
            DailySongsView()
        case .recents:
            RecentsView()
        case .collections:
            CollectionsView()
        case .cloud:
            CloudView()
        case .playlist(let id):
            PlaylistDetailView(playlistID: id, onDeleted: onPlaylistDeleted)
                .id(id)
        }
    }

    private var loginPrompt: some View {
        VStack(spacing: 16) {
            Image(systemName: "heart.circle")
                .font(.system(size: 48))
                .foregroundStyle(.tertiary)
            Text("登录后查看你喜欢的音乐")
                .font(.headline)
            Button("登录酷狗概念版") { openLogin() }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
