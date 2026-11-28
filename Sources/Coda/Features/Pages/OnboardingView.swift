import SwiftUI

/// First-launch guide in one sheet: disclaimer, then Kugou Concept Edition sign-in.
struct OnboardingView: View {
    enum Step: Hashable { case disclaimer, signIn }

    var steps: [Step] = [.disclaimer, .signIn]
    var onAcceptDisclaimer: () -> Void = {}
    var onDeclineDisclaimer: (() -> Void)? = nil
    var onFinish: () -> Void

    @ObservedObject private var account = AccountStore.shared
    @ObservedObject private var manager = MusicAccountManager.shared
    @State private var showKugouLogin = false
    @State private var index = 0

    private var current: Step { steps.indices.contains(index) ? steps[index] : .signIn }

    var body: some View {
        VStack(spacing: 0) {
            if steps.count > 1 {
                HStack(spacing: 6) {
                    ForEach(steps.indices, id: \.self) { i in
                        Capsule()
                            .fill(i == index ? Theme.accent : Color.secondary.opacity(0.3))
                            .frame(width: i == index ? 18 : 6, height: 6)
                    }
                }
                .padding(.top, 14)
                .animation(.spring(duration: 0.3), value: index)
                .accessibilityElement()
                .accessibilityLabel("第 \(index + 1) 步，共 \(steps.count) 步")
            }
            ZStack {
                switch current {
                case .disclaimer:
                    DisclaimerView(onAgree: {
                        onAcceptDisclaimer()
                        advance()
                    }, onDecline: onDeclineDisclaimer)
                    .transition(.asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .leading)).combined(with: .opacity))
                case .signIn:
                    signInPage
                        .transition(.asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .leading)).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
        .interactiveDismissDisabled()
        .sheet(isPresented: $showKugouLogin) {
            KugouLoginView()
                .environmentObject(account)
        }
        .onChange(of: account.isLoggedIn) { _, loggedIn in
            guard loggedIn, current == .signIn else { return }
            showKugouLogin = false
            onFinish()
        }
    }

    private func advance() {
        if index + 1 < steps.count {
            withAnimation(.spring(duration: 0.4)) { index += 1 }
        } else {
            onFinish()
        }
    }

    private var signInPage: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 28)
            Image("CodaLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 88, height: 88)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: Theme.accent.opacity(0.25), radius: 14, y: 6)
                .accessibilityHidden(true)

            Text("欢迎使用 MusicGo")
                .font(.system(size: 30, weight: .bold))
                .padding(.top, 22)

            Text("专为 iOS 26 液态玻璃设计的酷狗概念版音乐客户端。\n登录后可同步歌单、每日推荐、云盘、无损音质并自动领取概念版每日 VIP。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
                .padding(.horizontal, 8)

            VStack(spacing: 12) {
                Button { showKugouLogin = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.system(size: 20, weight: .semibold))
                        Text("登录酷狗概念版")
                            .font(.body.weight(.semibold))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .opacity(0.8)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .frame(height: 54)
                    .background(Theme.accentGradient, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(manager.isSwitching)
            }
            .padding(.top, 32)

            Spacer(minLength: 24)
            Button("稍后再说（游客浏览）", action: onFinish)
                .buttonStyle(.plain)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.bottom, 26)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: 440)
        .frame(maxWidth: .infinity)
    }
}

/// Presents the first-launch guide: disclaimer until accepted, and sign-in for users without an account.
struct FirstLaunchOnboarding: ViewModifier {
    @ObservedObject private var account = AccountStore.shared
    @AppStorage("onboarding.completed") private var completed = false
    @AppStorage(Disclaimer.acceptedVersionKey) private var acceptedDisclaimer = 0
    @State private var steps: [OnboardingView.Step] = []
    @State private var isPresented = false

    func body(content: Content) -> some View {
        content
            .task {
                guard !CodaPaths.isOfflineUITest else { return }
                if !completed, account.hasAuthCookie || !MusicAccountManager.shared.accounts.isEmpty {
                    completed = true
                }
                var pending: [OnboardingView.Step] = []
                if acceptedDisclaimer < Disclaimer.version { pending.append(.disclaimer) }
                if !completed { pending.append(.signIn) }
                steps = pending
                isPresented = !pending.isEmpty
            }
            .sheet(isPresented: $isPresented) {
                OnboardingView(steps: steps,
                               onAcceptDisclaimer: { acceptedDisclaimer = Disclaimer.version },
                               onDeclineDisclaimer: declineHandler,
                               onFinish: { completed = true; isPresented = false })
                    .environmentObject(account)
            }
    }

    private var declineHandler: (() -> Void)? {
        {
            UIApplication.shared.perform(#selector(NSXPCConnection.suspend))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { exit(0) }
        }
    }
}
