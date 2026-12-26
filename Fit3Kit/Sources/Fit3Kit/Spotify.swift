// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
//
// Spotify pela Web API oficial (nível Personal, que exige conta Premium). O login usa
// Authorization Code com PKCE, sem Client Secret. A rede entra por `transport`, para testar tudo
// sem internet.
import CryptoKit
import Foundation

public struct SpotifyTokens: Codable, Equatable {
    public var access: String
    public var refresh: String
    public var expiresAt: Date
    /// O login vale 180 dias a partir da autorização, mesmo renovando o acesso.
    public var authorizedAt: Date

    public init(access: String, refresh: String, expiresAt: Date, authorizedAt: Date) {
        self.access = access
        self.refresh = refresh
        self.expiresAt = expiresAt
        self.authorizedAt = authorizedAt
    }

    public var loginEndsAt: Date { authorizedAt.addingTimeInterval(180 * 24 * 3600) }
}

public enum SpotifyError: Error, Equatable {
    case needsLogin
    case premiumRequired
    /// O Spotify recusou o comando no estado atual (por exemplo, pausar o que já está pausado).
    case restricted
    /// Nenhum aparelho com o Spotify aberto.
    case noDevice
    case rateLimited(until: Date)
    case offline
    case server(Int)
}

// MARK: - Login

public enum SpotifyLogin {
    public static let redirectURI = "meufit3://callback"
    public static let callbackScheme = "meufit3"
    static let scopes = "user-read-playback-state user-modify-playback-state"

    /// Tira espaços e quebras que vêm junto ao colar. O Client ID tem 32 caracteres hexadecimais.
    public static func cleanClientID(_ text: String) -> String? {
        let id = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return id.count == 32 && id.allSatisfy(\.isHexDigit) ? id : nil
    }

    static func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func randomString(bytes: Int = 48) -> String {
        var generator = SystemRandomNumberGenerator()
        return base64url(Data((0..<bytes).map { _ in UInt8.random(in: .min ... .max, using: &generator) }))
    }

    public static func challenge(for verifier: String) -> String {
        base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    public static func authorizeURL(clientID: String, verifier: String, state: String) -> URL {
        var parts = URLComponents(string: "https://accounts.spotify.com/authorize")!
        parts.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "scope", value: scopes),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge(for: verifier)),
        ]
        return parts.url!
    }

    /// O código da volta do login, ou nil se a pessoa recusou ou a resposta não é deste pedido.
    public static func code(from callback: URL, state: String) -> String? {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("state") == state else { return nil }
        return value("code")
    }

    static func tokenRequest(_ fields: [(String, String)]) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let body = fields.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
        request.httpBody = Data(body.joined(separator: "&").utf8)
        return request
    }

    struct TokenReply: Decodable {
        let access_token: String
        let expires_in: Double
        let refresh_token: String?
    }
}

// MARK: - Player

/// Lê o que toca e manda os comandos. Um comando no pulso vira no máximo duas ou três chamadas.
@MainActor
public final class SpotifyPlayer {
    public typealias Transport = (URLRequest) async throws -> (Data, HTTPURLResponse)

    public let clientID: String
    public private(set) var tokens: SpotifyTokens? {
        didSet { if tokens != oldValue { onTokens(tokens) } }
    }
    /// Guardar (ou apagar, com nil) o login.
    public var onTokens: (SpotifyTokens?) -> Void = { _ in }
    /// O celular onde a música tocou por último. Pausado e bloqueado, ele some da lista de aparelhos,
    /// mas às vezes ainda aceita o comando.
    public var phoneID: String? {
        didSet { if phoneID != oldValue { onPhone(phoneID) } }
    }
    public var onPhone: (String?) -> Void = { _ in }

    private let transport: Transport
    private let now: () -> Date
    private var refreshing: Task<String, Error>?
    private var blockedUntil: Date?
    /// Se estava tocando na última leitura ou depois do último comando.
    private var known: (playing: Bool, at: Date)?

    public init(clientID: String, tokens: SpotifyTokens?, now: @escaping () -> Date = Date.init,
                transport: @escaping Transport) {
        self.clientID = clientID
        self.tokens = tokens
        self.now = now
        self.transport = transport
    }

    public var isLoggedIn: Bool { tokens != nil }

    public func logOut() {
        refreshing?.cancel()
        refreshing = nil
        tokens = nil
        known = nil
    }

