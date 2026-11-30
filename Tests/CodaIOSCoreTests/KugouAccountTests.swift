import Foundation
import Testing
@testable import CodaCore

@Suite("Kugou Concept VIP & Credential Import")
struct KugouAccountTests {
    @Test("Detects active Concept VIP from busi_vip with expiry date")
    func detectsConceptVIP() {
        let payload: [String: Any] = [
            "status": 1,
            "data": [
                "is_vip": 0,
                "vip_type": 0,
                "busi_vip": [
                    [
                        "busi_type": "concept",
                        "is_vip": 1,
                        "vip_end_time": "2099-12-31 23:59:59",
                    ]
                ],
            ],
        ]
        let details = MusicMembership.kugouDetails(payload)
        #expect(details.membership == .kugouConceptVIP)
        #expect(details.membership.isMember == true)
        #expect(details.expiresAt != nil)
    }

    @Test("Falls back to Super VIP when busi_vip has no active concept entry")
    func fallsBackToMainVIP() {
        let payload: [String: Any] = [
            "status": 1,
            "data": [
                "is_vip": 1,
                "vip_type": 6,
                "vip_end_time": "2099-06-01 00:00:00",
                "busi_vip": [
                    [
                        "busi_type": "concept",
                        "is_vip": 0,
                        "vip_end_time": "2020-01-01 00:00:00",
                    ]
                ],
            ],
        ]
        let details = MusicMembership.kugouDetails(payload)
        #expect(details.membership == .kugouSuper)
        #expect(details.expiresAt != nil)
    }

    @Test("Reports non-member when both concept and standard VIP are inactive")
    func reportsNonMember() {
        let payload: [String: Any] = [
            "status": 1,
            "data": [
                "is_vip": 0,
                "vip_type": 0,
                "busi_vip": [],
            ],
        ]
        let details = MusicMembership.kugouDetails(payload)
        #expect(details.membership == .none)
        #expect(details.membership.isMember == false)
    }

    @Test("Parses Coda login transfer JSON")
    @MainActor
    func parsesCodaTransferJSON() throws {
        let raw = """
        {
          "format": "coda-login",
          "version": 1,
          "accounts": [
            {
              "id": "kugou:12345678",
              "provider": "kugou",
              "userID": "12345678",
              "nickname": "TestUser",
              "credentials": {
                "userid": "12345678",
                "token": "abcdef1234567890"
              }
            }
          ]
        }
        """
        let accounts = try MusicAccountManager.parseImportedCredentials(raw)
        #expect(accounts.count == 1)
        #expect(accounts[0].userID == "12345678")
        #expect(accounts[0].credentials["token"] == "abcdef1234567890")
    }

    @Test("Parses PC MusicGo config.json pluginVars format")
    @MainActor
    func parsesPCMusicGoConfig() throws {
        let raw = """
        {
          "pluginVars": {
            "酷狗概念版": {
              "userid": "87654321",
              "token": "pc_token_xyz",
              "KUGOU_API_MID": "mid_value_123",
              "dfid": "dfid_value_456"
            }
          }
        }
        """
        let accounts = try MusicAccountManager.parseImportedCredentials(raw)
        #expect(accounts.count == 1)
        #expect(accounts[0].userID == "87654321")
        #expect(accounts[0].credentials["token"] == "pc_token_xyz")
        #expect(accounts[0].credentials["KUGOU_API_MID"] == "mid_value_123")
        #expect(accounts[0].credentials["dfid"] == "dfid_value_456")
    }

    @Test("Formats todayDateString as Gregorian yyyy-MM-dd in Asia/Shanghai")
    func formatsReceiveDayString() {
        let sample = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01 08:00:00 +0800
        #expect(KugouMusicAuth.todayDateString(date: sample) == "2026-01-01")
    }

    @Test("Renders lock-screen lyric artwork at 600x600 with and without base artwork")
    func rendersLockScreenLyricArtwork() {
        let renderedFallback = LockScreenLyricArtworkRenderer.render(
            baseImage: nil,
            primary: "故事的小黄花 从出生那年就飘着",
            secondary: "童年的荡秋千 随记忆一直晃到现在"
        )
        #expect(renderedFallback.size == LockScreenLyricArtworkRenderer.canvasSize)

        let renderedWithBase = LockScreenLyricArtworkRenderer.render(
            baseImage: renderedFallback,
            primary: "刮风这天我试过握着你手",
            secondary: nil
        )
        #expect(renderedWithBase.size == LockScreenLyricArtworkRenderer.canvasSize)
    }

