// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import Combine
import Fit3Kit
import Foundation
import UIKit

/// Liga a tela de música da pulseira ao Spotify.
///
/// O iOS só deixa um app controlar o Apple Music; no Spotify, os comandos passam pela internet, pela
/// API oficial. Um toque no pulso acorda o app em segundo plano por alguns segundos, o bastante
/// para o comando ir e a pulseira receber a faixa nova.
@MainActor
final class MusicController: ObservableObject {
    static let shared = MusicController()

    @Published private(set) var nowPlaying: NowPlaying?
    @Published private(set) var isLoggedIn = false
    @Published private(set) var loginEndsAt: Date?
    /// O que impede a música agora, em uma frase, ou nil.
    @Published private(set) var problem: String?
    @Published private(set) var clientID: String

    private let session = MediaSession(appId: "com.spotify.music", appTitle: "Spotify", maxVolume: PhoneVolume.steps)
    private let band = BandManager.shared
    private let log = Logbook.shared
    private var player: SpotifyPlayer?

    private var commands = 0
    private var lastCommand: Task<Void, Never>?
    private var polling: Task<Void, Never>?
    private var bandScreenOpen = false
    private var lastTouch = Date.distantPast
    /// O Spotify está fechado em todo lugar: a mensagem fica até algo tocar.
    private var waitingForSpotify = false
    private var appOpen = false
    private var volumeWatch: NSKeyValueObservation?
    private let background = BackgroundTime()

    private init() {
        clientID = UserDefaults.standard.string(forKey: "spotify.clientID") ?? ""
        session.volume = { MainActor.assumeIsolated { (PhoneVolume.level, PhoneVolume.headset) } }
        session.send = { [band] in band.sendMedia($0) }
        session.onAction = { [weak self] action in MainActor.assumeIsolated { self?.act(action) } }
        session.onScreen = { [weak self] open in MainActor.assumeIsolated { self?.bandScreen(open: open) } }
        session.onVolume = { [weak self] command in
            MainActor.assumeIsolated {
                self?.background.extend()
                Task { if await PhoneVolume.apply(command) { self?.session.sendVolume() } }
            }
        }
        band.onMediaMessage = { [weak self] message in
            MainActor.assumeIsolated {
                self?.background.extend()
                self?.lastTouch = Date()
                if BandMedia.request(message) == .volumeInfo { KeepAlive.shared.wake() }
                self?.session.handle(message)
            }
        }
        band.onSessionReady = { [weak self] in
            MainActor.assumeIsolated {
                self?.background.extend()
                self?.session.connected()
                Task { await self?.refresh() }
            }
        }
        band.onSessionLost = { [weak self] in MainActor.assumeIsolated { self?.session.disconnected() } }
        // Volume mudado nos botões do iPhone: acerta o número na pulseira.
        volumeWatch = AVAudioSession.sharedInstance().observe(\.outputVolume) { [weak self] _, _ in
            Task { @MainActor [weak self] in if self?.bandScreenOpen == true { self?.session.sendVolume() } }
        }
        if !clientID.isEmpty { usePlayer(clientID: clientID, tokens: Keychain.spotify.load()) }
        if isLoggedIn { show(nil) }
    }

    private func usePlayer(clientID: String, tokens: SpotifyTokens?) {
        let network = URLSession(configuration: .ephemeral)
        let player = SpotifyPlayer(clientID: clientID, tokens: tokens) { request in
            let (data, response) = try await network.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            return (data, http)
        }
        player.phoneID = UserDefaults.standard.string(forKey: "spotify.phoneID")
        player.onPhone = { UserDefaults.standard.set($0, forKey: "spotify.phoneID") }
        player.onTokens = { [weak self] tokens in
            Keychain.spotify.save(tokens)
            self?.isLoggedIn = tokens != nil
            self?.loginEndsAt = tokens?.loginEndsAt
        }
        self.player = player
        isLoggedIn = tokens != nil
        loginEndsAt = tokens?.loginEndsAt
    }

    // MARK: Login

