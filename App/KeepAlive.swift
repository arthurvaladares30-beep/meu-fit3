// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
// Adaptado de Lun0105/bringing_fit3_into_IOS (GPL-3.0).
import Foundation
import AVFoundation

/// Opcional: mantém o app acordado em segundo plano tocando silêncio, junto com qualquer outro som.
/// Sem isso o iOS só avisa das chamadas com o app aberto. Gasta um pouco de bateria.
final class KeepAlive {
    static let shared = KeepAlive()

    private var player: AVAudioPlayer?
    private var observing = false
    private var release: DispatchWorkItem?
    private var awakeUntil = Date.distantPast
    private var failedAt = Date.distantPast
    private let key = "keepAlive.enabled"

    var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set {
            UserDefaults.standard.set(newValue, forKey: key)
            newValue ? start() : stop()
        }
    }

    func startIfEnabled() { if enabled { start() } }

    /// Usa o som por alguns segundos, sem parar a música dos outros apps. O iPhone só conta o volume
    /// certo, e só deixa mudá-lo com a tela apagada, a um app com som ativo.
    /// Um pedido curto não encurta um mais longo: mexer no volume não corta o alarme de achar o iPhone.
    func wake(seconds: TimeInterval = 12) {
        awakeUntil = max(awakeUntil, Date().addingTimeInterval(seconds))
        release?.cancel()
        release = nil
        if player?.isPlaying != true {
            do { try playSilence() } catch {
                if Date().timeIntervalSince(failedAt) > 60 { Logbook.shared.add("Sem acesso ao som (\(error.localizedDescription))") }
                failedAt = Date()
            }
        }
        guard !enabled else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.enabled else { return }
            self.player?.stop()
            self.player = nil
            try? AVAudioSession.sharedInstance().setActive(false)
        }
        release = work
        DispatchQueue.main.asyncAfter(deadline: .now() + awakeUntil.timeIntervalSinceNow, execute: work)
    }

    private func start() {
        observeInterruptions()
        do {
            try playSilence()
            Logbook.shared.add("Segundo plano ligado")
        } catch {
            Logbook.shared.add("Segundo plano falhou: \(error.localizedDescription)")
        }
    }

    private func playSilence() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try session.setActive(true)
        if player == nil {
            let p = try AVAudioPlayer(data: Self.silentWav())
            p.numberOfLoops = -1
            p.volume = 0
            player = p
        }
        player?.play()
    }

    private func stop() {
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        Logbook.shared.add("Segundo plano desligado")
    }

    private func observeInterruptions() {
        guard !observing else { return }
        observing = true
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, self.enabled,
                  let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            // Uma chamada interrompeu o silêncio: volta em seguida.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.start() }
        }
        center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            self?.player = nil
            self?.startIfEnabled()
        }
    }

    /// Um segundo de silêncio em WAV (8 kHz, 16 bits, mono).
    private static func silentWav() -> Data {
        let sampleRate: UInt32 = 8000
        let dataSize = sampleRate * 2
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataSize)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1)
        u32(sampleRate); u32(sampleRate * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(dataSize)
        d.append(Data(count: Int(dataSize)))
        return d
    }
}
