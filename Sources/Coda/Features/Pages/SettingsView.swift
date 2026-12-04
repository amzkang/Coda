import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsManager
    @EnvironmentObject private var account: AccountStore
    @StateObject private var accountsPresentation = MusicAccountsPresentation()
    @Environment(\.openDestination) private var openDestination
    @StateObject private var storageModel = StorageSpaceModel()
    @State private var pendingStorageDeletion: StorageItem?
    @State private var automaticCacheLimitMB: Int?
    @State private var showsDisclaimer = false
    #if DEBUG
    @State private var showsOnboardingPreview = false
    #endif

    private enum SettingsPage: Hashable {
        case licenses
    }

    private var usesMainColumn: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    var body: some View {
        settingsForm
            .accessibilityIdentifier("settingsForm")
    }

    private var settingsForm: some View {
        Form {
            Group {
                MusicAccountsSection(presentation: accountsPresentation)

                Section {
                    Toggle(isOn: $settings.showLockScreenCoverLyrics) {
                        Label("锁屏封面歌词", systemImage: "photo.on.rectangle.angled")
                    }
                    Toggle(isOn: $settings.showLockScreenSubtitleLyrics) {
                        Label("锁屏标题栏 / 蓝牙歌词", systemImage: "text.bubble")
                    }
                } header: {
                    Text("锁屏歌词")
                } footer: {
                    Text("锁屏封面歌词仅在锁屏后叠加到专辑封面（避免解锁状态下灵动岛封面随歌词反复翻页）；标题栏歌词同步显示到锁屏副标题、灵动岛与蓝牙车载屏幕。暂停或无歌词时自动恢复原封面与歌手名。")
                }

                #if DEBUG
                TemporarySettingsSection(showOnboarding: { showsOnboardingPreview = true })
                #endif

                StorageSpaceSections(model: storageModel, pendingDeletion: $pendingStorageDeletion,
                                     automaticLimitMB: automaticCacheLimitMB) {
                    openDestination(.downloaded)
                }

                if usesMainColumn {
                    AboutSections(licensesRoute: Destination.openSourceLicenses, showsDisclaimer: $showsDisclaimer)
                } else {
                    AboutSections(licensesRoute: SettingsPage.licenses, showsDisclaimer: $showsDisclaimer)
                }
            }
            .pageFormRows()
        }
        .pageFormStyle()
        .nativeTabBarScrolling()
        .modifier(MusicAccountsPresenter(presentation: accountsPresentation))
        .storageSpaceHost(model: storageModel, pendingDeletion: $pendingStorageDeletion,
                          automaticLimitMB: $automaticCacheLimitMB)
        .sheet(isPresented: $showsDisclaimer) { DisclaimerView() }
        #if DEBUG
        .sheet(isPresented: $showsOnboardingPreview) {
            OnboardingView(onDeclineDisclaimer: { showsOnboardingPreview = false },
                           onFinish: { showsOnboardingPreview = false })
        }
        #endif
        .navigationDestination(for: SettingsPage.self) { page in
            switch page {
            case .licenses:
                OpenSourceLicensesView()
            }
        }
    }
}
