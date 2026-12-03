import Combine
import Foundation
import MediaPlayer
import UIKit

/// Pure helper that resolves the primary & secondary lock-screen lyric lines
/// from explicit values (never reading stale `@Published` state during `willSet`).
enum LockScreenLyricResolver {
    struct Pair: Equatable {
        let primary: String
        let secondary: String?
    }

    static func resolve(
        lyrics: ParsedLyrics?,
        activeIndex: Int?,
        isPlaying: Bool,
        showTranslation: Bool
    ) -> Pair? {
        guard isPlaying,
              let lyrics, !lyrics.isEmpty,
              let index = activeIndex,
              lyrics.lines.indices.contains(index) else { return nil }
        let line = lyrics.lines[index]
        let primary = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !primary.isEmpty else { return nil }

        var secondary: String?
        if showTranslation,
           let translation = line.translation?.trimmingCharacters(in: .whitespacesAndNewlines),
           !translation.isEmpty, translation != primary {
            secondary = translation
        } else if index + 1 < lyrics.lines.count {
            secondary = lyrics.lines[(index + 1)...]
                .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
        }
        return Pair(primary: primary, secondary: secondary)
    }
}

/// System Now Playing integration: media keys, Control Center, lock-screen metadata,
/// and live lock-screen lyrics (cover overlay + subtitle/Bluetooth line).
@MainActor
final class NowPlayingManager {
    static let shared = NowPlayingManager()

    private weak var player: PlayerService?
    private var artworkTask: Task<Void, Never>?
    private var playbackStateCancellables: Set<AnyCancellable> = []
    private var info: [String: Any] = [:]

    private var currentTrack: Track?
    private var baseArtworkImage: UIImage?
    private var baseArtworkMediaItem: MPMediaItemArtwork?
    private var lastRenderedCoverKey: String?

    // Explicit mirrored state updated from Combine publishers' incoming values
    // (because `@Published` emits in `willSet`, before the source property mutates).
    private var mirroredActiveIndex: Int?
    private var mirroredLyrics: ParsedLyrics?
    private var mirroredIsPlaying = false
    private var mirroredShowCoverLyrics = true
    private var mirroredShowSubtitleLyrics = true
    private var mirroredShowTranslation = true

    // Throttle redundant `updateElapsed` XPC pushes during steady playback so
    // SpringBoard / mediaremoted never rate-limits lock-screen artwork & lyric swaps.
    private var lastPublishedElapsed: TimeInterval?
    private var lastPublishedRate: Double?
    private var lastPublishedDate: Date?

    private init() {}

    func attach(to player: PlayerService) {
        self.player = player
        playbackStateCancellables.removeAll()
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.addTarget { [weak player] _ in
            guard let player, player.hasCurrentTrack else { return .noActionableNowPlayingItem }
            if !player.isPlaying { player.togglePlayPause() }
            return .success
        }
        center.pauseCommand.addTarget { [weak player] _ in
            guard let player, player.hasCurrentTrack else { return .noActionableNowPlayingItem }
            if player.isPlaying { player.togglePlayPause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak player] _ in
            guard let player, player.hasCurrentTrack else { return .noActionableNowPlayingItem }
            player.togglePlayPause()
            return .success
        }
        center.nextTrackCommand.addTarget { [weak player] _ in
            player?.next()
            return .success
        }
        center.previousTrackCommand.addTarget { [weak player] _ in
            player?.previous()
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak player] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            player?.seek(to: event.positionTime)
            return .success
        }

        // Like feedback (Control Center long-press / CarPlay; isActive = hearted)
        center.likeCommand.isEnabled = true
        center.likeCommand.localizedTitle = String(localized: "喜欢")
        center.likeCommand.localizedShortTitle = String(localized: "喜欢")
        center.likeCommand.addTarget { [weak player] _ in
            guard let track = player?.currentTrack else { return .noActionableNowPlayingItem }
            Task { @MainActor in
                await AccountStore.shared.toggleLike(trackID: track.id)
                NowPlayingManager.shared.refreshLikeState()
            }
            return .success
        }

        // Shuffle / Repeat — backs the shuffle and repeat buttons on CarPlay Now Playing.
        center.changeShuffleModeCommand.addTarget { [weak player] event in
            guard let player,
                  let event = event as? MPChangeShuffleModeCommandEvent else { return .commandFailed }
            let wantOn = event.shuffleType != .off
            if player.shuffleEnabled != wantOn { player.toggleShuffle() }
            return .success
        }
        center.changeRepeatModeCommand.addTarget { [weak player] event in
            guard let player,
                  let event = event as? MPChangeRepeatModeCommandEvent else { return .commandFailed }
            let target: RepeatMode? = switch event.repeatType {
                case .off:  .off
                case .one:  .one
                case .all:  .all
                default:    nil
            }
            if let target, player.repeatMode != target { player.repeatMode = target }
            return .success
        }

