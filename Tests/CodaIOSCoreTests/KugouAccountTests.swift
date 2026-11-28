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
}
