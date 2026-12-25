// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// O que está tocando, visto num instante.
public struct NowPlaying: Equatable {
    public var title: String
    public var artist: String
    public var durationMs: Int64
    public var positionMs: Int64
    public var isPlaying: Bool
    public var observedAt: Date

    public init(title: String, artist: String, durationMs: Int64 = 0, positionMs: Int64 = 0,
                isPlaying: Bool, observedAt: Date = Date()) {
        self.title = title
        self.artist = artist
        self.durationMs = max(0, durationMs)
        self.positionMs = max(0, positionMs)
        self.isPlaying = isPlaying
        self.observedAt = observedAt
    }

    /// A posição agora: enquanto toca, ela anda sozinha desde a última leitura.
    public func position(at date: Date) -> Int64 {
        guard isPlaying else { return positionMs }
        let elapsed = Int64(max(0, date.timeIntervalSince(observedAt)) * 1000)
        return durationMs > 0 ? min(durationMs, positionMs + elapsed) : positionMs + elapsed
    }
}

/// A conversa de música com a pulseira. Só sabe do protocolo: quem toca a música fica do lado de fora.
///
/// Regras do app oficial da Samsung (como em yuriyurin/Fit3-App): o player é anunciado uma vez,
/// antes da faixa, e nada é reenviado sem mudança. Reenviar tudo a cada troca de tela reinicia o
/// player da pulseira e pode deixar a faixa antiga na tela.
public final class MediaSession {
    public let appId: String
    public let appTitle: String
    public let maxVolume: Int

    public var send: ([UInt8]) -> Void = { _ in }
    public var onAction: (BandMedia.RemoteAction) -> Void = { _ in }
    public var onVolume: (BandMedia.Volume) -> Void = { _ in }
    /// A tela de música abriu (true) ou fechou (false) na pulseira.
    public var onScreen: (Bool) -> Void = { _ in }
    public var volume: () -> (level: Int, headset: Bool) = { (0, false) }

    /// nil = nenhum player: a tela de música da pulseira fica vazia.
    public private(set) var nowPlaying: NowPlaying?
    public private(set) var screenVisible = false

    private let now: () -> Date
    private var linked = false
    private var announcedApp: String?
    private var sentTrack: String?
    private var sentPlayback: BandMedia.Playback?

    public init(appId: String, appTitle: String, maxVolume: Int = 16, now: @escaping () -> Date = Date.init) {
        self.appId = appId
        self.appTitle = appTitle
        self.maxVolume = maxVolume
        self.now = now
    }

    private var activeAppId: String { nowPlaying == nil ? "" : appId }

    private var playback: BandMedia.Playback {
        guard let nowPlaying else { return .stopped }
        return nowPlaying.isPlaying ? .playing : .paused
    }

    // MARK: Conexão

    public func connected() {
        linked = true
        forgetSent()
        sync()
    }

    public func disconnected() {
        linked = false
        forgetSent()
        if screenVisible {
            screenVisible = false
            onScreen(false)
        }
    }

    private func forgetSent() {
        announcedApp = nil
        sentTrack = nil
        sentPlayback = nil
    }

    // MARK: Do player para a pulseira

    public func update(_ state: NowPlaying?) {
        let before = nowPlaying
        nowPlaying = state
        sync()
        // Mesma faixa, mas avançada ou voltada no celular: acerta a barra de progresso.
        if linked, let before, let state, track(of: before) == track(of: state), before.isPlaying == state.isPlaying {
            let drift = state.position(at: now()) - before.position(at: now())
            if abs(drift) > 3000 { sendPlayback() }
        }
    }

    private func track(of state: NowPlaying?) -> String {
        guard let state else { return "" }
        return "\(state.title)|\(state.artist)|\(state.durationMs)"
    }

    private func sync() {
        guard linked else { return }
        if announcedApp != activeAppId {
            announcedApp = activeAppId
            send(BandMedia.appCount(appId: activeAppId))
        }
        if sentTrack != track(of: nowPlaying) {
            sendMetadata()
            sendPlayback()
        } else if sentPlayback != playback {
            sendPlayback()
        }
    }

    private func sendMetadata() {
        sentTrack = track(of: nowPlaying)
        send(BandMedia.metadata(title: nowPlaying?.title ?? "", artist: nowPlaying?.artist ?? "",
                                durationMs: nowPlaying?.durationMs ?? 0, appId: activeAppId))
    }

    private func sendPlayback() {
        sentPlayback = playback
        send(BandMedia.playbackState(playback, positionMs: nowPlaying?.position(at: now()) ?? 0, appId: activeAppId))
    }

    public func sendVolume() {
        guard linked else { return }
        let v = volume()
        send(BandMedia.volumeInfo(v.level, headset: v.headset))
    }

    // MARK: Da pulseira para o player

    public func handle(_ message: [UInt8]) {
        if let remote = BandMedia.parseRemote(message) {
            // Um toque manda "solto" e "pressionado": agir nos dois pularia duas faixas.
            if remote.pressed { onAction(remote.action) }
            return
        }
        if let command = BandMedia.parseVolume(message) {
            onVolume(command)
            return
        }
        switch BandMedia.request(message) {
        case .mediaChanged?:
            let state = BandMedia.screenState(message) ?? 1
            send(BandMedia.mediaChanged(screenState: state))
            sync()
            let visible = state != 0
            if visible || screenVisible != visible {
                screenVisible = visible
                onScreen(visible)
            }
        case .metadata?:
            if announcedApp != activeAppId { sync() } else { sendMetadata() }
        case .playbackState?:
            sendPlayback()
        case .capability?:
            send(BandMedia.capability(maxVolume: maxVolume, warningVolume: max(1, maxVolume * 2 / 3)))
        case .volumeInfo?:
            sendVolume()
        case .appInfo?:
            if let id = BandMedia.requestedAppId(message), !id.isEmpty, id == activeAppId {
                send(BandMedia.appInfo(appId: id, title: appTitle))
            }
        case .queue?:
            if let id = BandMedia.requestedAppId(message), !id.isEmpty, id == activeAppId {
                send(BandMedia.emptyQueue(appId: id, title: appTitle))
            }
        default:
            break
        }
    }
}