        player.$shuffleEnabled
            .removeDuplicates()
            .sink { enabled in
                center.changeShuffleModeCommand.currentShuffleType = enabled ? .items : .off
            }
            .store(in: &playbackStateCancellables)

        player.$repeatMode
            .removeDuplicates()
            .sink { mode in
                center.changeRepeatModeCommand.currentRepeatType = switch mode {
                case .off: .off
                case .one: .one
                case .all: .all
                }
            }
            .store(in: &playbackStateCancellables)

        // Seed mirrored state before subscribing.
        let settings = SettingsManager.shared
        mirroredActiveIndex = player.lyricsCursor.activeIndex
        mirroredLyrics = player.lyrics
        mirroredIsPlaying = player.isPlaying
        mirroredShowCoverLyrics = settings.showLockScreenCoverLyrics
        mirroredShowSubtitleLyrics = settings.showLockScreenSubtitleLyrics
        mirroredShowTranslation = settings.showLyricsTranslation

        // Use incoming values directly from each `@Published` publisher (`willSet`).
        player.lyricsCursor.$activeIndex
            .removeDuplicates()
            .sink { [weak self] nextIndex in
                guard let self else { return }
                self.mirroredActiveIndex = nextIndex
                self.refreshLockScreenLyrics()
            }
            .store(in: &playbackStateCancellables)

        player.$lyrics
            .removeDuplicates()
            .sink { [weak self] nextLyrics in
                guard let self else { return }
                self.mirroredLyrics = nextLyrics
                self.lastRenderedCoverKey = nil
                self.refreshLockScreenLyrics()
            }
            .store(in: &playbackStateCancellables)

        player.$isPlaying
            .removeDuplicates()
            .sink { [weak self] playing in
                guard let self else { return }
                self.mirroredIsPlaying = playing
                self.refreshLockScreenLyrics()
            }
            .store(in: &playbackStateCancellables)

        settings.$showLockScreenCoverLyrics
            .dropFirst()
            .sink { [weak self] enabled in
                guard let self else { return }
                self.mirroredShowCoverLyrics = enabled
                self.lastRenderedCoverKey = nil
                self.refreshLockScreenLyrics()
            }
            .store(in: &playbackStateCancellables)

        settings.$showLockScreenSubtitleLyrics
            .dropFirst()
            .sink { [weak self] enabled in
                guard let self else { return }
                self.mirroredShowSubtitleLyrics = enabled
                self.refreshLockScreenLyrics()
            }
            .store(in: &playbackStateCancellables)

