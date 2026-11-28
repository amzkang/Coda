// Adapted from XIaodou0416/Beans-Music (MIT); see ThirdPartyNotices/Beans-Music.md.
import Foundation
import Combine
import CommonCrypto

final class KugouMusicAuth: ObservableObject {
    static let shared = KugouMusicAuth()

    @Published private(set) var isLoggedIn = false
    @Published private(set) var userId = ""
    @Published private(set) var nickname = ""
    @Published private(set) var avatarURL: URL?
    @Published private(set) var vipBadge: String?
    @Published private(set) var lastVIPClaimDate: String = ""

    private let defaults = ProviderCredentialDefaults.shared
    private let key = "beans.kugou.auth.v2"
    private var auth: [String: String] = [:]

    private init() {
        if let saved = defaults.dictionary(forKey: key) as? [String: String] {
            auth = saved
            apply(saved)
        }
    }

    var exportedCredentials: [String: String] { auth }
    func restore(_ value: [String: String]) {
        var next = value
        _ = Self.ensureDevice(&next)
        auth = next
        save(next)
    }

    var token: String { auth["token"] ?? "" }
    var mid: String { auth["KUGOU_API_MID"] ?? auth["mid"] ?? Self.defaultMid }
    var dfid: String { auth["dfid"] ?? auth["DFID"] ?? "-" }
    var guid: String { auth["KUGOU_API_GUID"] ?? "" }
    var vipType: Int { Int(auth["vipType"] ?? auth["vip_type"] ?? "0") ?? 0 }

    var cookieHeader: String {
        var items = [
            ("userid", userId),
            ("token", token),
            ("KUGOU_API_MID", mid),
            ("dfid", dfid),
        ]
        if vipType > 0 {
            items.append(("vipType", "\(vipType)"))
            items.append(("viptype", "\(vipType)"))
        }
        return items
            .filter { !$0.1.isEmpty }
            .map { "\($0.0)=\($0.1)" }
            .joined(separator: "; ")
    }

    func prepareDevice() {
        var next = auth
        _ = Self.ensureDevice(&next)
        guard next != auth else { return }
        save(next)
    }

    func saveDeviceDFID(_ dfid: String) {
        guard !dfid.isEmpty, auth["dfid"] != dfid else { return }
        var next = auth
        next["dfid"] = dfid
        save(next)
    }

    func updateProfile(nickname: String?, avatar: String?) {
        var next = auth
        var changed = false
        if let nickname, !nickname.isEmpty, next["nickname"] != nickname {
            next["nickname"] = nickname
            changed = true
        }
        if let avatar, !avatar.isEmpty, next["avatar"] != avatar {
            next["avatar"] = avatar
            changed = true
        }
        if changed { save(next) }
    }

    func markDailyVIPClaimed(dateString: String) {
        guard auth["vip_claim_date"] != dateString else { return }
        var next = auth
        next["vip_claim_date"] = dateString
        save(next)
    }

    var hasClaimedDailyVIPToday: Bool {
        auth["vip_claim_date"] == Self.todayDateString()
    }

    static func todayDateString(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    func logout() {
        auth = [:]
        defaults.removeObject(forKey: key)
        updatePublishedState {
            self.isLoggedIn = false
            self.userId = ""
            self.nickname = ""
            self.avatarURL = nil
            self.vipBadge = nil
            self.lastVIPClaimDate = ""
            NotificationCenter.default.post(name: .kugouLoginDidUpdate, object: nil)
        }
    }

    private func save(_ value: [String: String]) {
        auth = value
        defaults.set(value, forKey: key)
        apply(value)
        updatePublishedState {
            NotificationCenter.default.post(name: .kugouLoginDidUpdate, object: nil)
        }
    }

    private func apply(_ value: [String: String]) {
        let nextUserId = (value["userid"] ?? value["user_id"] ?? "").filter(\.isNumber)
        let token = value["token"] ?? ""
        let nextIsLoggedIn = !nextUserId.isEmpty && !token.isEmpty
        let nextNickname = value["nickname"]?.removingPercentEncoding ?? value["nickname"] ?? ""
        let nextAvatarURL = URL(string: value["avatar"] ?? "")
        let vip = Int(value["vipType"] ?? value["vip_type"] ?? "0") ?? 0
        let claimDate = value["vip_claim_date"] ?? ""

        updatePublishedState {
            if self.userId != nextUserId { self.userId = nextUserId }
            if self.isLoggedIn != nextIsLoggedIn { self.isLoggedIn = nextIsLoggedIn }
            if self.nickname != nextNickname { self.nickname = nextNickname }
            if self.avatarURL != nextAvatarURL { self.avatarURL = nextAvatarURL }
            let nextBadge = vip > 0 ? "概念版VIP" : nil
            if self.vipBadge != nextBadge { self.vipBadge = nextBadge }
            if self.lastVIPClaimDate != claimDate { self.lastVIPClaimDate = claimDate }
        }
    }

    private func updatePublishedState(_ update: @escaping () -> Void) {
        if Thread.isMainThread {
            update()
        } else {
            DispatchQueue.main.sync(execute: update)
        }
    }

    @discardableResult
    static func ensureDevice(_ obj: inout [String: String]) -> [String: String] {
        let guid = obj["KUGOU_API_GUID"] ?? UUID().uuidString
        obj["KUGOU_API_GUID"] = guid
        obj["KUGOU_API_MID"] = obj["KUGOU_API_MID"] ?? calculateMid(seed: guid)
        obj["KUGOU_API_MAC"] = obj["KUGOU_API_MAC"] ?? randomString(12)
        obj["KUGOU_API_DEV"] = obj["KUGOU_API_DEV"] ?? randomString(16)
        return obj
    }

    private static var defaultMid: String {
        calculateMid(seed: "musicgo-kugou-concept")
    }

    private static func calculateMid(seed: String) -> String {
        let hex = Data(seed.utf8).md5Hex()
        let prefix = String(hex.prefix(15))
        if let value = UInt64(prefix, radix: 16) { return "\(value)" }
        return hex
    }

    private static func randomString(_ length: Int) -> String {
        let chars = Array("1234567890ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        return String((0..<length).map { _ in chars[Int.random(in: 0..<chars.count)] })
    }
}
