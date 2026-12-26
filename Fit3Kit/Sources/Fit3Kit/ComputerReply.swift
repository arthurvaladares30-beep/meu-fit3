// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
//
// A conversa com o programa do computador que envia mostradores: um pedido e respostas de uma linha.
import Foundation

public enum ComputerReply: Equatable {
    /// O computador já tem o arquivo, com este tamanho.
    case size(Int)
    case waiting
    case progress(Int)
    /// A pulseira recebeu o arquivo inteiro. Quem diz se instalou é ela.
    case delivered
    case failed(String)

    public static let service = "_meufit3._tcp"
    public static let port: UInt16 = 5398

    public static func request(_ number: Int) -> [UInt8] { Array("INSTALAR \(number)\n".utf8) }

    public init?(_ line: String) {
        let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
        let rest = parts.count > 1 ? parts[1] : ""
        switch parts.first {
        case "TAMANHO":
            guard let size = Int(rest), size > 0 else { return nil }
            self = .size(size)
        case "ESPERANDO": self = .waiting
        case "PROGRESSO":
            guard let percent = Int(rest), (0...100).contains(percent) else { return nil }
            self = .progress(percent)
        case "ENTREGUE": self = .delivered
        case "ERRO": self = .failed(rest.isEmpty ? "O computador não conseguiu enviar" : rest)
        default: return nil
        }
    }
}

/// Junta os pedaços que chegam da rede em linhas inteiras.
public struct LineReader {
    private var rest: [UInt8] = []

    public init() {}

    public mutating func add(_ bytes: [UInt8]) -> [String] {
        rest += bytes
        var lines: [String] = []
        while let end = rest.firstIndex(of: 10) {
            let line = String(decoding: rest[..<end], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            rest.removeSubrange(...end)
            if !line.isEmpty { lines.append(line) }
        }
        if rest.count > 4096 { rest.removeAll() }
        return lines
    }
}