    /// `authenticate` abre a página do Spotify e devolve o endereço da volta.
    func logIn(clientID text: String, authenticate: (URL) async throws -> URL) async {
        guard let id = SpotifyLogin.cleanClientID(text) else {
            problem = "Confira o Client ID: são 32 letras e números"
            return
        }
        problem = nil
        clientID = id
        UserDefaults.standard.set(id, forKey: "spotify.clientID")
        usePlayer(clientID: id, tokens: nil)
        guard let player else { return }
        let verifier = SpotifyLogin.randomString()
        let state = SpotifyLogin.randomString(bytes: 16)
        // Fechar a página de login não é um erro.
        guard let callback = try? await authenticate(SpotifyLogin.authorizeURL(clientID: id, verifier: verifier, state: state))
        else { return }
        guard let code = SpotifyLogin.code(from: callback, state: state) else {
            problem = "O Spotify não liberou o acesso. Tente de novo"
            return
        }
        do {
            try await player.finishLogin(code: code, verifier: verifier)
            log.add("Spotify conectado")
            show(nil)
            await refresh()
            updatePolling()
        } catch {
            explain(error)
        }
    }

    func logOut() {
        player?.logOut()
        polling?.cancel()
        polling = nil
        problem = nil
        nowPlaying = nil
        session.update(nil)
    }

    // MARK: O que está tocando

    func appBecame(open: Bool) {
        appOpen = open
        updatePolling()
    }

    private func bandScreen(open: Bool) {
        bandScreenOpen = open
        updatePolling()
        if open { Task { await refresh() } }
    }

