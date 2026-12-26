// SPDX-License-Identifier: GPL-3.0-only
import XCTest
@testable import Fit3Kit

@MainActor
final class SpotifyTests: XCTestCase {
    /// Spotify de mentira: responde pela rota e anota cada pedido.
    private final class Server {
        var log: [String] = []
        var replies: [String: [(Int, String)]] = [:]
        var headers: [String: String] = [:]
        var fails = false
        /// Quantos pedidos caem antes de a rede voltar.
        var drops = 0

        func reply(_ route: String, _ status: Int, _ body: String = "") { replies[route, default: []].append((status, body)) }

        func handle(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            if fails { throw URLError(.notConnectedToInternet) }
            await Task.yield()
            let path = request.url!.path.replacingOccurrences(of: "/v1/me/player", with: "")
            let query = request.url!.query.map { $0.contains("device_id") ? "?" + $0 : "" } ?? ""
            let route = "\(request.httpMethod!) \(path)"
            log.append(route + query)
            if drops > 0 { drops -= 1; throw URLError(.networkConnectionLost) }
            var queue = replies[route] ?? [(204, "")]
            let (status, body) = queue[0]
            if queue.count > 1 { queue.removeFirst(); replies[route] = queue }
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!)
        }
    }

    private var server: Server!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private let playing = #"{"is_playing":true,"progress_ms":1500,"currently_playing_type":"track","item":{"name":"Aquarela","duration_ms":240000,"artists":[{"name":"Toquinho"},{"name":"Vinicius"}]}}"#
    private var paused: String { playing.replacingOccurrences(of: #""is_playing":true"#, with: #""is_playing":false"#) }

    override func setUp() async throws { server = Server() }

    private func player(expiresIn: TimeInterval = 3600, loggedIn: Bool = true) -> SpotifyPlayer {
        let tokens = SpotifyTokens(access: "A1", refresh: "R1", expiresAt: clock + expiresIn, authorizedAt: clock)
        let server = server!
        return SpotifyPlayer(clientID: "c", tokens: loggedIn ? tokens : nil, now: { self.clock }) { try await server.handle($0) }
    }

    private func assertThrows(_ expected: SpotifyError, line: UInt = #line, _ body: () async throws -> Void) async {
        do { try await body(); XCTFail("esperava \(expected)", line: line) }
        catch { XCTAssertEqual(error as? SpotifyError, expected, line: line) }
    }

    // MARK: Login

    func testPKCEChallengeMatchesTheRFC() {
        XCTAssertEqual(SpotifyLogin.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
                       "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let verifier = SpotifyLogin.randomString()
        XCTAssertTrue((43...128).contains(verifier.count))
        XCTAssertNotEqual(verifier, SpotifyLogin.randomString())
    }

    func testClientIDIsCleanedAndChecked() {
        XCTAssertEqual(SpotifyLogin.cleanClientID("  0123456789ABCDEF0123456789abcdef\n"), "0123456789abcdef0123456789abcdef")
        XCTAssertNil(SpotifyLogin.cleanClientID("meu client id"))
        XCTAssertNil(SpotifyLogin.cleanClientID(""))
    }

    func testCallbackMustBelongToThisLogin() {
        XCTAssertEqual(SpotifyLogin.code(from: URL(string: "meufit3://callback?code=X&state=s1")!, state: "s1"), "X")
        XCTAssertNil(SpotifyLogin.code(from: URL(string: "meufit3://callback?code=X&state=outro")!, state: "s1"))
        XCTAssertNil(SpotifyLogin.code(from: URL(string: "meufit3://callback?error=access_denied&state=s1")!, state: "s1"))
    }

    func testAuthorizeURL() {
        let url = SpotifyLogin.authorizeURL(clientID: "abc", verifier: "v", state: "s").absoluteString
        XCTAssertTrue(url.hasPrefix("https://accounts.spotify.com/authorize?client_id=abc&response_type=code"))
        XCTAssertTrue(url.contains("code_challenge_method=S256"))
        XCTAssertFalse(url.contains("secret"))
    }

    func testFinishLoginStoresTokens() async throws {
        server.reply("POST /api/token", 200, #"{"access_token":"A","expires_in":3600,"refresh_token":"R"}"#)
        let player = player(loggedIn: false)
        var saved: SpotifyTokens?
        player.onTokens = { saved = $0 }
        try await player.finishLogin(code: "c", verifier: "v")
        XCTAssertEqual(saved?.refresh, "R")
        XCTAssertEqual(saved?.loginEndsAt, clock.addingTimeInterval(180 * 86400))
    }

    // MARK: Leitura

    func testReadsTheTrack() async throws {
        server.reply("GET ", 200, playing)
        let state = try await player().current()
        XCTAssertEqual(state, NowPlaying(title: "Aquarela", artist: "Toquinho, Vinicius", durationMs: 240_000,
                                         positionMs: 1500, isPlaying: true, observedAt: clock))
    }

    func testPodcastAdAndNothing() async throws {
        server.reply("GET ", 200, #"{"is_playing":true,"progress_ms":0,"currently_playing_type":"episode","item":{"name":"Ep. 1","duration_ms":10,"show":{"name":"Podcast"}}}"#)
        server.reply("GET ", 200, #"{"is_playing":true,"progress_ms":0,"currently_playing_type":"ad","item":null}"#)
        server.reply("GET ", 204)
        let player = player()
        let episode = try await player.current()
        XCTAssertEqual(episode?.artist, "Podcast")
        let ad = try await player.current()
        XCTAssertEqual(ad?.title, "Anúncio")
        let nothing = try await player.current()
        XCTAssertNil(nothing)
    }

    // MARK: Comandos

    func testPlayPauseFollowsTheRealState() async throws {
        server.reply("GET ", 200, playing)
        server.reply("GET ", 200, paused)
        let player = player()
        try await player.perform(.playPause)
        clock += 60
        try await player.perform(.playPause)
        XCTAssertEqual(server.log, ["GET ", "PUT /pause", "GET ", "PUT /play"])
    }

    func testTwoQuickTouchesPauseAndResume() async throws {
        server.reply("GET ", 200, playing) // o Spotify ainda diria "tocando" logo após a pausa
        let player = player()
        try await player.perform(.playPause)
        clock += 1
        try await player.perform(.playPause)
        XCTAssertEqual(server.log, ["GET ", "PUT /pause", "PUT /play"])
    }

    func testARecentReadingIsReused() async throws {
        server.reply("GET ", 200, playing)
        let player = player()
        _ = try await player.current()
        clock += 1
        try await player.perform(.playPause)
        XCTAssertEqual(server.log, ["GET ", "PUT /pause"])
    }

    func testNextAndPrevious() async throws {
        let player = player()
        try await player.perform(.next)
        try await player.perform(.previous)
        XCTAssertEqual(server.log, ["POST /next", "POST /previous"])
    }

    func testPlayWakesThePhoneWhenNothingIsActive() async throws {
        server.reply("GET ", 204)
        server.reply("PUT /play", 404)
        server.reply("PUT /play", 204)
        server.reply("GET /devices", 200, #"{"devices":[{"id":"tv","is_active":false,"is_restricted":false,"type":"TV"},{"id":"fone","is_active":false,"is_restricted":false,"type":"Smartphone"}]}"#)
        try await player().perform(.playPause)
        XCTAssertEqual(server.log, ["GET ", "PUT /play", "GET /devices", "PUT /play?device_id=fone"])
    }

    func testNeverStartsMusicOnATVByItself() async {
        server.reply("GET ", 204)
        server.reply("PUT /play", 404)
        server.reply("GET /devices", 200, #"{"devices":[{"id":"tv","is_active":false,"is_restricted":false,"type":"TV"}]}"#)
        await assertThrows(.noDevice) { try await self.player().perform(.playPause) }
        XCTAssertFalse(server.log.contains { $0.contains("device_id") })
    }

    func testPausingWhatIsAlreadyPausedIsNotAnError() async throws {
        server.reply("PUT /pause", 403, #"{"error":{"status":403,"message":"x","reason":"UNKNOWN"}}"#)
        try await player().perform(.stop)
    }

    func testARefusedPauseThatDidNotPauseIsAnError() async {
        server.reply("GET ", 200, playing)
        server.reply("PUT /pause", 403, #"{"error":{"status":403,"message":"x","reason":"UNKNOWN"}}"#)
        await assertThrows(.restricted) { try await self.player().perform(.stop) }
    }

    func testARefusedPlayGoesToThePhone() async throws {
        server.reply("GET ", 200, paused)
        server.reply("PUT /play", 403, #"{"error":{"status":403,"message":"x","reason":"UNKNOWN"}}"#)
        server.reply("PUT /play", 204)
        server.reply("GET /devices", 200, #"{"devices":[{"id":"fone","is_active":false,"is_restricted":false,"type":"Smartphone"}]}"#)
        try await player().perform(.playPause)
        XCTAssertEqual(server.log, ["GET ", "PUT /play", "GET ", "GET /devices", "PUT /play?device_id=fone"])
    }

    func testTheLastPhoneIsTriedWhenItLeavesTheList() async throws {
        let onPhone = playing.replacingOccurrences(of: #"{"is_playing""#, with: #"{"device":{"id":"fone","type":"Smartphone","is_restricted":false},"is_playing""#)
        server.reply("GET ", 200, onPhone)
        server.reply("GET ", 204)
        server.reply("PUT /play", 404)
        server.reply("PUT /play", 204)
        server.reply("GET /devices", 200, #"{"devices":[]}"#)
        let player = player()
        var saved: String?
        player.onPhone = { saved = $0 }
        _ = try await player.current()
        XCTAssertEqual(saved, "fone")
        clock += 600
        try await player.perform(.playPause)
        XCTAssertEqual(server.log.last, "PUT /play?device_id=fone")
        XCTAssertEqual(player.phoneID, "fone", "ficar sem nada tocando não esquece o celular")
    }

    func testATVIsNotRememberedAsThePhone() async throws {
        server.reply("GET ", 200, playing.replacingOccurrences(of: #"{"is_playing""#, with: #"{"device":{"id":"tv","type":"TV"},"is_playing""#))
        let player = player()
        _ = try await player.current()
        XCTAssertNil(player.phoneID)
    }

    func testADroppedConnectionIsRetriedForPauseButNotForNext() async throws {
        server.drops = 1
        try await player().perform(.stop)
        XCTAssertEqual(server.log, ["PUT /pause", "PUT /pause"])
        server.log = []
        server.drops = 1
        await assertThrows(.offline) { try await self.player().perform(.next) }
        XCTAssertEqual(server.log, ["POST /next"], "repetir poderia pular duas faixas")
    }

    func testFreeAccount() async {
        server.reply("POST /next", 403, #"{"error":{"status":403,"message":"x","reason":"PREMIUM_REQUIRED"}}"#)
        await assertThrows(.premiumRequired) { try await self.player().perform(.next) }
    }

    // MARK: Acesso

    func testExpiredAccessIsRenewedOnceForSimultaneousRequests() async throws {
        server.reply("POST /api/token", 200, #"{"access_token":"A2","expires_in":3600,"refresh_token":"R2"}"#)
        let player = player(expiresIn: -1)
        async let one: Void = player.perform(.next)
        async let two: Void = player.perform(.next)
        _ = try await (one, two)
        XCTAssertEqual(server.log.filter { $0.contains("token") }.count, 1)
        XCTAssertEqual(player.tokens?.refresh, "R2")
        XCTAssertEqual(player.tokens?.authorizedAt, clock)
    }

    func testRejectedAccessIsRenewedAndRetried() async throws {
        server.reply("POST /next", 401)
        server.reply("POST /next", 204)
        server.reply("POST /api/token", 200, #"{"access_token":"A2","expires_in":3600}"#)
        let player = player()
        try await player.perform(.next)
        XCTAssertEqual(server.log, ["POST /next", "POST /api/token", "POST /next"])
        XCTAssertEqual(player.tokens?.refresh, "R1", "sem refresh novo, o antigo continua valendo")
    }

    func testRevokedLoginAsksToSignInAgain() async {
        server.reply("POST /api/token", 400, #"{"error":"invalid_grant"}"#)
        let player = player(expiresIn: -1)
        await assertThrows(.needsLogin) { try await player.perform(.next) }
        XCTAssertFalse(player.isLoggedIn)
    }

    func testNetworkTroubleKeepsTheLogin() async {
        let player = player(expiresIn: -1)
        server.fails = true
        await assertThrows(.offline) { try await player.perform(.next) }
        server.fails = false
        server.reply("POST /api/token", 503)
        await assertThrows(.server(503)) { try await player.perform(.next) }
        XCTAssertTrue(player.isLoggedIn)
    }

    func testRateLimitIsRespected() async throws {
        server.headers = ["Retry-After": "30"]
        server.reply("POST /next", 429)
        server.reply("POST /next", 204)
        let player = player()
        await assertThrows(.rateLimited(until: clock + 30)) { try await player.perform(.next) }
        await assertThrows(.rateLimited(until: clock + 30)) { try await player.perform(.next) }
        XCTAssertEqual(server.log.count, 1, "não insiste enquanto o Spotify pediu para esperar")
        clock += 31
        try await player.perform(.next)
        XCTAssertEqual(server.log.count, 2)
    }
}
