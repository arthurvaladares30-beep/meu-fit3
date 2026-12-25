// SPDX-License-Identifier: GPL-3.0-only
// Vetores do SAMessageData.Builder original, via Vinizera-ai/samsung-app-for-ios (GPL-3.0).
import XCTest
@testable import Fit3Kit

final class MediaTests: XCTestCase {
    func testCapabilityAndVolumeMatchStockBuilder() {
        XCTAssertEqual(BandMedia.capability(maxVolume: 160, warningVolume: 106),
                       [0x54, 2, 1, 0xA0, 0, 0, 0, 2, 0x6A, 0, 0, 0])
        XCTAssertEqual(BandMedia.volumeInfo(80, headset: true), [0x55, 2, 1, 80, 0, 0, 0, 2, 2])
        XCTAssertEqual(BandMedia.volumeInfo(0, headset: false), [0x55, 2, 1, 0, 0, 0, 0, 2, 1])
    }

    func testMediaChangedEchoesScreenState() {
        XCTAssertEqual(BandMedia.screenState([1, 1, 2]), 2)
        for state: UInt8 in 0...2 {
            XCTAssertEqual(BandMedia.mediaChanged(screenState: state), [0x57, 1, 1, state])
        }
    }

    func testAppCount() {
        XCTAssertEqual(Array(BandMedia.appCount(appId: "com.spotify.music")[0..<6]), [0xD8, 2, 1, 1, 2, 17])
        XCTAssertEqual(BandMedia.appCount(appId: ""), [0xD8, 2, 1, 0, 2, 0])
    }

    func testRemoteControlPressAndRelease() {
        XCTAssertEqual(BandMedia.parseRemote([0x04, 1, 4, 2, 2]), BandMedia.Remote(action: .next, pressed: true))
        XCTAssertEqual(BandMedia.parseRemote([0x04, 1, 2, 2, 1]), BandMedia.Remote(action: .playPause, pressed: false))
        XCTAssertEqual(BandMedia.parseRemote([0x04, 1, 3]), BandMedia.Remote(action: .previous, pressed: true))
        XCTAssertNil(BandMedia.parseRemote([0x44, 1, 4]))
    }

    func testVolumeControl() {
        XCTAssertEqual(BandMedia.parseVolume([7, 1, 1, 2, 7]), BandMedia.Volume(action: .set, value: 7))
        XCTAssertEqual(BandMedia.parseVolume([7, 1, 2]), BandMedia.Volume(action: .up, value: nil))
        XCTAssertEqual(BandMedia.parseVolume([7, 1, 1, 2, 80, 0, 0, 0]), BandMedia.Volume(action: .set, value: 80))
        XCTAssertEqual(BandMedia.parseVolume([7, 1, 3]), BandMedia.Volume(action: .down, value: nil))
    }

    func testRequestedAppId() {
        let app = Array("org.example.player".utf8)
        XCTAssertEqual(BandMedia.requestedAppId([9, 1, UInt8(app.count)] + app), "org.example.player")
        XCTAssertEqual(BandMedia.requestedAppId([0x89, 1, 1, UInt8(app.count)] + app), "org.example.player")
        XCTAssertNil(BandMedia.requestedAppId([0x89, 1, 1, 50]))
    }

    func testMetadataAndPlaybackState() {
        let meta = BandMedia.metadata(title: "Música", artist: "Artista", durationMs: 90_000, appId: "com.apple.Music")
        XCTAssertEqual(Array(meta[0...1]), [0xD1, 5])
        XCTAssertTrue(meta.hex.contains("01" + "905f010000000000"))
        XCTAssertTrue(meta.hex.hasSuffix("050f" + Array("com.apple.Music".utf8).hex))
        let stopped = BandMedia.playbackState(.stopped, positionMs: 0, appId: "")
        XCTAssertEqual(Array(stopped[0...3]), [0xD2, 4, 1, 1])
        XCTAssertTrue(stopped.hex.contains("04" + String(repeating: "ff", count: 8)))
    }
}

final class MediaSessionTests: XCTestCase {
    private var sent: [[UInt8]] = []
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private var session: MediaSession!

