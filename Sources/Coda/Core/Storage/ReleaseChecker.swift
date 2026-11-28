import Foundation

/// Looks up the latest release (preferring the custom Cloudflare Pages SideStore source,
/// with GitHub Releases API as fallback) and constructs SideStore source links.
enum ReleaseChecker {
    enum UpdateError: LocalizedError {
        case noRelease
        var errorDescription: String? { "MusicGo 暂无已发布版本，请稍后再检查更新。" }
    }

    struct Release {
        let version: String
        /// The release page (fallback download link).
        let url: URL
        /// Direct download URL of the iOS IPA asset, when present.
        let ipaURL: URL?
    }

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    /// Permalink to the AltStore / SideStore source JSON hosted on Cloudflare Pages.
    static var altStoreSourceURL: URL {
        URL(string: "https://\(CodaIdentity.updateHost)/altstore.json")!
    }

    /// Deep link that opens SideStore directly to add or refresh the MusicGo source.
    static var sideStoreAddSourceURL: URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?")
        let encoded = altStoreSourceURL.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed)
            ?? altStoreSourceURL.absoluteString
        return URL(string: "sidestore://source?url=\(encoded)")
    }

    static func latest() async throws -> Release {
        // 1. Prefer custom Cloudflare Pages altstore.json (direct & fast in China without VPN).
        var cfRequest = URLRequest(url: altStoreSourceURL)
        cfRequest.cachePolicy = .reloadIgnoringLocalCacheData
        cfRequest.timeoutInterval = 12
        if let (data, response) = try? await URLSession.shared.data(for: cfRequest),
           let release = try? parseAltStoreSource(data: data, response: response) {
            return release
        }

        // 2. Fallback to GitHub Releases API.
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(CodaIdentity.releaseRepository)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        return try parseLatest(data: data, response: response)
    }

    static func parseAltStoreSource(data: Data, response: URLResponse) throws -> Release {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let apps = obj["apps"] as? [[String: Any]],
              let app = apps.first(where: { ($0["bundleIdentifier"] as? String) == CodaIdentity.releaseBundleIdentifier }) ?? apps.first,
              let versions = app["versions"] as? [[String: Any]],
              let latest = versions.first,
              let rawVersion = latest["version"] as? String, !rawVersion.isEmpty
        else {
            throw NeteaseAPIError.decoding("altstore-source")
        }
        let version = rawVersion.hasPrefix("v") ? String(rawVersion.dropFirst()) : rawVersion
        let ipaURL = (latest["downloadURL"] as? String).flatMap(URL.init)
        let fallbackURL = URL(string: "https://\(CodaIdentity.updateHost)/")
            ?? URL(string: "https://github.com/\(CodaIdentity.releaseRepository)/releases")!
        return Release(version: version, url: fallbackURL, ipaURL: ipaURL)
    }

    static func parseLatest(data: Data, response: URLResponse) throws -> Release {
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 404 { throw UpdateError.noRelease }
        guard (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = obj["tag_name"] as? String,
              let html = obj["html_url"] as? String, let url = URL(string: html)
        else { throw NeteaseAPIError.decoding("release") }
        let assets = obj["assets"] as? [[String: Any]] ?? []
        let ipa = assets.first { ($0["name"] as? String)?.lowercased().hasSuffix(".ipa") == true }
        let ipaURL = (ipa?["browser_download_url"] as? String).flatMap(URL.init)
        return Release(version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag,
                       url: url, ipaURL: ipaURL)
    }

    /// True when `remote` is newer than `local` (numeric dotted compare).
    static func isNewer(_ remote: String, than local: String) -> Bool {
        let a = remote.split(separator: ".").map { Int($0) ?? 0 }
        let b = local.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}
