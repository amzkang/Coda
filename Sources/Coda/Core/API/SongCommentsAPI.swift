import Foundation

extension NeteaseAPI {
    static func songComments(id: Int, sort: SongCommentSort, offset: Int = 0,
                             before: Double = 0, limit: Int = 20) async throws -> SongCommentsPage {
        try await PlatformMusicAPI.shared.comments(id: id, sort: sort, offset: offset, limit: limit)
    }

    static func likeSongComment(trackID: Int, commentID: Int, like: Bool) async throws {
        throw MusicProviderError.unsupported
    }

    static func sendSongComment(trackID: Int, content: String, replyingTo commentID: Int? = nil) async throws {
        throw MusicProviderError.unsupported
    }

    static func deleteSongComment(trackID: Int, commentID: Int) async throws {
        throw MusicProviderError.unsupported
    }
}
