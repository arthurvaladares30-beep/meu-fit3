// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
// Adaptado de yuriyurin/Fit3-App e GokulArumugam/Fit3Bridge (GPL-3.0).
//
// Mostradores (serviço 6). Pelo iPhone só dá para escolher entre os que já estão na pulseira.
import Foundation

public struct BandFace: Equatable, Identifiable {
    public let number: Int
    public let wireId: UInt8
    public let style: UInt8
    public let isCurrent: Bool

    public init(number: Int, wireId: UInt8, style: UInt8, isCurrent: Bool) {
        self.number = number
        self.wireId = wireId
        self.style = style
        self.isCurrent = isCurrent
    }

    public var id: String { "\(number)-\(style)" }
    /// Os de número acima de 255 a pulseira mostra, mas não aceita por este comando.
    public var isSelectable: Bool { (1...255).contains(number) && style <= 9 }
}

public enum BandFaces {
    public static let listRequest: [UInt8] = [0x00]

    public static func select(_ face: BandFace) -> [UInt8] { [0x03, 0x04, face.wireId, 0x1d, face.style] }

    /// Resposta a `select`: `43 04 <id> 1d <estilo>`.
    public static func isSelectionReply(_ m: [UInt8]) -> Bool { m.count == 5 && m[0] == 0x43 && m[1] == 4 && m[3] == 0x1d }

    /// Resposta a `listRequest`. Qualquer campo estranho invalida a lista inteira.
    public static func parseList(_ m: [UInt8]) -> [BandFace]? {
        guard m.count >= 9, m[0] == 0xc0, m[1] == 0, m[3] == 1, m[5] == 2, m[7] == 3,
              m[6] == m[8], m[8] <= m[4] else { return nil }
        var offset = 9
        var faces: [BandFace] = []
        for _ in 0..<Int(m[8]) {
            guard let face = parseEntry(m, &offset) else { return nil }
            faces.append(face)
        }
        return offset == m.count ? faces : nil
    }

    private static func parseEntry(_ m: [UInt8], _ offset: inout Int) -> BandFace? {
        guard offset + 2 <= m.count, m[offset] == 24 else { return nil }
        let fields = Int(m[offset + 1])
        offset += 2
        var wireId: UInt8?
        var style: UInt8?
        var name = ""
        var isCurrent = false
        for _ in 0..<fields {
            guard offset + 2 <= m.count else { return nil }
            let field = m[offset]
            let value = m[offset + 1]
            offset += 2
            switch field {
            case 5, 6, 7, 17, 19:
                let end = offset + Int(value)
                guard end <= m.count else { return nil }
                if field == 6 { name = String(decoding: m[offset..<end].filter { $0 != 0 }, as: UTF8.self) }
                offset = end
            case 4: wireId = value
            case 8, 29: style = value
            case 11: isCurrent = value == 1
            case 9...16, 18, 30: break
            default: return nil
            }
        }
        guard let wireId, let style else { return nil }
        // O nome traz o número completo; o campo 4, só os 8 bits de baixo.
        let named = name.hasPrefix("wf_name-") ? Int(name.dropFirst(8)) : nil
        return BandFace(number: named ?? Int(wireId), wireId: wireId, style: style, isCurrent: isCurrent)
    }
}

/// Achar o celular e achar a pulseira (serviço 2).
public enum FindPhone {
    public enum Request { case start, stop }

    public static func request(_ m: [UInt8]) -> Request? {
        switch m.first {
        case 0x00: return .start
        case 0x01: return .stop
        default: return nil
        }
    }

    public static func reply(to request: Request, ok: Bool) -> [UInt8] {
        [request == .start ? 0x40 : 0x41, 0, ok ? 0 : 1, 3, 0, 0, 0, 0]
    }

    /// A pessoa achou o celular e parou o som por ele.
    public static let found: [UInt8] = [0x42, 0, 0]
}

/// O iPhone faz a pulseira tocar. Ela para sozinha depois de `seconds`.
public enum FindBand {
    public static let seconds = 180
    public static let start: [UInt8] = [0x03, 1, UInt8(seconds), 2, 0]
    public static let stop: [UInt8] = [0x04, 3, 0]

    /// A pessoa parou o toque na pulseira, ou ela confirmou o nosso `stop`.
    public static func isStopped(_ m: [UInt8]) -> Bool { m.first.map { $0 & 0x3f == 4 } ?? false }
}
