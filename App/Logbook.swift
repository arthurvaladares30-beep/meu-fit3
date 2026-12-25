// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import Combine
import Foundation

/// Registro técnico, só na memória do iPhone. Serve para descobrir o que deu errado.
final class Logbook: ObservableObject {
    static let shared = Logbook()

    @Published private(set) var lines: [String] = []

    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    func add(_ message: String) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.add(message) }
            return
        }
        lines.append("\(formatter.string(from: Date())) \(message)")
        if lines.count > 2000 { lines.removeFirst(lines.count - 2000) }
    }

    func clear() { lines.removeAll() }

    var text: String { lines.joined(separator: "\n") }
}
