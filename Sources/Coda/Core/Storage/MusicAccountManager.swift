import Combine
import Foundation

struct MusicAccount: Codable, Identifiable {
    let id: String
    let provider: MusicProvider
    let userID: String
    var nickname: String
    var credentials: [String: String]
    var membership: MusicMembershipSnapshot? = nil
    var avatarURL: String? = nil
}

enum MusicAccountValidity: String {
    case checking = "验证中…"
    case valid = "有效"
    case invalid = "失效"
    case unknown = "暂无法验证"
}

@MainActor
final class MusicAccountManager: ObservableObject {
    static let shared = MusicAccountManager()
    @Published private(set) var accounts: [MusicAccount] = []
    @Published private(set) var isSwitching = false
    @Published private(set) var refreshingMembershipIDs: Set<String> = []
    @Published private(set) var failedMembershipIDs: Set<String> = []
    @Published private var validityResults: [String: (credentials: [String: String], status: MusicAccountValidity)] = [:]
    @Published private var validityChecks: [String: UUID] = [:]

    private let key = "music.savedAccounts.v1"

    private init() {
        if let data = ProviderCredentialDefaults.shared.data(forKey: key),
           let saved = try? JSONDecoder().decode([MusicAccount].self, from: data) {
            accounts = saved.filter { $0.provider == .kugou }
        }
    }

    var currentAccount: MusicAccount? {
        guard let id = currentID else { return nil }
        return accounts.first { $0.id == id }
    }

    func validity(for item: MusicAccount) -> MusicAccountValidity {
        if let result = validityResults[item.id], result.credentials == item.credentials { return result.status }
        return validityChecks[item.id] == nil ? .unknown : .checking
    }

    private func checkValidity(_ item: MusicAccount) async {
        let check = UUID()
        validityChecks[item.id] = check
        defer { if validityChecks[item.id] == check { validityChecks[item.id] = nil } }
        let status: MusicAccountValidity
        do {
            status = try await KugouMusicAPI.shared.loginValidity(credentials: item.credentials)
        } catch is CancellationError { return }
        catch let error as URLError where error.code == .cancelled { return }
        catch { status = .unknown }
        guard accounts.contains(where: { $0.id == item.id && $0.credentials == item.credentials }) else { return }
        validityResults[item.id] = (item.credentials, status)
    }

    var currentID: String? {
        let account = AccountStore.shared
        guard account.isLoggedIn else { return nil }
        let uid = KugouMusicAuth.shared.userId
        return uid.isEmpty ? nil : "kugou:\(uid)"
    }

    func rememberCurrent() throws {
        let account = AccountStore.shared
        guard let id = currentID, let profile = account.profile else { return }
        let credentials = KugouMusicAuth.shared.exportedCredentials
        var item = MusicAccount(id: id, provider: .kugou, userID: KugouMusicAuth.shared.userId,
                                nickname: profile.nickname, credentials: credentials)
        let existing = accounts.first { $0.id == id }
        item.membership = existing?.membership
        item.avatarURL = profile.avatarUrl.flatMap { $0.isEmpty ? nil : $0 } ?? existing?.avatarURL
        var next = accounts.filter { $0.id != id }; next.append(item)
        try persist(next)
    }

    struct LoginTransfer: Codable {
        let format: String
        let version: Int
        let accounts: [MusicAccount]
    }

    enum TransferError: LocalizedError {
        case empty, invalid, invalidCredentials
        var errorDescription: String? {
            switch self {
            case .empty: return "没有可导出的登录数据，请先登录酷狗概念版账号。"
            case .invalid: return "剪贴板中未识别到有效的酷狗凭证（支持导出 JSON、MusicGo 配置或 userid/token）。"
            case .invalidCredentials: return "酷狗凭证无效或已过期，请核对 User ID 与 Token 后重试。"
            }
        }
    }

    func exportLoginData() throws -> String {
        try rememberCurrent()
        guard !accounts.isEmpty else { throw TransferError.empty }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(LoginTransfer(format: "coda-login", version: 1, accounts: accounts))
        return String(decoding: data, as: UTF8.self)
    }

    /// Parses multiple credential formats:
    /// 1) Coda / MusicGo transfer JSON (`coda-login`)
    /// 2) Flat JSON (`{"userid":"...","token":"..."}`) or PC MusicGo `config.json` snippet (`"酷狗概念版": {...}`)
    /// 3) Cookie / key-value lines (`userid=123; token=abc`)
    static func parseImportedCredentials(_ rawText: String) throws -> [MusicAccount] {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 5_000_000 else { throw TransferError.invalid }

        // Format 1: coda-login transfer payload
        if let transfer = try? JSONDecoder().decode(LoginTransfer.self, from: Data(text.utf8)),
           transfer.format == "coda-login", transfer.version == 1 {
            let valid = transfer.accounts.filter { item in
                let uid = (item.credentials["userid"] ?? item.credentials["user_id"] ?? "").filter(\.isNumber)
                return !uid.isEmpty && item.credentials["token"]?.isEmpty == false
            }
            if !valid.isEmpty { return valid }
        }

        // Format 2: Generic JSON object (flat or PC MusicGo config.json pluginVars)
        if let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] {
            if let account = extractKugouAccount(from: json) { return [account] }
            if let pluginVars = json["pluginVars"] as? [String: Any] {
                for (_, value) in pluginVars {
                    if let dict = value as? [String: Any], let account = extractKugouAccount(from: dict) {
                        return [account]
                    }
                }
            }
            for (_, value) in json {
                if let dict = value as? [String: Any], let account = extractKugouAccount(from: dict) {
                    return [account]
                }
            }
        }

