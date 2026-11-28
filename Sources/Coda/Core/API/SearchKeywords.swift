import Foundation

/// Search-page keyword chips: hot words for an empty field, suggestions otherwise.
enum SearchKeywords {
    static func load(provider: MusicProvider = .kugou, keyword: String, limit: Int = 8) async throws -> [String] {
        let keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let api = KugouMusicAPI.shared
        return try await keyword.isEmpty ? api.hotWords(limit: limit) : api.searchSuggestions(keyword: keyword, limit: limit)
    }

    static func unique(_ values: [String], excluding keyword: String, limit: Int) -> [String] {
        var seen = Set<String>()
        return Array(values.compactMap { value -> String? in
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty || text == keyword || !seen.insert(text).inserted ? nil : text
        }.prefix(limit))
    }
}