        settings.$showLyricsTranslation
            .dropFirst()
            .sink { [weak self] enabled in
                guard let self else { return }
                self.mirroredShowTranslation = enabled
                self.lastRenderedCoverKey = nil
                self.refreshLockScreenLyrics()
            }
            .store(in: &playbackStateCancellables)
    }

    /// Reflects the current track's hearted state on the like command.
    func refreshLikeState() {
        guard let track = player?.currentTrack else {
            MPRemoteCommandCenter.shared().likeCommand.isActive = false
            return
        }
        MPRemoteCommandCenter.shared().likeCommand.isActive =
            AccountStore.shared.isLiked(track.id)
    }

    func updateMetadata(for track: Track, duration: TimeInterval) {
        let trackChanged = currentTrack?.id != track.id
        currentTrack = track
        if trackChanged {
            baseArtworkImage = nil
            baseArtworkMediaItem = nil
            lastRenderedCoverKey = nil
            mirroredActiveIndex = nil
            mirroredLyrics = nil
        }

        let elapsed = player?.livePlaybackTime ?? 0.0
        let rate = mirroredIsPlaying ? 1.0 : 0.0
        info = [
            MPMediaItemPropertyTitle: track.name,
            MPMediaItemPropertyArtist: track.artistNames,
            MPMediaItemPropertyAlbumTitle: track.album.name,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyPlaybackRate: rate,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let baseArtworkMediaItem {
            info[MPMediaItemPropertyArtwork] = baseArtworkMediaItem
        }
        applyLockScreenLyricsToInfo(forceCoverRender: false)
        publishNowPlayingInfo(elapsed: elapsed, rate: rate)
        refreshLikeState()

        if !trackChanged, baseArtworkImage != nil { return }

        artworkTask?.cancel()
        guard let url = track.album.picUrl?.resizedImageURL(1024) else { return }
        let expectedTrackID = track.id
        artworkTask = Task { [weak self] in
            let apply: ImageCache.CachedImageHandler = { [weak self] image in
                guard let self, !Task.isCancelled, self.currentTrack?.id == expectedTrackID else { return }
                self.baseArtworkImage = image
                self.baseArtworkMediaItem = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self.lastRenderedCoverKey = nil
                self.refreshLockScreenLyrics()
            }
            if let image = await ImageCache.shared.image(for: url, onCachedImage: apply) {
                apply(image)
            }
        }
    }

    func updateElapsed(_ elapsed: TimeInterval, rate: Double) {
        guard !info.isEmpty else { return }
        let now = Date()
        // During steady playback, iOS interpolates elapsed time from (elapsed, rate)
        // natively. Skip redundant XPC writes unless rate changed or clock drifted > 1.0s
        // so mediaremoted does not throttle lock-screen lyric & artwork updates.
        if let lastElapsed = lastPublishedElapsed,
           let lastRate = lastPublishedRate,
           let lastDate = lastPublishedDate,
           lastRate == rate {
            if rate > 0 {
                let projected = lastElapsed + max(0, now.timeIntervalSince(lastDate)) * lastRate
                if abs(elapsed - projected) < 1.0 {
                    return
                }
            } else if abs(elapsed - lastElapsed) < 0.05, now.timeIntervalSince(lastDate) < 0.5 {
                return
            }
        }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
        info[MPNowPlayingInfoPropertyPlaybackRate] = rate
        publishNowPlayingInfo(elapsed: elapsed, rate: rate, at: now)
    }

    func clear() {
        artworkTask?.cancel()
        artworkTask = nil
        currentTrack = nil
        baseArtworkImage = nil
        baseArtworkMediaItem = nil
        lastRenderedCoverKey = nil
        mirroredActiveIndex = nil
        mirroredLyrics = nil
        mirroredIsPlaying = false
        lastPublishedElapsed = nil
        lastPublishedRate = nil
        lastPublishedDate = nil
        info = [:]
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        MPRemoteCommandCenter.shared().likeCommand.isActive = false
    }

    // MARK: - Lock-Screen Lyrics

    private func publishNowPlayingInfo(elapsed: TimeInterval, rate: Double, at date: Date = Date()) {
        lastPublishedElapsed = elapsed
        lastPublishedRate = rate
        lastPublishedDate = date
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = rate > 0 ? .playing : .paused
    }

    private func refreshLockScreenLyrics() {
        guard currentTrack != nil, !info.isEmpty else { return }
        let elapsed = player?.livePlaybackTime ?? (info[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? TimeInterval ?? 0)
        let rate = mirroredIsPlaying ? 1.0 : 0.0
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
        info[MPNowPlayingInfoPropertyPlaybackRate] = rate
        applyLockScreenLyricsToInfo(forceCoverRender: false)
        publishNowPlayingInfo(elapsed: elapsed, rate: rate)
    }

    private func applyLockScreenLyricsToInfo(forceCoverRender: Bool) {
        guard let track = currentTrack else { return }
        let pair = LockScreenLyricResolver.resolve(
            lyrics: mirroredLyrics,
            activeIndex: mirroredActiveIndex,
            isPlaying: mirroredIsPlaying,
            showTranslation: mirroredShowTranslation
        )

        // Mode 2: Lock-screen / Control Center / Bluetooth subtitle lyrics
        if mirroredShowSubtitleLyrics, let primary = pair?.primary {
            info[MPMediaItemPropertyTitle] = track.name
            info[MPMediaItemPropertyArtist] = primary
        } else {
            info[MPMediaItemPropertyTitle] = track.name
            info[MPMediaItemPropertyArtist] = track.artistNames
        }

        // Mode 1: Lock-screen cover artwork lyric overlay
        if mirroredShowCoverLyrics, let pair {
            let coverKey = "\(track.id)|\(pair.primary)|\(pair.secondary ?? "")|\(baseArtworkImage != nil)"
            if forceCoverRender || lastRenderedCoverKey != coverKey {
                let composed = LockScreenLyricArtworkRenderer.render(
                    baseImage: baseArtworkImage,
                    primary: pair.primary,
                    secondary: pair.secondary
                )
                info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: composed.size) { _ in composed }
                lastRenderedCoverKey = coverKey
            }
        } else {
            lastRenderedCoverKey = nil
            if let baseArtworkMediaItem {
                info[MPMediaItemPropertyArtwork] = baseArtworkMediaItem
            } else {
                info.removeValue(forKey: MPMediaItemPropertyArtwork)
            }
        }
    }
}

/// Renders crisp, readable live lyrics onto a square album artwork canvas for the iOS Lock Screen.
enum LockScreenLyricArtworkRenderer {
    static let canvasSize = CGSize(width: 600, height: 600)

