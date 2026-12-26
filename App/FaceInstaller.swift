// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import Fit3Kit
import UIKit

/// Instala um mostrador novo: pede o arquivo ao computador, pelo Wi-Fi, e combina a chegada com a
/// pulseira. Quem envia é o computador, por Bluetooth clássico. Qualquer falha fecha a recepção.
@MainActor
final class FaceInstaller: ObservableObject {
    static let shared = FaceInstaller()

    enum Step: Equatable {
        case idle, findingComputer, preparing, waitingForComputer, sending(Int), done
        case failed(String)
    }

    @Published private(set) var step: Step = .idle
    @Published private(set) var face: CatalogFace?

    /// A busca não achou o computador: a tela oferece digitar o endereço dele.
    @Published private(set) var computerMissing = false

    var isBusy: Bool {
        switch step {
        case .findingComputer, .preparing, .waitingForComputer, .sending: return true
        case .idle, .done, .failed: return false
        }
    }

    private enum Stage { case none, computer, install, offer, open, transfer }
    private var stage: Stage = .none
    private var size = 0
    private var delivered = false
    private var timer: Task<Void, Never>?
    private let computer = ComputerLink()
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
        step = .findingComputer
        delivered = false
        UIApplication.shared.isIdleTimerDisabled = true
        log.add("Mostrador \(new.number): procurando o computador")
        advance(.computer, wait: 90)
        computer.ask(new.number) { [weak self] in self?.handleComputer($0) }
    }

    private func handleComputer(_ event: ComputerLink.Event) {
        switch event {
        case .reply(.size(let bytes)):
            guard stage == .computer, let face else { return }
            log.add("Mostrador \(face.number): o computador tem o arquivo, pedindo para instalar")
            computerMissing = false
            size = bytes
            step = .preparing
            advance(.install, wait: 30)
            band.send(to: SapService.watchface, FaceTransfer.install(face.number))
        case .reply(.waiting): break
        case .reply(.progress(let percent)): if stage == .transfer { step = .sending(percent) }
        case .reply(.delivered):
            delivered = true
            log.add("Mostrador: o computador entregou o arquivo")
            if stage == .transfer { advance(.transfer, wait: 60) }
        case .reply(.failed(let reason)): fail(reason)
        case .closed: if !delivered { fail("O computador parou de responder. Tente de novo") }
        case .notFound:
            computerMissing = true
            fail("Não achei o computador. Abra o programa Meu Fit3 nele, no mesmo Wi-Fi do iPhone")
        case .denied: fail("Libere em Ajustes > Apps > Meu Fit3 > Rede Local")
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
            switch next {
            case .computer: fail("O computador demorou demais para baixar o mostrador")
            case .transfer: fail(delivered ? "A pulseira recebeu o arquivo, mas não disse se instalou. Veja nela" : "O computador não enviou o arquivo em 5 minutos")
            default: fail("A pulseira parou de responder")
            }
        }
    }

    private func fail(_ reason: String) {
        log.add("Mostrador: \(reason)")
        finish(.failed(reason))
    }

    private func finish(_ result: Step) {
        timer?.cancel()
        timer = nil
        computer.stop()
        if stage == .open || stage == .transfer { band.send(to: SapService.files, FaceTransfer.close) }
        stage = .none
        step = result
        UIApplication.shared.isIdleTimerDisabled = false
        FaceControl.shared.load()
    }

    #if DEBUG
    func showDemo(_ example: CatalogFace) {
        face = example
        step = .sending(41)
    }
    #endif

    private static func reason(_ status: Int) -> String {
        switch status {
        case 2: return "Carregue a pulseira antes"
        case 4: return "A pulseira não reconheceu o arquivo"
        case 5: return "A pulseira está cheia. Apague um mostrador nela"
        default: return "A pulseira recusou (\(status))"
        }
    }
}