    /// Pergunta ao Spotify de tempos em tempos só enquanto alguém está olhando.
    private func updatePolling() {
        guard isLoggedIn, appOpen || bandScreenOpen else {
            polling?.cancel()
            polling = nil
            return
        }
        guard polling == nil else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                self?.stayAwakeForTheBand()
                await self?.refresh()
                try? await Task.sleep(nanoseconds: self?.bandScreenOpen == true ? 5_000_000_000 : 10_000_000_000)
            }
        }
    }

    /// Com a música aberta no pulso, segura o app acordado até 5 minutos depois do último toque. Sem isso
    /// o iOS o congela em meio minuto, e a faixa e os botões da pulseira ficam para trás.
    private func stayAwakeForTheBand() {
        guard bandScreenOpen, !appOpen, Date().timeIntervalSince(lastTouch) < 300 else { return }
        KeepAlive.shared.wake()
    }

    func refresh() async {
        guard let player, player.isLoggedIn else { return }
        let ticket = commands
        do {
            let state = try await player.current()
            // Um comando mandado enquanto a resposta vinha deixa esta leitura velha.
            guard ticket == commands, state != nil || !waitingForSpotify else { return }
            problem = nil
            waitingForSpotify = false
            show(state)
        } catch {
            guard ticket == commands else { return }
            explain(error)
        }
    }

    /// Sem nada ativo, a última faixa fica pausada na pulseira, para o botão de tocar continuar lá.
    private func show(_ state: NowPlaying?) {
        var shown = state ?? nowPlaying ?? NowPlaying(title: "Spotify", artist: "Toque para ouvir", isPlaying: false)
        if state == nil {
            shown.positionMs = shown.position(at: Date())
            shown.isPlaying = false
            shown.observedAt = Date()
        }
        nowPlaying = shown
        session.update(shown)
    }

    // MARK: Botões da pulseira e do app

    func act(_ action: BandMedia.RemoteAction) {
        guard let player, player.isLoggedIn else {
            session.update(NowPlaying(title: "Entre no Spotify", artist: "no app Meu Fit3", isPlaying: false))
            return
        }
        background.extend()
        commands += 1
        let ticket = commands
        let locked = !UIApplication.shared.isProtectedDataAvailable
        let started = Date()
        log.add("Música: \(action), iPhone \(locked ? "bloqueado" : "desbloqueado")")
        // Responde no pulso na hora. Se o comando falhar, volta ao que era.
        let before = nowPlaying
        if action == .playPause, var state = nowPlaying {
            state.positionMs = state.position(at: Date())
            state.observedAt = Date()
            state.isPlaying.toggle()
            nowPlaying = state
            session.update(state)
        }
        let previous = lastCommand
        lastCommand = Task {
            await previous?.value // na ordem em que foram tocados
            var waits: [UInt64] = [700_000_000, 1_500_000_000]
            do {
                try await player.perform(action)
                log.add("Spotify: feito em \(seconds(since: started))")
                problem = nil
                waitingForSpotify = false
            } catch {
                log.add("Spotify: falhou em \(seconds(since: started)), \(error)")
                guard ticket == commands else { return }
                // Pausado com o iPhone bloqueado, o Spotify dorme e some da internet. Quem o acorda é o iOS.
                let wantsMusic = action == .playPause ? before?.isPlaying != true : action != .stop
                if wantsMusic, error as? SpotifyError == .noDevice, await PlayShortcut.shared.run() {
                    log.add("Pedi ao app Atalhos para tocar")
                    waits = [3_000_000_000, 4_000_000_000]
                } else {
                    nowPlaying = before
                    session.update(before)
                    explain(error)
                    return
                }
            }
            // O Spotify leva um instante para trocar de faixa.
            Task { [waits] in
                for wait in waits {
                    try? await Task.sleep(nanoseconds: wait)
                    guard ticket == commands else { return }
                    await refresh()
                }
            }
        }
    }

    private func seconds(since start: Date) -> String { String(format: "%.1f s", Date().timeIntervalSince(start)) }

    /// Diz o problema no app e, quando a pessoa precisa agir, também na tela da pulseira.
    private func explain(_ error: Error) {
        let before = problem
        defer { if problem != before { log.add("Spotify: \(error)") } }
        waitingForSpotify = false
        var onBand: (String, String)?
        switch error as? SpotifyError {
        case .needsLogin?:
            problem = "O acesso ao Spotify venceu. Entre de novo"
            onBand = ("Entre no Spotify", "no app Meu Fit3")
            polling?.cancel()
            polling = nil
        case .premiumRequired?:
            problem = "O Spotify só aceita este controle em contas Premium"
            onBand = ("Spotify Premium", "necessário para controlar")
        case .noDevice?:
            waitingForSpotify = true
            problem = "Abra o Spotify no iPhone e toque uma música"
            onBand = ("Abra o Spotify", "no iPhone")
        case .restricted?:
            problem = "O Spotify não aceitou o comando nesta faixa"
        case .rateLimited(let until)?:
            problem = "O Spotify pediu uma pausa até \(until.formatted(date: .omitted, time: .shortened))"
        case .offline?:
            problem = "Sem internet no iPhone"
        case .server?, nil:
            problem = "O Spotify não respondeu. Tente daqui a pouco"
        }
        if let onBand { session.update(NowPlaying(title: onBand.0, artist: onBand.1, isPlaying: false)) }
    }

    #if DEBUG
    func showDemo(loggedIn: Bool) {
        clientID = loggedIn ? "0123456789abcdef0123456789abcdef" : ""
        isLoggedIn = loggedIn
        loginEndsAt = Date().addingTimeInterval(180 * 86400)
        nowPlaying = loggedIn ? NowPlaying(title: "Aquarela", artist: "Toquinho", durationMs: 252_000,
                                           positionMs: 74_000, isPlaying: true) : nil
    }
    #endif
}

/// Segura o app acordado por alguns segundos depois de um sinal da pulseira, para a rede terminar.
@MainActor
final class BackgroundTime {
    private var task = UIBackgroundTaskIdentifier.invalid
    private var end: DispatchWorkItem?

    func extend(seconds: TimeInterval = 20) {
        if task == .invalid {
            task = UIApplication.shared.beginBackgroundTask(withName: "Musica") { [weak self] in
                MainActor.assumeIsolated { self?.finish() }
            }
        }
        end?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.finish() } }
        end = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func finish() {
        end?.cancel()
        end = nil
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