    public func finishLogin(code: String, verifier: String) async throws {
        let request = SpotifyLogin.tokenRequest([
            ("grant_type", "authorization_code"), ("code", code), ("redirect_uri", SpotifyLogin.redirectURI),
            ("client_id", clientID), ("code_verifier", verifier),
        ])
        let (data, response) = try await exchange(request)
        guard response.statusCode == 200,
              let reply = try? JSONDecoder().decode(SpotifyLogin.TokenReply.self, from: data),
              let refresh = reply.refresh_token else { throw SpotifyError.needsLogin }
        tokens = SpotifyTokens(access: reply.access_token, refresh: refresh,
                               expiresAt: now().addingTimeInterval(reply.expires_in), authorizedAt: now())
    }

    // MARK: Comandos

    /// O que toca agora, em qualquer aparelho da conta. nil = nada ativo.
    public func current() async throws -> NowPlaying? {
        let (data, status) = try await call("GET", "/me/player", query: [("additional_types", "track,episode")])
        let state = status == 204 || data.isEmpty ? nil : try Self.parse(data, at: now())
        if let phone = Self.phone(data) { phoneID = phone }
        known = (state?.isPlaying ?? false, now())
        return state
    }

    public func perform(_ action: BandMedia.RemoteAction) async throws {
        do {
            switch action {
            case .playPause:
                if try await isPlayingNow() { try await pause() } else { try await play() }
            case .stop: try await pause()
            case .next, .previous:
                known = nil
                _ = try await call("POST", action == .next ? "/me/player/next" : "/me/player/previous")
            }
        } catch SpotifyError.noDevice {
            known = nil
            // Nada a pausar; para os outros botões, acorda o Spotify do celular.
            guard action != .stop else { return }
            try await playOnPhone()
        }
    }

    /// O que já se sabe só vale por 3 segundos: a música pode ter sido pausada no celular. Nesse
    /// intervalo, vale mais que perguntar: o Spotify demora um instante para refletir um comando.
    private func isPlayingNow() async throws -> Bool {
        if let known, now().timeIntervalSince(known.at) < 3 { return known.playing }
        return try await current()?.isPlaying ?? false
    }

    private func pause() async throws {
        do { _ = try await call("PUT", "/me/player/pause") }
        catch SpotifyError.restricted {
            // Recusado porque já estava pausado, ou recusado de verdade? Só perguntando.
            guard try await current()?.isPlaying != true else { throw SpotifyError.restricted }
        }
        known = (false, now())
    }

    private func play() async throws {
        do { _ = try await call("PUT", "/me/player/play") }
        catch SpotifyError.restricted {
            if try await current()?.isPlaying != true { try await playOnPhone() }
        }
        known = (true, now())
    }

    /// Sem aparelho ativo, retoma no celular. Nunca escolhe sozinho uma TV ou caixa de som.
    private func playOnPhone() async throws {
        struct Reply: Decodable {
            struct Device: Decodable {
                let id: String?
                let is_active: Bool
                let is_restricted: Bool
                let type: String
            }
            let devices: [Device]
        }
        let (data, _) = try await call("GET", "/me/player/devices")
        let devices = ((try? JSONDecoder().decode(Reply.self, from: data))?.devices ?? [])
            .filter { $0.id != nil && !$0.is_restricted }
        guard let id = (devices.first { $0.is_active } ?? devices.first { $0.type.lowercased() == "smartphone" })?.id ?? phoneID
        else { throw SpotifyError.noDevice }
        _ = try await call("PUT", "/me/player/play", query: [("device_id", id)])
        known = (true, now())
    }

    // MARK: Rede

    private func exchange(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do { return try await transport(request) }
        catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .networkConnectionLost && request.httpMethod != "POST" {
            // Com o iPhone bloqueado, o iOS derruba a conexão que ficou aberta e o primeiro pedido cai.
            // Repetir "pausar" ou "tocar" não faz mal; "avançar" (POST) poderia pular duas faixas.
            do { return try await transport(request) }
            catch is CancellationError { throw CancellationError() }
            catch { throw SpotifyError.offline }
        } catch { throw SpotifyError.offline }
    }

