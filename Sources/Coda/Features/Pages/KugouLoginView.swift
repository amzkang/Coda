import CoreImage.CIFilterBuiltins
import Photos
import SwiftUI
import UIKit

/// Native iOS 26 Liquid Glass login sheet for Kugou Concept Edition (酷狗概念版).
/// Supports QR code scan (with one-tap Save to Photos + background resume) and credential import.
struct KugouLoginView: View {
    var addsAccount = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var account: AccountStore

    enum LoginMethod: String, CaseIterable, Identifiable {
        case qrCode = "扫码登录"
        case credentials = "凭证导入"
        var id: String { rawValue }
    }

    enum QRPhase: Equatable {
        case loading
        case ready
        case scanned
        case expired
        case error(String)
    }

    @State private var method: LoginMethod = .qrCode

    // QR Login state
    @State private var qrPhase: QRPhase = .loading
    @State private var qrImage: UIImage?
    @State private var pendingKey: String?
    @State private var pollTask: Task<Void, Never>?
    @State private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    @State private var isSavingPhoto = false
    @State private var savedPhotoNotice: String?

    // Credential import state
    @State private var userIDInput = ""
    @State private var tokenInput = ""
    @State private var midInput = ""
    @State private var dfidInput = ""
    @State private var showAdvancedFields = false
    @State private var isImporting = false
    @State private var importError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    headerBanner