    static func render(baseImage: UIImage?, primary: String, secondary: String?) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: canvasSize, format: format)

        return renderer.image { context in
            let cg = context.cgContext

            // 1. Draw aspect-filled album cover (or deep cyan-blue MusicGo fallback gradient).
            if let baseImage, baseImage.size.width > 0, baseImage.size.height > 0 {
                let scale = max(canvasSize.width / baseImage.size.width, canvasSize.height / baseImage.size.height)
                let drawSize = CGSize(width: baseImage.size.width * scale, height: baseImage.size.height * scale)
                let drawOrigin = CGPoint(x: (canvasSize.width - drawSize.width) / 2,
                                         y: (canvasSize.height - drawSize.height) / 2)
                baseImage.draw(in: CGRect(origin: drawOrigin, size: drawSize))
            } else {
                let colors = [
                    UIColor(red: 0.04, green: 0.24, blue: 0.36, alpha: 1).cgColor,
                    UIColor(red: 0.05, green: 0.07, blue: 0.12, alpha: 1).cgColor,
                ] as CFArray
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                    cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: canvasSize.width, y: canvasSize.height), options: [])
                }
            }

            // 2. Smooth dark bottom scrim so lyrics stay legible on bright covers.
            let scrimColors = [
                UIColor.black.withAlphaComponent(0.0).cgColor,
                UIColor.black.withAlphaComponent(0.32).cgColor,
                UIColor.black.withAlphaComponent(0.76).cgColor,
                UIColor.black.withAlphaComponent(0.90).cgColor,
            ] as CFArray
            if let scrim = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                      colors: scrimColors,
                                      locations: [0.0, 0.35, 0.72, 1.0]) {
                cg.drawLinearGradient(
                    scrim,
                    start: CGPoint(x: 0, y: canvasSize.height * 0.36),
                    end: CGPoint(x: 0, y: canvasSize.height),
                    options: [.drawsAfterEndLocation]
                )
            }

            // 3. Measure and draw primary + optional secondary lyric lines near the bottom.
            let horizontalPadding: CGFloat = 34
            let bottomPadding: CGFloat = 30
            let maxWidth = canvasSize.width - horizontalPadding * 2

            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.lineBreakMode = .byTruncatingTail
            paragraph.lineSpacing = 4

            let shadow = NSShadow()
            shadow.shadowColor = UIColor.black.withAlphaComponent(0.65)
            shadow.shadowOffset = CGSize(width: 0, height: 2)
            shadow.shadowBlurRadius = 6

            let primaryFontSize: CGFloat = primary.count > 18 ? 30 : 35
            let primaryAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: primaryFontSize, weight: .bold),
                .foregroundColor: UIColor.white,
                .paragraphStyle: paragraph,
                .shadow: shadow,
            ]
            let primaryAttrStr = NSAttributedString(string: primary, attributes: primaryAttrs)
            let primaryMaxHeight: CGFloat = primaryFontSize * 2.55
            let primaryBounds = primaryAttrStr.boundingRect(
                with: CGSize(width: maxWidth, height: primaryMaxHeight),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )
            let primaryHeight = min(ceil(primaryBounds.height), primaryMaxHeight)

            var secondaryAttrStr: NSAttributedString?
            var secondaryHeight: CGFloat = 0
            let secondarySpacing: CGFloat = 10

            if let secondary, !secondary.isEmpty {
                let secParagraph = NSMutableParagraphStyle()
                secParagraph.alignment = .center
                secParagraph.lineBreakMode = .byTruncatingTail
                secParagraph.lineSpacing = 3
                let secAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 22, weight: .medium),
                    .foregroundColor: UIColor.white.withAlphaComponent(0.76),
                    .paragraphStyle: secParagraph,
                    .shadow: shadow,
                ]
                let str = NSAttributedString(string: secondary, attributes: secAttrs)
                let maxSecH: CGFloat = 58
                let bounds = str.boundingRect(
                    with: CGSize(width: maxWidth, height: maxSecH),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                )
                secondaryAttrStr = str
                secondaryHeight = min(ceil(bounds.height), maxSecH)
            }

            let totalTextHeight = primaryHeight + (secondaryHeight > 0 ? secondarySpacing + secondaryHeight : 0)
            let topY = canvasSize.height - bottomPadding - totalTextHeight

            primaryAttrStr.draw(
                with: CGRect(x: horizontalPadding, y: topY, width: maxWidth, height: primaryHeight),
                options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine],
                context: nil
            )

            if let secondaryAttrStr, secondaryHeight > 0 {
                secondaryAttrStr.draw(
                    with: CGRect(x: horizontalPadding, y: topY + primaryHeight + secondarySpacing, width: maxWidth, height: secondaryHeight),
                    options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine],
                    context: nil
                )
            }
        }
    }
}