    override func setUp() {
        sent = []
        session = MediaSession(appId: "com.spotify.music", appTitle: "Spotify", now: { [unowned self] in clock })
        session.send = { [unowned self] in sent.append($0) }
    }

    /// Ids das mensagens enviadas: 24 player, 17 faixa, 18 tocando/pausado.
    private var ids: [Int] { sent.compactMap { SAHeader($0)?.id } }

    private func song(_ title: String = "Faixa", playing: Bool = true, position: Int64 = 0) -> NowPlaying {
        NowPlaying(title: title, artist: "Artista", durationMs: 200_000, positionMs: position, isPlaying: playing, observedAt: clock)
    }

    func testPlayerIsAnnouncedBeforeTheTrack() {
        session.update(song())
        XCTAssertTrue(sent.isEmpty, "sem pulseira, nada é enviado")
        session.connected()
        XCTAssertEqual(ids, [24, 17, 18])
    }

    func testNothingIsRepeatedWithoutAChange() {
        session.connected()
        session.update(song())
        sent = []
        clock += 5
        session.update(song(position: 5_000))
        XCTAssertEqual(sent, [])
        // Abrir a tela de música devolve só o estado da tela.
        session.handle([1, 1, 1])
        XCTAssertEqual(ids, [23])
    }

    func testPauseSendsOnlyThePlaybackState() {
        session.connected()
        session.update(song())
        sent = []
        session.update(song(playing: false, position: 1_000))
        XCTAssertEqual(ids, [18])
        XCTAssertEqual(sent[0][3], BandMedia.Playback.paused.rawValue)
    }

    func testSeekingOnThePhoneMovesTheProgressBar() {
        session.connected()
        session.update(song())
        sent = []
        session.update(song(position: 90_000))
        XCTAssertEqual(ids, [18])
    }

    func testPositionAdvancesWhilePlaying() {
        session.connected()
        session.update(song(position: 10_000))
        sent = []
        clock += 7
        session.handle([3])
        XCTAssertEqual(sent, [BandMedia.playbackState(.playing, positionMs: 17_000, appId: "com.spotify.music")])
        clock += 10_000
        XCTAssertEqual(session.nowPlaying?.position(at: clock), 200_000, "não passa do fim da faixa")
    }

    func testOneTouchIsOneAction() {
        var actions: [BandMedia.RemoteAction] = []
        session.onAction = { actions.append($0) }
        session.handle([4, 1, 4, 2, 1]) // solto
        session.handle([4, 1, 4, 2, 2]) // pressionado
        XCTAssertEqual(actions, [.next])
    }

    func testReconnectingAnnouncesEverythingAgain() {
        session.connected()
        session.update(song())
        session.disconnected()
        sent = []
        session.connected()
        XCTAssertEqual(ids, [24, 17, 18])
    }

    func testScreenEventsAndDisconnect() {
        var screen: [Bool] = []
        session.onScreen = { screen.append($0) }
        session.connected()
        session.handle([1, 1, 1])
        session.handle([1, 1, 0])
        session.handle([1, 1, 1])
        session.disconnected()
        XCTAssertEqual(screen, [true, false, true, false])
    }

    func testNoPlayerLeavesTheScreenEmpty() {
        session.connected()
        session.update(song())
        sent = []
        session.update(nil)
        XCTAssertEqual(sent.first, BandMedia.appCount(appId: ""))
        // Perguntas sobre um player que não está ativo ficam sem resposta.
        sent = []
        session.handle([9, 1, 17] + Array("com.spotify.music".utf8))
        XCTAssertEqual(sent, [])
    }

    func testCapabilityVolumeAndAppInfo() {
        session.volume = { (7, true) }
        session.connected()
        session.update(song())
        sent = []
        session.handle([5])
        session.handle([6])
        session.handle([8, 1, 17] + Array("com.spotify.music".utf8))
        session.handle([9, 1, 17] + Array("com.spotify.music".utf8))
        XCTAssertEqual(ids, [20, 21, 22, 25])
        XCTAssertEqual(sent[1], BandMedia.volumeInfo(7, headset: true))
    }
}