    @Test("Parses custom Cloudflare Pages AltStore source JSON")
    func parsesAltStoreSourceJSON() throws {
        let json = """
        {
          "name": "MusicGo",
          "apps": [
            {
              "bundleIdentifier": "com.amzkang.musicgo",
              "versions": [
                {
                  "version": "1.0.0",
                  "downloadURL": "https://musicgo.glancake.de5.net/MusicGo-iOS-1.0.0.ipa"
                }
              ]
            }
          ]
        }
        """
        let url = URL(string: "https://musicgo.glancake.de5.net/altstore.json")!
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let release = try ReleaseChecker.parseAltStoreSource(data: Data(json.utf8), response: response)
        #expect(release.version == "1.0.0")
        #expect(release.ipaURL?.absoluteString == "https://musicgo.glancake.de5.net/MusicGo-iOS-1.0.0.ipa")
    }

    @Test("Resolves exact current lyric line immediately without off-by-one lag")
    func resolvesLockScreenLyricLineAccurately() {
        let lyrics = ParsedLyrics(lines: [
            LyricLine(id: 0, time: 10, text: "第一句歌词", translation: "First line"),
            LyricLine(id: 1, time: 15, text: "第二句歌词", translation: nil),
            LyricLine(id: 2, time: 20, text: "第三句歌词", translation: nil),
        ])

        let line0 = LockScreenLyricResolver.resolve(lyrics: lyrics, activeIndex: 0, isPlaying: true, showTranslation: true)
        #expect(line0?.primary == "第一句歌词")
        #expect(line0?.secondary == "First line")

        let line1 = LockScreenLyricResolver.resolve(lyrics: lyrics, activeIndex: 1, isPlaying: true, showTranslation: true)
        #expect(line1?.primary == "第二句歌词")
        #expect(line1?.secondary == "第三句歌词")

        let paused = LockScreenLyricResolver.resolve(lyrics: lyrics, activeIndex: 1, isPlaying: false, showTranslation: true)
        #expect(paused == nil)
    }

    @Test("Parses semicolon-separated userid and token string")
    @MainActor
    func parsesCookieKeyValueString() throws {
        let raw = "userid=99887766; token=tok_9988; dfid=mydfid"
        let accounts = try MusicAccountManager.parseImportedCredentials(raw)
        #expect(accounts.count == 1)
        #expect(accounts[0].userID == "99887766")
        #expect(accounts[0].credentials["token"] == "tok_9988")
        #expect(accounts[0].credentials["dfid"] == "mydfid")
    }

    @Test("Cloud playlist mapping preserves albuminfo.id and playbackParameters defaults empty album_id to 0")
    func cloudPlaylistAlbumIDAndFallback() throws {
        let raw: [String: Any] = [
            "hash": "AABBCCDD11223344",
            "name": "周杰伦 - 晴天",
            "mixsongid": 987654,
            "timelen": 269000,
            "albuminfo": ["id": 556677, "name": "叶惠美"],
            "singerinfo": [["name": "周杰伦"]],
        ]
        let mapped = try #require(KugouMusicAPI.mapCloudPlaylistTrack(raw))
        #expect(mapped.kugouAlbumId == "556677")
        #expect(mapped.album == "叶惠美")

        let paramsEmpty = KugouMusicAPI.playbackParameters(
            hash: "AABBCCDD11223344",
            albumAudioId: "",
            albumId: "",
            quality: .exhigh,
            credentials: ["userid": "123", "token": "tok"],
            timestamp: 1_767_225_600
        )
        #expect(paramsEmpty["album_id"] == "0")
        #expect(paramsEmpty["album_audio_id"] == "0")

        let paramsProvided = KugouMusicAPI.playbackParameters(
            hash: "AABBCCDD11223344",
            albumAudioId: "987654",
            albumId: "556677",
            quality: .exhigh,
            credentials: ["userid": "123", "token": "tok"],
            timestamp: 1_767_225_600
        )
        #expect(paramsProvided["album_id"] == "556677")
    }

