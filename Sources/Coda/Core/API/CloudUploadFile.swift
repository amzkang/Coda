import AVFoundation
import CryptoKit
import Foundation

/// 云盘上传前的本地快照：复制到临时目录、计算 MD5 并读取标签与时长。
struct CloudUploadFile {
    let url: URL
    let filename: String
    let ext: String
    let stem: String
    let size: Int64
    let md5: String
    let title: String
    let artist: String
    let album: String
    let durationMS: Int
    /// 文件自带的歌手标签；`artist` 在缺失时为占位文字。
    let taggedArtist: String?

    static func prepare(_ source: URL) async throws -> Self {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("musicgo-cloud-\(UUID().uuidString)")
        do {
            let snapshot = try await Task.detached(priority: .userInitiated) { () throws -> (URL, Int64, String) in
                let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard values.isRegularFile == true, let size = values.fileSize, size > 0 else {
                    throw NeteaseAPIError.business(code: -1, message: String(localized: "请选择有效的音频文件"))
                }
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let copy = directory.appendingPathComponent(source.lastPathComponent)
                try FileManager.default.copyItem(at: source, to: copy)
                let handle = try FileHandle(forReadingFrom: copy)
                defer { try? handle.close() }
                var hash = Insecure.MD5()
                var length: Int64 = 0
                while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
                    try Task.checkCancellation()
                    hash.update(data: chunk)
                    length += Int64(chunk.count)
                }
                return (copy, length, hash.finalize().map { String(format: "%02x", $0) }.joined())
            }.value
            try Task.checkCancellation()
            let asset = AVURLAsset(url: snapshot.0)
            guard !(try await asset.loadTracks(withMediaType: .audio)).isEmpty else {
                throw NeteaseAPIError.business(code: -1, message: String(localized: "请选择有效的音频文件"))
            }
            var values: [AVMetadataKey: String] = [:]
            for item in (try? await asset.load(.commonMetadata)) ?? [] {
                if let key = item.commonKey, let value = try? await item.load(.stringValue), !value.isEmpty {
                    values[key] = value
                }
            }
            let duration = (try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
            let fallback = source.deletingPathExtension().lastPathComponent
            let normalized = fallback.components(separatedBy: .whitespacesAndNewlines).joined().replacingOccurrences(of: ".", with: "_")
            return Self(url: snapshot.0, filename: source.lastPathComponent,
                        ext: source.pathExtension.lowercased(), stem: normalized.isEmpty ? "music" : normalized,
                        size: snapshot.1, md5: snapshot.2, title: values[.commonKeyTitle] ?? fallback,
                        artist: values[.commonKeyArtist] ?? String(localized: "未知歌手"),
                        album: values[.commonKeyAlbumName] ?? String(localized: "未知专辑"),
                        durationMS: duration.isFinite && duration > 0 ? Int(duration * 1000) : 0,
                        taggedArtist: values[.commonKeyArtist])
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}
