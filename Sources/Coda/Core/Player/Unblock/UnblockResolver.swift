import Foundation

/// Single-platform build (Kugou Concept Edition only): no cross-platform unblock fallback.
enum UnblockResolver {
    enum Purpose {
        case playback
        case prefetch
    }

    struct Resolution {
        let source: ResolvedAudioSource?
        let attemptedSources: Set<AudioSourceID>
    }

    static func resolve(
        _ track: Track,
        quality: AudioQuality,
        excluding excluded: Set<AudioSourceID> = [],
        purpose: Purpose = .playback
    ) async -> Resolution {
        Resolution(source: nil, attemptedSources: [])
    }

    static func qualityOptions(for track: Track, source id: AudioSourceID) async -> [AudioQualityOption] {
        []
    }
}

actor UnblockFailureMemory {
    static let shared = UnblockFailureMemory()
    func removeAll() {}
}