    private func call(_ method: String, _ path: String, query: [(String, String)] = []) async throws -> (Data, Int) {
        if let blockedUntil, now() < blockedUntil { throw SpotifyError.rateLimited(until: blockedUntil) }
        var parts = URLComponents(string: "https://api.spotify.com/v1" + path)!
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) } }
        var token = try await accessToken()
        var retried = false
        while true {
            var request = URLRequest(url: parts.url!, timeoutInterval: 10)
            request.httpMethod = method
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            if method != "GET" { request.httpBody = Data() } // o Spotify exige Content-Length: 0
            let (data, response) = try await exchange(request)
            switch response.statusCode {
            case 200..<300:
                return (data, response.statusCode)
            case 401 where !retried:
                retried = true
                token = try await accessToken(replacing: token)
            case 401:
                tokens = nil
                throw SpotifyError.needsLogin
            case 403:
                throw Self.reason(data) == "PREMIUM_REQUIRED" ? SpotifyError.premiumRequired : SpotifyError.restricted
            case 404:
                throw SpotifyError.noDevice
            case 429:
                let wait = response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 5
                let until = now().addingTimeInterval(max(1, wait))
                blockedUntil = until
                throw SpotifyError.rateLimited(until: until)
            default:
                throw SpotifyError.server(response.statusCode)
            }
        }
    }

    /// O acesso atual, renovado quando está para vencer. Pedidos ao mesmo tempo dividem uma só
    /// renovação: o Spotify pode trocar o refresh token, e usar o antigo duas vezes derruba o login.
    private func accessToken(replacing rejected: String? = nil) async throws -> String {
        if let refreshing { return try await refreshing.value }
        guard let tokens else { throw SpotifyError.needsLogin }
        if tokens.access != rejected, tokens.expiresAt.timeIntervalSince(now()) > 60 { return tokens.access }
        let task = Task { try await self.refresh(tokens) }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    private func refresh(_ old: SpotifyTokens) async throws -> String {
        let (data, response) = try await exchange(SpotifyLogin.tokenRequest([
            ("grant_type", "refresh_token"), ("refresh_token", old.refresh), ("client_id", clientID),
        ]))
        guard response.statusCode == 200,
              let reply = try? JSONDecoder().decode(SpotifyLogin.TokenReply.self, from: data) else {
            // Só um pedido recusado apaga o login; uma falha do servidor é passageira.
            guard (400..<500).contains(response.statusCode), response.statusCode != 429 else {
                throw SpotifyError.server(response.statusCode)
            }
            tokens = nil
            throw SpotifyError.needsLogin
        }
        try Task.checkCancellation()
        tokens = SpotifyTokens(access: reply.access_token, refresh: reply.refresh_token ?? old.refresh,
                               expiresAt: now().addingTimeInterval(reply.expires_in), authorizedAt: old.authorizedAt)
        return reply.access_token
    }

    nonisolated static func reason(_ data: Data) -> String? {
        struct Reply: Decodable {
            struct Detail: Decodable { let reason: String? }
            let error: Detail
        }
        return (try? JSONDecoder().decode(Reply.self, from: data))?.error.reason
    }

    /// O aparelho da resposta, se for um celular que aceita comandos.
    nonisolated static func phone(_ data: Data) -> String? {
        struct Reply: Decodable {
            struct Device: Decodable {
                let id: String?
                let type: String
                let is_restricted: Bool?
            }
            let device: Device?
        }
        guard let device = (try? JSONDecoder().decode(Reply.self, from: data))?.device,
              device.type.lowercased() == "smartphone", device.is_restricted != true else { return nil }
        return device.id
    }

    nonisolated static func parse(_ data: Data, at date: Date) throws -> NowPlaying? {
        struct Reply: Decodable {
            struct Named: Decodable { let name: String }
            struct Item: Decodable {
                let name: String
                let duration_ms: Int64
                let artists: [Named]?
                let show: Named?
            }
            let is_playing: Bool
            let progress_ms: Int64?
            let item: Item?
            let currently_playing_type: String?
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw SpotifyError.server(200) }
        guard let item = reply.item else {
            guard reply.is_playing else { return nil }
            let ad = reply.currently_playing_type == "ad"
            return NowPlaying(title: ad ? "Anúncio" : "Spotify", artist: "", isPlaying: true, observedAt: date)
        }
        let artists = item.artists?.map(\.name).filter { !$0.isEmpty }.joined(separator: ", ") ?? ""
        return NowPlaying(title: item.name, artist: artists.isEmpty ? item.show?.name ?? "" : artists,
                          durationMs: item.duration_ms, positionMs: reply.progress_ms ?? 0,
                          isPlaying: reply.is_playing, observedAt: date)
    }
}
