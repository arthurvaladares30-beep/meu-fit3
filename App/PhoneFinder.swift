// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import Fit3Kit

/// Toca um alarme no iPhone quando a pulseira procura o celular, e faz a pulseira tocar quando é ela que sumiu.
@MainActor
final class PhoneFinder: ObservableObject {
    static let shared = PhoneFinder()

    @Published private(set) var ringing = false
    @Published private(set) var callingBand = false
    private let band = BandManager.shared
    private var player: AVAudioPlayer?
    private var attempt = 0
    private var bandAttempt = 0

    func start() {
        band.listeners[SapService.findPhone] = { message in
            MainActor.assumeIsolated { PhoneFinder.shared.handle(message) }
        }
    }

    private func handle(_ message: [UInt8]) {
        if FindBand.isStopped(message) { callingBand = false }
        guard let request = FindPhone.request(message) else { return }
        switch request {
        case .start:
            band.send(to: SapService.findPhone, FindPhone.reply(to: .start, ok: ring()))
        case .stop:
            silence()
            band.send(to: SapService.findPhone, FindPhone.reply(to: .stop, ok: true))
        }
    }

    /// A pessoa tocou em "Achei" no iPhone.
    func found() {
        silence()
        band.send(to: SapService.findPhone, FindPhone.found)
    }

    private func ring() -> Bool {
        // Liga o som mesmo com o app em segundo plano e com a chave de silencioso ativada.
        KeepAlive.shared.wake(seconds: 65)
        if player == nil {
            player = try? AVAudioPlayer(data: Self.beeps())
            player?.numberOfLoops = -1
        }
        guard player?.play() == true else { return false }
        ringing = true
        attempt += 1
        let current = attempt
        Task {
            try? await Task.sleep(for: .seconds(60))
            if attempt == current, ringing { found() }
        }
        return true
    }

    private func silence() {
        player?.stop()
        player = nil
        ringing = false
    }

    func callBand() {
        guard !callingBand, band.isReady else { return }
        callingBand = true
        band.send(to: SapService.findPhone, FindBand.start)
        bandAttempt += 1
        let current = bandAttempt
        Task {
            try? await Task.sleep(for: .seconds(FindBand.seconds))
            if bandAttempt == current { callingBand = false }
        }
    }

    func stopCallingBand() {
        guard callingBand else { return }
        callingBand = false
        band.send(to: SapService.findPhone, FindBand.stop)
    }

    /// Meio segundo em WAV: um bipe e um silêncio.
    private static func beeps() -> Data {
        let rate = 22_050
        let count = rate / 2
        var d = Data()
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + count * 2)
        d.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(1)
        u32(rate); u32(rate * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(count * 2)
        for i in 0..<count {
            let phase = 2 * Double.pi * 2000 * Double(i) / Double(rate)
            let sample = i < count / 2 ? Int16(sin(phase) * 30_000) : 0
            withUnsafeBytes(of: sample.littleEndian) { d.append(contentsOf: $0) }
        }
        return d
    }
}
