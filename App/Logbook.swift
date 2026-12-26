// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import Combine
import Foundation

/// Registro técnico, só na memória do iPhone. Serve para descobrir o que deu errado. As últimas quedas
/// e voltas da conexão, sem nenhum conteúdo de mensagem, ficam guardadas mesmo se o app fechar.
final class Logbook: ObservableObject {
    static let shared = Logbook()

    @Published private(set) var lines: [String] = []

    private static let keptKey = "log.connections"
    private var earlier = UserDefaults.standard.stringArray(forKey: Logbook.keptKey) ?? []
    private var kept = UserDefaults.standard.stringArray(forKey: Logbook.keptKey) ?? []

    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    func add(_ message: String, keep: Bool = false) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.add(message, keep: keep) }
            return
        }
        if keep {
            kept = (kept + ["\(Date().formatted(date: .numeric, time: .standard)) \(message)"]).suffix(200)
            UserDefaults.standard.set(kept, forKey: Self.keptKey)
        }
        lines.append("\(formatter.string(from: Date())) \(message)")
        if lines.count > 2000 { lines.removeFirst(lines.count - 2000) }
    }

    func clear() {
        lines.removeAll()
        earlier.removeAll()
        kept.removeAll()
        UserDefaults.standard.removeObject(forKey: Self.keptKey)
    }

    var text: String {
        let before = earlier.isEmpty ? [] : ["Conexões antes desta abertura:"] + earlier + ["", "Desta abertura:"]
        return (before + lines).joined(separator: "\n")
    }
}