        // Format 3: Cookie or key=value pairs (`userid=xxx; token=yyy`)
        var kv: [String: String] = [:]
        let separators = CharacterSet(charactersIn: ";\n&")
        for part in text.components(separatedBy: separators) {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let k = String(trimmed[..<eq]).trimmingCharacters(in: .whitespacesAndNewlines)
            let v = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !k.isEmpty, !v.isEmpty { kv[k] = v }
        }
        if let account = extractKugouAccount(from: kv) { return [account] }

        throw TransferError.invalid
    }

    private static func extractKugouAccount(from dict: [String: Any]) -> MusicAccount? {
        func str(_ keys: [String]) -> String {
            for k in keys {
                if let s = dict[k] as? String, !s.isEmpty { return s }
                if let n = dict[k] as? NSNumber { return n.stringValue }
            }
            return ""
        }
        let uid = str(["userid", "user_id", "uid"]).filter(\.isNumber)
        let token = str(["token", "user_token"])
        guard !uid.isEmpty, !token.isEmpty else { return nil }
        var creds: [String: String] = ["userid": uid, "token": token]
        let nick = str(["nickname", "nick_name"])
        if !nick.isEmpty { creds["nickname"] = nick }
        let avatar = str(["avatar", "pic"])
        if !avatar.isEmpty { creds["avatar"] = avatar }
        let mid = str(["KUGOU_API_MID", "mid"])
        if !mid.isEmpty { creds["KUGOU_API_MID"] = mid }
        let dfid = str(["dfid", "DFID"])
        if !dfid.isEmpty { creds["dfid"] = dfid }
        _ = KugouMusicAuth.ensureDevice(&creds)
        return MusicAccount(
            id: "kugou:\(uid)",
            provider: .kugou,
            userID: uid,
            nickname: nick.isEmpty ? "酷狗用户 \(uid)" : nick,
            credentials: creds,
            avatarURL: avatar.isEmpty ? nil : avatar
        )
    }

    /// Imports credentials from clipboard / text and activates if not currently signed in.
    @discardableResult
    func importLoginData(_ text: String, activateIfLoggedOut: Bool = true) async throws -> Int {
        guard !isSwitching else { throw MusicProviderError.unsupported }
        let parsed = try Self.parseImportedCredentials(text)
        let activeID = currentID
        let imported = parsed.filter { $0.id != activeID }
        let importedIDs = Set(imported.map(\.id))
        try persist(accounts.filter { !importedIDs.contains($0.id) } + imported)

        if activateIfLoggedOut, currentID == nil, let first = parsed.first {
            try await select(first)
        }
        return imported.count
    }

    /// Direct login with manual `userid` + `token` (plus optional `mid`/`dfid`).
    func loginWithCredentials(userID: String, token: String, mid: String? = nil, dfid: String? = nil) async throws {
        let uid = userID.trimmingCharacters(in: .whitespacesAndNewlines).filter(\.isNumber)
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !uid.isEmpty, !cleanToken.isEmpty else { throw TransferError.invalidCredentials }
        var creds: [String: String] = ["userid": uid, "token": cleanToken]
        if let mid = mid?.trimmingCharacters(in: .whitespacesAndNewlines), !mid.isEmpty { creds["KUGOU_API_MID"] = mid }
        if let dfid = dfid?.trimmingCharacters(in: .whitespacesAndNewlines), !dfid.isEmpty { creds["dfid"] = dfid }
        _ = KugouMusicAuth.ensureDevice(&creds)

        let validity = try await KugouMusicAPI.shared.loginValidity(credentials: creds)
        if validity == .invalid { throw TransferError.invalidCredentials }

        try await saveAndActivate(provider: .kugou, credentials: creds, nickname: "酷狗用户 \(uid)")
    }

    private func persist(_ next: [MusicAccount]) throws {
        let data = try JSONEncoder().encode(next)
        guard ProviderCredentialDefaults.shared.set(data, forKey: key) else {
            throw MusicProviderError.storage(ProviderCredentialDefaults.shared.lastError ?? -1)
        }
        accounts = next
    }

    func refreshMemberships() async {
        for item in accounts {
            guard !Task.isCancelled else { return }
            await refreshStatus(of: item)
        }
    }

    func refreshStatus(of item: MusicAccount) async {
        guard refreshingMembershipIDs.insert(item.id).inserted else { return }
        defer { refreshingMembershipIDs.remove(item.id) }
        await checkValidity(item)
        guard !Task.isCancelled else { return }
        do {
            let details = try await KugouMusicAPI.shared.membershipDetails(credentials: item.credentials)
            guard !Task.isCancelled,
                  let index = accounts.firstIndex(where: { $0.id == item.id && $0.credentials == item.credentials }) else { return }
            guard details.membership != .unknown else { failedMembershipIDs.insert(item.id); return }
            var next = accounts
            next[index].membership = .init(membership: details.membership, checkedAt: Date(), expiresAt: details.expiresAt)
            try persist(next)
            failedMembershipIDs.remove(item.id)
        } catch is CancellationError { return }
        catch {
            guard !Task.isCancelled else { return }
            if accounts.contains(where: { $0.id == item.id && $0.credentials == item.credentials }) {
                failedMembershipIDs.insert(item.id)
            }
        }
    }

    func membershipTitle(for item: MusicAccount) -> String {
        if refreshingMembershipIDs.contains(item.id), item.membership == nil { return "查询中…" }
        let title = item.membership?.formattedTitle ?? MusicMembership.unknown.rawValue
        return failedMembershipIDs.contains(item.id) && item.membership != nil ? title + "（待更新）" : title
    }

    func isBrowsingAsGuest(_ provider: MusicProvider = .kugou) -> Bool {
        !AccountStore.shared.isLoggedIn
    }

    func browseAsGuest(_ provider: MusicProvider = .kugou) async throws {
        guard !isSwitching, !isBrowsingAsGuest(.kugou) else { return }
        try rememberCurrent()
        isSwitching = true
        defer { isSwitching = false }
        KugouMusicAuth.shared.logout()
        await activate(.kugou)
    }

    func select(_ item: MusicAccount) async throws {
        guard !isSwitching, item.id != currentID else { return }
        try rememberCurrent()
        isSwitching = true
        defer { isSwitching = false }
        KugouMusicAuth.shared.restore(item.credentials)
        await activate(.kugou)
    }

    func saveAndActivate(provider: MusicProvider = .kugou, credentials: [String: String], nickname: String) async throws {
        guard !isSwitching else { throw MusicProviderError.unsupported }
        isSwitching = true
        defer { isSwitching = false }
        try Task.checkCancellation()
        try rememberCurrent()
        let userID = (credentials["userid"] ?? credentials["user_id"] ?? "").filter(\.isNumber)
        guard !userID.isEmpty else { throw MusicProviderError.missingTrack }
        var normalized = credentials
        _ = KugouMusicAuth.ensureDevice(&normalized)
        let id = "kugou:\(userID)"
        let item = MusicAccount(id: id, provider: .kugou, userID: userID, nickname: nickname, credentials: normalized,
                                avatarURL: normalized["avatar"])
        var next = accounts.filter { $0.id != id }; next.append(item)
        try persist(next)
        KugouMusicAuth.shared.restore(normalized)
        await activate(.kugou)
    }

    func addAccount(provider: MusicProvider = .kugou, credentials: [String: String], nickname: String) async throws -> MusicAccount {
        guard !isSwitching else { throw MusicProviderError.unsupported }
        let userID = (credentials["userid"] ?? credentials["user_id"] ?? "").filter(\.isNumber)
        guard !userID.isEmpty else { throw MusicProviderError.missingTrack }
        var normalized = credentials
        _ = KugouMusicAuth.ensureDevice(&normalized)
        let id = "kugou:\(userID)"
        let item = MusicAccount(id: id, provider: .kugou, userID: userID, nickname: nickname, credentials: normalized,
                                avatarURL: normalized["avatar"])
        var next = accounts.filter { $0.id != id }; next.append(item)
        try persist(next)
        if currentID == nil {
            KugouMusicAuth.shared.restore(normalized)
            await activate(.kugou)
        }
        return item
    }

    func addedMessage(for item: MusicAccount) -> String {
        "已添加酷狗概念版账号「\(item.nickname)」"
    }

    func forgetCurrent() throws {
        guard let id = currentID else { return }
        try persist(accounts.filter { $0.id != id })
    }

    func remove(_ item: MusicAccount) async throws {
        guard !isSwitching else { throw MusicProviderError.unsupported }
        if item.id == currentID {
            try await AccountStore.shared.logout()
            return
        }
        try persist(accounts.filter { $0.id != item.id })
    }

    private func activate(_ provider: MusicProvider) async {
        PlayerService.shared.resetForMusicAccountChange()
        MusicProviderContext.shared.activate(.kugou)
        await AccountStore.shared.changeProvider(.kugou)
        await refreshMemberships()
    }
}
