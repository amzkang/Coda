import Combine
import CryptoKit
import Foundation
import Security

enum MusicProvider: String, Codable, CaseIterable, Identifiable {
    case kugou

    var id: String { rawValue }
    var supportsFavoriteChanges: Bool { supports(.favoriteChanges) }
    var supportsDownloads: Bool { supports(.downloads) }
    var supportsPlaylistRename: Bool { supports(.playlistChanges) }
    var name: String { "酷狗概念版" }

    init(from decoder: Decoder) throws {
        _ = try? decoder.singleValueContainer().decode(String.self)
        self = .kugou
    }
}

/// Readable by networking code without depending on the UI's executor.
final class MusicProviderContext: @unchecked Sendable {
    static let shared = MusicProviderContext()
    private let lock = NSLock()
    private var revision = UUID()

    init(provider: MusicProvider? = nil, defaults: UserDefaults = .standard) {}

    var current: MusicProvider { .kugou }

    var authenticationKey: String? {
        "kugou:\(ticket):platform"
    }

    var ticket: UUID { lock.withLock { revision } }

    func activate(_ value: MusicProvider) {
        lock.withLock { revision = UUID() }
    }

    func check(_ ticket: UUID) throws {
        try Task.checkCancellation()
        guard self.ticket == ticket else { throw CancellationError() }
    }
}

enum MusicProviderError: LocalizedError {
    case unsupported, missingTrack, storage(OSStatus)
    var errorDescription: String? {
        switch self {
        case .unsupported: return "酷狗概念版暂不支持此功能"
        case .missingTrack: return "歌曲来源信息已失效，请重新加载歌单或搜索"
        case .storage(let code): return "账号凭证保存失败（\(code)）"
        }
    }
}

/// Saved account sessions live in this app's keychain.
/// No cookies or tokens are written to UserDefaults or logs.
final class ProviderCredentialDefaults {
    static let shared = ProviderCredentialDefaults()
    private let service = CodaIdentity.keychainService("music-accounts")
    private var query: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] }
    private(set) var lastError: OSStatus?

    func data(forKey key: String) -> Data? {
        var q = query
        q[kSecAttrAccount as String] = key
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        lastError = status == errSecSuccess ? nil : status
        return status == errSecSuccess ? result as? Data : nil
    }

    func dictionary(forKey key: String) -> [String: Any]? {
        guard let data = data(forKey: key) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    func string(forKey key: String) -> String? { data(forKey: key).flatMap { String(data: $0, encoding: .utf8) } }

    @discardableResult func set(_ value: Any, forKey key: String) -> Bool {
        let data: Data?
        if let bytes = value as? Data { data = bytes }
        else if let text = value as? String { data = Data(text.utf8) }
        else { data = try? JSONSerialization.data(withJSONObject: value) }
        guard let data else { return false }
        var q = query
        q[kSecAttrAccount as String] = key
        let attributes = [kSecValueData as String: data]
        var status = SecItemUpdate(q as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            q[kSecValueData as String] = data
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(q as CFDictionary, nil)
        }
        lastError = status == errSecSuccess ? nil : status
        return status == errSecSuccess
    }

    func removeObject(forKey key: String) {
        var q = query; q[kSecAttrAccount as String] = key
        let status = SecItemDelete(q as CFDictionary)
        lastError = status == errSecSuccess || status == errSecItemNotFound ? nil : status
    }
}

extension Notification.Name {
    static let kugouLoginDidUpdate = Notification.Name("musicgo.kugouLoginDidUpdate")
}

extension Data {
    func md5Hex() -> String { Insecure.MD5.hash(data: self).map { String(format: "%02x", $0) }.joined() }
}

func providerLocalized(_ chinese: String, _ english: String) -> String {
    Locale.preferredLanguages.first?.hasPrefix("zh") == true ? chinese : english
}
