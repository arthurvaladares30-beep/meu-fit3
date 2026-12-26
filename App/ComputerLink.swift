// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import Fit3Kit
import Foundation
import Network

/// Acha no Wi-Fi de casa o programa do computador e pede que ele envie um mostrador para a pulseira.
@MainActor
final class ComputerLink {
    enum Event: Equatable {
        case reply(ComputerReply), closed, notFound
        /// O iOS não deixou o app procurar na rede.
        case denied
    }

    /// O endereço digitado pela pessoa, para redes em que a busca não funciona.
    static var address: String {
        get { UserDefaults.standard.string(forKey: "computer.address") ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespaces), forKey: "computer.address") }
    }

    private var browser: NWBrowser?
    private var tries: [NWEndpoint: NWConnection] = [:]
    private var active: NWConnection?
    private var lines = LineReader()
    private var timer: Task<Void, Never>?
    private var denied = false
    private var onEvent: ((Event) -> Void)?

    func ask(_ number: Int, onEvent: @escaping (Event) -> Void) {
        stop()
        self.onEvent = onEvent
        if !Self.address.isEmpty, let port = NWEndpoint.Port(rawValue: ComputerReply.port) {
            open(.hostPort(host: NWEndpoint.Host(Self.address), port: port), number)
        }
        let browser = NWBrowser(for: .bonjour(type: ComputerReply.service, domain: nil), using: Self.wifi)
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                // -65570: a permissão de Rede Local foi negada, ou ainda está sendo perguntada.
                if case .waiting(.dns(let code)) = state { self?.denied = code == -65570 }
                if case .ready = state { self?.denied = false }
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { results.forEach { self?.open($0.endpoint, number) } }
        }
        browser.start(queue: .main)
        self.browser = browser
        // Folga para a pessoa responder à pergunta do iOS na primeira vez.
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled, let self else { return }
            self.finish(self.denied ? .denied : .notFound)
        }
    }

    func stop() {
        onEvent = nil
        timer?.cancel()
        timer = nil
        browser?.cancel()
        browser = nil
        active?.cancel()
        active = nil
        tries.values.forEach { $0.cancel() }
        tries.removeAll()
        lines = LineReader()
        denied = false
    }

    /// Sem a rede do celular: o computador está sempre no Wi-Fi.
    private static var wifi: NWParameters {
        let parameters = NWParameters.tcp
        parameters.prohibitedInterfaceTypes = [.cellular]
        return parameters
    }

    private func open(_ endpoint: NWEndpoint, _ number: Int) {
        guard active == nil, tries[endpoint] == nil else { return }
        let link = NWConnection(to: endpoint, using: Self.wifi)
        tries[endpoint] = link
        link.stateUpdateHandler = { [weak self, weak link] state in
            MainActor.assumeIsolated {
                guard let self, let link else { return }
                switch state {
                case .ready: self.use(link, number)
                case .failed: if self.active === link { self.finish(.closed) }
                default: break
                }
            }
        }
        link.start(queue: .main)
    }

    /// Vale a primeira conexão que abrir.
    private func use(_ link: NWConnection, _ number: Int) {
        guard active == nil else { return }
        active = link
        timer?.cancel()
        browser?.cancel()
        browser = nil
        tries.values.filter { $0 !== link }.forEach { $0.cancel() }
        tries.removeAll()
        link.send(content: Data(ComputerReply.request(number)), completion: .contentProcessed { _ in })
        read(link)
    }

    private func read(_ link: NWConnection) {
        link.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, ended, error in
            MainActor.assumeIsolated {
                guard let self, self.active === link else { return }
                for line in self.lines.add(data.map { [UInt8]($0) } ?? []) {
                    if let reply = ComputerReply(line) { self.onEvent?(.reply(reply)) }
                }
                guard self.active === link else { return }
                if ended || error != nil { self.finish(.closed) } else { self.read(link) }
            }
        }
    }

    private func finish(_ event: Event) {
        let report = onEvent
        stop()
        report?(event)
    }
}
