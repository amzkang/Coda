import Foundation

enum MusicMembership: String, Codable {
    case unknown = "会员状态未知"
    case none = "非会员"
    case kugouConceptVIP = "概念版VIP"
    case kugouVIP = "VIP会员"
    case kugouDeluxe = "豪华VIP"
    case kugouSuper = "超级VIP"

    var isMember: Bool { self != .unknown && self != .none }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = MusicMembership(rawValue: raw) ?? .unknown
    }

    static func kugou(_ response: [String: Any], now: Date = Date()) -> Self {
        kugouDetails(response, now: now).membership
    }

    static func kugouDetails(_ response: [String: Any], now: Date = Date()) -> (membership: Self, expiresAt: Date?) {
        guard integer(response["status"]) == 1,
              let data = response["data"] as? [String: Any] else { return (.unknown, nil) }

        // Check Concept Edition (busi_type == "concept") inside busi_vip first.
        if let busiList = data["busi_vip"] as? [[String: Any]],
           let concept = busiList.first(where: { ($0["busi_type"] as? String) == "concept" }) {
            let isActiveFlag = (integer(concept["is_vip"]) ?? 1) > 0
            if let end = expiry(concept["vip_end_time"] ?? concept["expire_time"]), end > now, isActiveFlag {
                return (.kugouConceptVIP, end)
            }
        }

        guard let type = integer(data["vip_type"]) else { return (.unknown, nil) }
        if type == 0 { return (.none, nil) }
        let mainExpiry = expiry(data["expire_time"] ?? data["vip_end_time"])
        if let mainExpiry, mainExpiry <= now { return (.none, nil) }
        if let name = data["vip_name"] as? String {
            if name == "超级VIP" { return (.kugouSuper, mainExpiry) }
            if name == "豪华VIP" { return (.kugouDeluxe, mainExpiry) }
        }
        switch type {
        case 6: return (.kugouSuper, mainExpiry)
        case 11: return (.kugouDeluxe, mainExpiry)
        default: return (.kugouVIP, mainExpiry)
        }
    }

    private static func integer(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return Int(text) }
        return nil
    }

    private static func expiry(_ value: Any?) -> Date? {
        if let number = value as? NSNumber { return timestamp(number.doubleValue) }
        guard let text = value as? String, !text.isEmpty else { return nil }
        if text.count != 8, let number = Double(text) { return timestamp(number) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd", "yyyyMMdd"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    private static func timestamp(_ number: Double) -> Date {
        Date(timeIntervalSince1970: number > 100_000_000_000 ? number / 1000 : number)
    }
}

struct MusicMembershipSnapshot: Codable {
    let membership: MusicMembership
    let checkedAt: Date
    var expiresAt: Date? = nil

    var formattedTitle: String {
        guard membership.isMember, let expiresAt else { return membership.rawValue }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy.MM.dd"
        return "\(membership.rawValue) · 至 \(formatter.string(from: expiresAt))"
    }
}