    @Test("Playback metadata rematch normalizes titles/artists and rejects unwanted variants")
    func playbackMetadataRematching() {
        let target = ProviderSong(
            id: 1,
            name: "珊瑚海（电影版）",
            artists: "周杰伦 / 梁心颐",
            album: "十一月的萧邦",
            coverURL: nil,
            duration: 256,
            kugouHash: "OLDHASH",
            kugouAlbumAudioId: "111"
        )
        let djVariant = ProviderSong(
            id: 2,
            name: "珊瑚海 (DJ版)",
            artists: "周杰伦、梁心颐",
            album: "",
            coverURL: nil,
            duration: 256,
            kugouHash: "DJHASH",
            kugouAlbumAudioId: "222"
        )
        let validMatch = ProviderSong(
            id: 3,
            name: "珊瑚海 (电影版)",
            artists: "周杰伦, 梁心颐",
            album: "十一月的萧邦",
            coverURL: nil,
            duration: 255,
            kugouHash: "NEWHASH",
            kugouAlbumAudioId: "333"
        )
        let matched = KugouMusicAPI.bestPlaybackMetadataMatch(for: target, in: [djVariant, validMatch])
        #expect(matched?.kugouHash == "NEWHASH")

        let plainTarget = ProviderSong(
            id: 4,
            name: "晴天",
            artists: "周杰伦",
            album: "叶惠美",
            coverURL: nil,
            duration: 269,
            kugouHash: "OLD2"
        )
        let liveCut = ProviderSong(
            id: 5,
            name: "晴天 (Live)",
            artists: "周杰伦",
            album: "",
            coverURL: nil,
            duration: 269,
            kugouHash: "LIVEHASH"
        )
        let movieTag = ProviderSong(
            id: 6,
            name: "晴天 (主题曲)",
            artists: "周杰伦",
            album: "叶惠美",
            coverURL: nil,
            duration: 270,
            kugouHash: "STUDIOTAG"
        )
        let tier3 = KugouMusicAPI.bestPlaybackMetadataMatch(for: plainTarget, in: [liveCut, movieTag])
        #expect(tier3?.kugouHash == "STUDIOTAG")
    }

    @Test("Cloud playlist mapping ignores ogg_320_hash, prefers mixsongid over audio_id, and playbackURL rejects OGG")
    func rejectsOggHashesAndUrls() throws {
        let raw: [String: Any] = [
            "hash": "3F98A771F8F33556966A9990F66D95C4",
            "name": "卓文萱 - 读心术",
            "audio_id": 111111,
            "mixsongid": 32092492,
            "timelen": 260000,
            "albuminfo": ["id": 965920, "name": "习惯"],
            "singerinfo": [["name": "卓文萱"]],
            "trans_param": [
                "ogg_128_hash": "DCCCFDA831285ACC35487FA3EA77F992",
                "ogg_320_hash": "E619FAFA2881D40E9F88E4A0756E4F9C",
            ],
        ]
        let mapped = try #require(KugouMusicAPI.mapCloudPlaylistTrack(raw))
        #expect(mapped.kugouHash == "3F98A771F8F33556966A9990F66D95C4")
        #expect(mapped.kugouQualityHashes?["exhigh"] == nil)
        #expect(mapped.kugouAlbumAudioId == "32092492")

        let oggResponse: [String: Any] = [
            "status": 1,
            "extName": "ogg",
            "url": ["https://fs.open.kugou.com/abc123/test.ogg"],
        ]
        #expect(KugouMusicAPI.playbackURL(in: oggResponse).isEmpty)

        let mixedResponse: [String: Any] = [
            "status": 1,
            "url": [
                "https://fs.open.kugou.com/abc123/test.ogg",
                "https://fs.open.kugou.com/abc123/test.mp3",
            ],
        ]
        #expect(KugouMusicAPI.playbackURL(in: mixedResponse) == "https://fs.open.kugou.com/abc123/test.mp3")
    }
}