                    Picker("登录方式", selection: $method) {
                        ForEach(LoginMethod.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 4)

                    switch method {
                    case .qrCode:
                        qrLoginSection
                    case .credentials:
                        credentialImportSection
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("登录酷狗概念版")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .onAppear {
            if method == .qrCode && pendingKey == nil {
                startQRFlow()
            }
        }
        .onDisappear {
            stopPolling()
            endBackgroundTask()
        }
        .onChange(of: method) { _, newValue in
            if newValue == .qrCode, pendingKey == nil, qrPhase != .loading {
                startQRFlow()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard method == .qrCode else { return }
            switch phase {
            case .background:
                if pendingKey != nil, qrPhase == .ready || qrPhase == .scanned {
                    beginBackgroundTask()
                }
            case .active:
                endBackgroundTask()
                if let key = pendingKey, qrPhase == .ready || qrPhase == .scanned {
                    resumePolling(key: key)
                }
            default:
                break
            }
        }
    }

    // MARK: - Header

    private var headerBanner: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(Theme.accentGradient.opacity(0.18))
                    .frame(width: 68, height: 68)
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundStyle(Theme.accentGradient)
            }
            Text("酷狗概念版账号")
                .font(.title3.bold())
            Text("支持酷狗概念版 App 扫码登录，或直接导入 PC 端 MusicGo / 剪贴板凭证。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    // MARK: - QR Code Login

    private var qrLoginSection: some View {
        VStack(spacing: 18) {
            LoginQRCodeFrame(
                image: qrImage,
                obscuresImage: qrPhase == .scanned || qrPhase == .expired
            ) {
                qrOverlay
            }

            statusLine

            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    Button {
                        Task { await saveQRCodeToPhotos() }
                    } label: {
                        Label(isSavingPhoto ? "保存中…" : "保存到相册", systemImage: "square.and.arrow.down")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .background(Theme.accentGradient, in: Capsule())
                    .disabled(qrImage == nil || qrPhase == .expired || isSavingPhoto)

                    Button {
                        startQRFlow()
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 18)
                            .frame(height: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.primary)
                    .liquidGlassCapsule(interactive: true)
                    .disabled(qrPhase == .loading)
                }
            }

            if let savedPhotoNotice {
                Label(savedPhotoNotice, systemImage: "checkmark.circle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Theme.accent)
                    .transition(.opacity)
            }

            VStack(alignment: .leading, spacing: 8) {
                Label("单机操作步骤", systemImage: "iphone.and.arrow.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("1. 点按「保存到相册」将上方二维码存入系统相册。\n2. 打开「酷狗概念版」App，进入扫一扫并从相册选择该二维码确认登录。\n3. 返回 MusicGo，登录状态会自动同步完成。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassCard(cornerRadius: 16)
        }
    }

    @ViewBuilder
    private var qrOverlay: some View {
        switch qrPhase {
        case .scanned:
            VStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(.green)
                Text("已扫码，请在酷狗确认")
                    .font(.footnote.weight(.semibold))
            }
            .padding(16)
            .liquidGlassCard(cornerRadius: 14)
        case .expired:
            Button {
                startQRFlow()
            } label: {
                VStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise.circle.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(Theme.accent)
                    Text("二维码已过期，点击刷新")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                }
                .padding(16)
                .liquidGlassCard(cornerRadius: 14, interactive: true)
            }
            .buttonStyle(.plain)
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        switch qrPhase {
        case .loading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在获取登录二维码…").foregroundStyle(.secondary)
            }
            .font(.subheadline)
        case .ready:
            Text("请使用「酷狗概念版」App 扫描上方二维码")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        case .scanned:
            Text("扫码成功，等待在酷狗概念版中确认登录…")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.accent)
        case .expired:
            Text("二维码已过期，请刷新后重试")
                .font(.subheadline)
                .foregroundStyle(.orange)
        case .error(let msg):
            Text(msg)
                .font(.subheadline)
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
        }
    }

    // MARK: - Credential Import

    private var credentialImportSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Text("一键导入")
                    .font(.subheadline.weight(.semibold))
                Text("支持直接粘贴 PC 端 MusicGo 的 config.json、Coda 导出的登录 JSON，或 `userid=...; token=...` 格式。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button {
                    Task { await importFromClipboard() }
                } label: {
                    HStack {
                        if isImporting {
                            ProgressView().controlSize(.small).tint(.white)
                        } else {
                            Image(systemName: "doc.on.clipboard.fill")
                        }
                        Text(isImporting ? "正在导入并验证…" : "从剪贴板一键导入")
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .foregroundStyle(.white)
                    .background(Theme.accentGradient, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isImporting)
            }
            .padding(16)
            .liquidGlassCard(cornerRadius: 18)

            VStack(alignment: .leading, spacing: 12) {
                Text("手动输入凭证")
                    .font(.subheadline.weight(.semibold))

                VStack(spacing: 10) {
                    TextField("User ID（纯数字）", text: $userIDInput)
                        .keyboardType(.numberPad)
                        .textContentType(.username)
                        .padding(12)
                        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    SecureField("Token", text: $tokenInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(12)
                        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    DisclosureGroup("高级设备参数（可选）", isExpanded: $showAdvancedFields) {
                        VStack(spacing: 10) {
                            TextField("MID（可选，留空自动生成）", text: $midInput)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(12)
                                .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            TextField("DFID（可选，留空自动生成）", text: $dfidInput)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(12)
                                .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .padding(.top, 8)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                if let importError {
                    Text(importError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Button {
                    Task { await submitManualCredentials() }
                } label: {
                    HStack {
                        if isImporting { ProgressView().controlSize(.small) }
                        Text("验证并登录")
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .foregroundStyle(canSubmitManual ? Theme.accent : .secondary)
                    .liquidGlassCapsule(interactive: canSubmitManual)
                }
                .buttonStyle(.plain)
                .disabled(!canSubmitManual || isImporting)
            }
            .padding(16)
            .liquidGlassCard(cornerRadius: 18)
        }
    }

    private var canSubmitManual: Bool {
        !userIDInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Actions

    private func startQRFlow() {
        stopPolling()
        savedPhotoNotice = nil
        qrPhase = .loading
        qrImage = nil
        pendingKey = nil

        pollTask = Task {
            do {
                let login = try await KugouMusicAPI.shared.qrKey()
                try Task.checkCancellation()
                pendingKey = login.key
                qrImage = Self.makeQRImage(from: login.url)
                qrPhase = .ready
                await runPollLoop(key: login.key)
            } catch is CancellationError {
                return
            } catch {
                qrPhase = .error(error.localizedDescription)
            }
        }
    }

    private func resumePolling(key: String) {
        stopPolling()
        pollTask = Task {
            await runPollLoop(key: key)
        }
    }

    private func runPollLoop(key: String) async {
        while !Task.isCancelled {
            do {
                let state = try await KugouMusicAPI.shared.pollQR(key: key)
                try Task.checkCancellation()
                switch state {
                case .waiting:
                    if qrPhase != .ready { qrPhase = .ready }
                case .scanned:
                    qrPhase = .scanned
                case .expired:
                    qrPhase = .expired
                    pendingKey = nil
                    return
                case .error(let message):
                    qrPhase = .error(message)
                    return
                case .success(let credentials):
                    await completeQRLogin(credentials: credentials)
                    return
                }
            } catch is CancellationError {
                return
            } catch {
                // Keep polling through brief background/network hiccups.
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private func completeQRLogin(credentials: [String: String]) async {
        let nickname = credentials["nickname"] ?? "酷狗用户"
        do {
            if addsAccount {
                let added = try await MusicAccountManager.shared.addAccount(
                    provider: .kugou, credentials: credentials, nickname: nickname
                )
                ToastCenter.shared.show(MusicAccountManager.shared.addedMessage(for: added))
            } else {
                try await MusicAccountManager.shared.saveAndActivate(
                    provider: .kugou, credentials: credentials, nickname: nickname
                )
                ToastCenter.shared.show("已登录酷狗概念版")
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            dismiss()
        } catch {
            qrPhase = .error(error.localizedDescription)
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func beginBackgroundTask() {
        guard backgroundTaskID == .invalid else { return }
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "KugouQRLoginPoll") {
            Task { @MainActor in endBackgroundTask() }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskID)
        backgroundTaskID = .invalid
    }

    private func saveQRCodeToPhotos() async {
        guard let qrImage, !isSavingPhoto else { return }
        isSavingPhoto = true
        defer { isSavingPhoto = false }

        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            ToastCenter.shared.show("请在系统设置中允许 MusicGo 添加图片到相册")
            return
        }
        let exportImage = Self.paddedImageForAlbum(qrImage)
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: exportImage)
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            withAnimation { savedPhotoNotice = "已保存到相册，现在可前往酷狗概念版扫码" }
            ToastCenter.shared.show("登录二维码已保存到相册")
        } catch {
            ToastCenter.shared.show("保存失败：\(error.localizedDescription)")
        }
    }

    private func importFromClipboard() async {
        let raw = UIPasteboard.general.string ?? ""
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            importError = "剪贴板为空，请先复制酷狗凭证或配置文件内容。"
            return
        }
        isImporting = true
        importError = nil
        defer { isImporting = false }
        do {
            let count = try await MusicAccountManager.shared.importLoginData(raw, activateIfLoggedOut: !addsAccount)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            ToastCenter.shared.show(count > 0 ? "已成功导入 \(count) 个酷狗账号" : "账号已登录")
            dismiss()
        } catch {
            importError = error.localizedDescription
        }
    }

    private func submitManualCredentials() async {
        isImporting = true
        importError = nil
        defer { isImporting = false }
        do {
            try await MusicAccountManager.shared.loginWithCredentials(
                userID: userIDInput,
                token: tokenInput,
                mid: midInput.isEmpty ? nil : midInput,
                dfid: dfidInput.isEmpty ? nil : dfidInput
            )
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            ToastCenter.shared.show("酷狗概念版凭证验证成功")
            dismiss()
        } catch {
            importError = error.localizedDescription
        }
    }

    // MARK: - QR Image Helpers

    private static func makeQRImage(from text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    /// Adds a generous white quiet zone so Kugou's photo scanner detects the QR code reliably.
    private static func paddedImageForAlbum(_ qr: UIImage) -> UIImage {
        let size = CGSize(width: 720, height: 720)
        let inset: CGFloat = 80
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            ctx.cgContext.interpolationQuality = .none
            qr.draw(in: CGRect(x: inset, y: inset, width: size.width - inset * 2, height: size.height - inset * 2))
        }
    }
}
