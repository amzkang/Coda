import SwiftUI

/// Presentation state for the Kugou account section in Settings.
@MainActor
final class MusicAccountsPresentation: ObservableObject {
    @Published var addingProvider: MusicProvider?
    @Published var errorMessage: String?
    @Published var pendingRemoval: MusicAccount?
}

struct MusicAccountsSection: View {
    @ObservedObject private var manager = MusicAccountManager.shared
    @ObservedObject private var account = AccountStore.shared
    @ObservedObject var presentation: MusicAccountsPresentation
    @State private var isClaimingVIP = false

    var body: some View {
        Section("酷狗概念版账号") {
            ScenePreservingScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(manager.accounts) { item in accountCard(item) }
                    if manager.accounts.isEmpty || manager.isBrowsingAsGuest(.kugou) {
                        guestCard
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .listRowInsets(EdgeInsets())
            .accessibilityIdentifier("musicAccountCards")
            .disabled(manager.isSwitching)

            if account.isLoggedIn {
                Button {
                    Task { await claimDailyVIP() }
                } label: {
                    HStack {
                        Label(
                            KugouMusicAuth.shared.hasClaimedDailyVIPToday ? "今日概念版 VIP 已领取（点击重领）" : "领取今日概念版 VIP",
                            systemImage: KugouMusicAuth.shared.hasClaimedDailyVIPToday ? "checkmark.seal.fill" : "crown.fill"
                        )
                        Spacer()
                        if isClaimingVIP { ProgressView().controlSize(.small) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .disabled(isClaimingVIP || manager.isSwitching)
            }

            Button {
                presentation.addingProvider = .kugou
            } label: {
                actionLabel(manager.accounts.isEmpty ? "登录酷狗概念版" : "添加 / 重新登录账号", systemImage: "person.badge.plus")
            }
            .disabled(manager.isSwitching)

            Button {
                do {
                    Platform.copyToPasteboard(string: try manager.exportLoginData())
                    ToastCenter.shared.show("登录凭证已复制到剪贴板")
                } catch { presentation.errorMessage = error.localizedDescription }
            } label: {
                actionLabel("导出登录凭证到剪贴板", systemImage: "square.and.arrow.up")
            }
            .disabled(manager.isSwitching)

            Button {
                Task {
                    do {
                        let count = try await manager.importLoginData(Platform.pasteboardString ?? "")
                        ToastCenter.shared.show(count > 0 ? "已导入 \(count) 个酷狗账号" : "当前账号已登录，无需重复导入")
                    } catch { presentation.errorMessage = error.localizedDescription }
                }
            } label: {
                actionLabel("从剪贴板导入登录凭证", systemImage: "square.and.arrow.down")
            }
            .disabled(manager.isSwitching)

            if manager.isSwitching { ProgressView("正在切换账号…") }
        }
        .task(id: "\(manager.currentID ?? "guest")|\(manager.accounts.map { "\($0.id):\($0.credentials.hashValue)" }.sorted().joined(separator: "|"))") {
            do { try manager.rememberCurrent() } catch { presentation.errorMessage = error.localizedDescription }
            await manager.refreshMemberships()
        }
    }

    private func claimDailyVIP() async {
        guard !isClaimingVIP else { return }
        isClaimingVIP = true
        defer { isClaimingVIP = false }
        let claimed = await KugouMusicAPI.shared.claimDailyConceptVIPIfNeeded(force: true)
        if claimed {
            await manager.refreshMemberships()
            ToastCenter.shared.show("已触发概念版每日听歌领 VIP")
        } else {
            ToastCenter.shared.show("领取请求未完成，请稍后重试")
        }
    }

    private func accountCard(_ item: MusicAccount) -> some View {
        let isCurrent = manager.currentID == item.id
        return VStack(spacing: 8) {
            CachedAsyncImage(url: item.avatarURL.flatMap(URL.init(string:))) {
                ZStack {
                    Circle().fill(.quaternary.opacity(0.5))
                    Text(String(item.nickname.prefix(1)))
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 72, height: 72)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(isCurrent ? Theme.accent : .clear, lineWidth: 2))
            .overlay(alignment: .bottomTrailing) {
                if isCurrent {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(.white, Theme.accent)
                }
            }
            .padding(.top, 4)
            Text(item.nickname).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text("UID \(item.userID)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            Text(membershipTitle(item))
                .font(.caption)
                .foregroundStyle(item.membership?.membership.isMember == true ? Theme.accent : .secondary)
                .lineLimit(1)
        }
        .padding(.bottom, 4)
        .padding(12)
        .frame(width: 148)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.quaternary.opacity(isCurrent ? 0.9 : 0.5)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(isCurrent ? Theme.accent.opacity(0.6) : .clear, lineWidth: 1))
        .overlay(alignment: .topLeading) {
            AccountValidityBadge(status: manager.validity(for: item)).padding(12)
        }
        .overlay(alignment: .topTrailing) {
            Button(role: .destructive) { presentation.pendingRemoval = item } label: {
                Image(systemName: "minus.circle.fill").font(.system(size: 18)).foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .padding(8)
            .accessibilityLabel("移除\(item.nickname)")
        }
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture {
            guard !isCurrent else { return }
            Task { await perform { try await manager.select(item) } }
        }
        .contextMenu {
            if !isCurrent { Button("切换到此账号", systemImage: "arrow.left.arrow.right") { Task { await perform { try await manager.select(item) } } } }
            Button("移除账号", systemImage: "minus.circle", role: .destructive) { presentation.pendingRemoval = item }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isCurrent ? [.isSelected] : [.isButton])
        .accessibilityHint(isCurrent ? "使用中" : "轻点切换到此账号")
    }

    private var guestCard: some View {
        let isCurrent = manager.isBrowsingAsGuest(.kugou)
        return VStack(spacing: 8) {
            ZStack {
                Circle().strokeBorder(.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                Image(systemName: "person.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(.tertiary)
            }
            .frame(width: 72, height: 72)
            .overlay(Circle().strokeBorder(isCurrent ? Theme.accent : .clear, lineWidth: 2))
            .overlay(alignment: .bottomTrailing) {
                if isCurrent {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(.white, Theme.accent)
                }
            }
            .padding(.top, 4)
            Text(isCurrent ? "游客" : "未登录").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
            Text(MusicProvider.kugou.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Button("登录") { presentation.addingProvider = .kugou }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .buttonStyle(.borderless)
                .lineLimit(1)
        }
        .padding(.bottom, 4)
        .padding(12)
        .frame(width: 148)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.quaternary.opacity(isCurrent ? 0.9 : 0.25)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(isCurrent ? Theme.accent.opacity(0.6) : Color.secondary.opacity(0.2),
                          style: StrokeStyle(lineWidth: 1, dash: isCurrent ? [] : [5, 4])))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture {
            guard !isCurrent else { return }
            Task { await perform { try await manager.browseAsGuest(.kugou) } }
        }
    }

    private func actionLabel(_ title: LocalizedStringKey, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
    }

    private func perform(_ action: () async throws -> Void) async {
        do { try await action() } catch { presentation.errorMessage = error.localizedDescription }
    }
    private func membershipTitle(_ item: MusicAccount) -> String { manager.membershipTitle(for: item) }
}

struct AccountValidityBadge: View {
    let status: MusicAccountValidity

    var body: some View {
        StatusDot(color: color, isChecking: status == .checking, help: status.rawValue,
                  accessibilityLabel: "登录状态：\(status.rawValue)")
    }

    private var color: Color {
        switch status {
        case .valid: return .green
        case .invalid: return .red
        case .checking, .unknown: return .gray
        }
    }
}

struct StatusDot: View {
    let color: Color
    var isChecking = false
    let help: String
    let accessibilityLabel: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isPulsing)) { context in
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .opacity(opacity(at: context.date))
        }
        .frame(width: 8, height: 8)
        .animation(.easeInOut(duration: 0.25), value: color)
        .animation(.easeInOut(duration: 0.25), value: isChecking)
        .help(help)
        .accessibilityElement()
        .accessibilityLabel(accessibilityLabel)
    }

    private var isPulsing: Bool { isChecking && !reduceMotion }

    private func opacity(at date: Date) -> Double {
        guard isChecking else { return 1 }
        guard isPulsing else { return 0.5 }
        let phase = (sin(date.timeIntervalSinceReferenceDate * .pi / 0.75) + 1) / 2
        return 0.25 + 0.55 * phase
    }
}

struct MusicAccountsPresenter: ViewModifier {
    @ObservedObject var presentation: MusicAccountsPresentation
    @ObservedObject private var manager = MusicAccountManager.shared

    func body(content: Content) -> some View {
        content
            .sheet(item: $presentation.addingProvider) { LoginSheet(addingProvider: $0) }
            .alert("账号操作失败", isPresented: Binding(get: { presentation.errorMessage != nil }, set: { if !$0 { presentation.errorMessage = nil } })) {
                Button("好", role: .cancel) { presentation.errorMessage = nil }
            } message: { Text(presentation.errorMessage ?? "") }
            .confirmationDialog("移除此账号？", isPresented: Binding(get: { presentation.pendingRemoval != nil }, set: { if !$0 { presentation.pendingRemoval = nil } }), titleVisibility: .visible) {
                if let item = presentation.pendingRemoval {
                    Button("移除账号", role: .destructive) {
                        Task {
                            do { try await manager.remove(item) } catch { presentation.errorMessage = error.localizedDescription }
                            presentation.pendingRemoval = nil
                        }
                    }
                }
                Button("取消", role: .cancel) { presentation.pendingRemoval = nil }
            } message: { Text("移除本机保存的登录凭证，之后可以重新登录。") }
    }
}

/// Thin wrapper so all callers of `LoginSheet()` open `KugouLoginView`.
struct LoginSheet: View {
    var addingProvider: MusicProvider? = nil
    var body: some View {
        KugouLoginView(addsAccount: addingProvider != nil)
    }
}
