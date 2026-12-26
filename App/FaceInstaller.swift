// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import Fit3Kit
import UIKit

/// Combina com a pulseira a chegada de um mostrador novo. O arquivo em si vem de um computador por
/// perto, por Bluetooth clássico. Qualquer falha fecha a recepção na pulseira e não muda a tela dela.
@MainActor
final class FaceInstaller: ObservableObject {
    static let shared = FaceInstaller()

    enum Step: Equatable {
        case idle, preparing, waitingForComputer, done
        case failed(String)
    }

    @Published private(set) var step: Step = .idle
    @Published private(set) var face: CatalogFace?

    var isBusy: Bool { step == .preparing || step == .waitingForComputer }

    private enum Stage { case none, install, offer, open, transfer }
    private var stage: Stage = .none
    private var size = 0
    private var timer: Task<Void, Never>?
    private let band = BandManager.shared
    private let log = Logbook.shared

    func start() {
        band.listeners[SapService.files] = { message in
            MainActor.assumeIsolated { FaceInstaller.shared.handleFile(message) }
        }
    }

    func install(_ new: CatalogFace) {
        guard !isBusy, band.isReady else { return }
        face = new
        step = .preparing
        UIApplication.shared.isIdleTimerDisabled = true
        log.add("Mostrador \(new.number): pedindo para instalar")
        Task {
            do { size = try await FaceStore.shared.size(new) } catch { return fail("Não deu para falar com o catálogo. Confira a internet") }
            guard step == .preparing else { return }
            advance(.install, wait: 30)
            band.send(to: SapService.watchface, FaceTransfer.install(new.number))
        }
    }

    func cancel() {
        guard isBusy else { return }
        finish(.idle)
    }

    /// Serviço 6: a primeira resposta aceita o pedido, a segunda diz se instalou.
    func handleInstall(status: Int) {
        log.add("Mostrador: resposta \(status)")
        switch stage {
        case .install:
            guard status == 1, let face else { return fail(Self.reason(status)) }
            advance(.offer, wait: 30)
            band.send(to: SapService.files, FaceTransfer.offer(name: face.fileName, size: size))
        case .transfer:
            if status == 1 { finish(.done) } else { fail(Self.reason(status)) }
        default: break
        }
    }

    /// Serviço 30: a pulseira tem espaço, e depois abre a recepção.
    private func handleFile(_ message: [UInt8]) {
        switch (stage, FaceTransfer.reply(message)) {
        case (.offer, .offered(let ok, let reason)?):
            guard ok else { return fail(reason == 1 ? "Carregue a pulseira antes" : reason == 2 ? "A pulseira está sem espaço. Apague um mostrador nela" : "A pulseira recusou o arquivo (\(reason))") }
            advance(.open, wait: 30)
            band.send(to: SapService.files, FaceTransfer.open)
        case (.open, .opened(let ok)?):
            guard ok else { return fail("A pulseira não abriu a recepção") }
            step = .waitingForComputer
            advance(.transfer, wait: 300)
        default: break
        }
    }

    private func advance(_ next: Stage, wait seconds: Double) {
        stage = next
        timer?.cancel()
        timer = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            fail(next == .transfer ? "O computador não enviou o arquivo em 5 minutos" : "A pulseira parou de responder")
        }
    }

    private func fail(_ reason: String) {
        log.add("Mostrador: \(reason)")
        finish(.failed(reason))
    }

    private func finish(_ result: Step) {
        timer?.cancel()
        timer = nil
        if stage == .open || stage == .transfer { band.send(to: SapService.files, FaceTransfer.close) }
        stage = .none
        step = result
        UIApplication.shared.isIdleTimerDisabled = false
        FaceControl.shared.load()
    }

    private static func reason(_ status: Int) -> String {
        switch status {
        case 2: return "Carregue a pulseira antes"
        case 4: return "A pulseira não reconheceu o arquivo"
        case 5: return "A pulseira está cheia. Apague um mostrador nela"
        default: return "A pulseira recusou (\(status))"
        }
    }
}
