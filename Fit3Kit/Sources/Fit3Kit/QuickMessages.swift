// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
//
// Frases prontas da pulseira (serviço 18) e textos longos divididos em avisos curtos. O formato das
// frases segue o Fit3QuickMessagesCodec.kt de yuriyurin/Fit3-App (GPL-3.0-only).
import Foundation

public enum QuickMessages {
    public static let maxCount = 20
    public static let maxBytes = 120

    /// Troca a lista inteira de respostas prontas.
    public static func set(_ phrases: [String]) -> [UInt8] {
        let clean = self.clean(phrases)
        var out: [UInt8] = [0x00, 0, UInt8(clean.count)]
        for phrase in clean {
            let bytes = utf8Prefix(phrase, maxBytes: maxBytes)
            out += [1, UInt8(bytes.count)] + bytes
        }
        return out
    }

    /// Liga as respostas prontas nos avisos.
    public static func enable(_ on: Bool) -> [UInt8] { [0x02, 3, on ? 1 : 0] }

    /// Sem linhas vazias nem repetidas.
    public static func clean(_ phrases: [String]) -> [String] {
        var seen = Set<String>()
        return Array(phrases.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .prefix(maxCount))
    }
}

public enum WristText {
    /// A pulseira mostra até 100 bytes por aviso.
    public static let maxBytes = 100

    /// Divide um texto longo em avisos numerados, sem cortar palavras.
    public static func parts(_ text: String, limit: Int) -> [String] {
        let words = plain(text).split(whereSeparator: \.isWhitespace).map(String.init)
        let whole = words.joined(separator: " ")
        if whole.isEmpty { return [] }
        if whole.utf8.count <= maxBytes { return [whole] }

        let room = maxBytes - "9/9 ".utf8.count - "…".utf8.count
        var chunks: [String] = [""]
        for var word in words {
            while !word.isEmpty {
                let joined = chunks[chunks.count - 1].isEmpty ? word : chunks[chunks.count - 1] + " " + word
                if joined.utf8.count <= room {
                    chunks[chunks.count - 1] = joined
                    word = ""
                } else if chunks[chunks.count - 1].isEmpty {
                    // Uma palavra maior que o aviso, como um link.
                    let head = String(decoding: utf8Prefix(word, maxBytes: room), as: UTF8.self)
                    chunks[chunks.count - 1] = head
                    word = String(word.dropFirst(max(head.count, 1)))
                    if !word.isEmpty { chunks.append("") }
                } else {
                    chunks.append("")
                }
            }
        }
        let cut = chunks.count > limit
        let shown = chunks.prefix(limit)
        return shown.enumerated().map { index, chunk in
            let more = index < shown.count - 1 || cut
            return "\(index + 1)/\(shown.count) \(chunk)\(more ? "…" : "")"
        }
    }

    /// Tira as marcas de formatação, que na pulseira só ocupam espaço.
    static func plain(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: true).map { line in
            var line = line.trimmingCharacters(in: .whitespaces)
            while let first = line.first, first == "#" || first == ">" { line.removeFirst() }
            if line.hasPrefix("- ") || line.hasPrefix("* ") { line = "• " + line.dropFirst(2) }
            return line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        }.joined(separator: "\n")
    }
}
