// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
//
// O catálogo de mostradores da Samsung, lido do mesmo acervo público que o site Tique usa. Nada da
// Samsung vem dentro do app: a lista e as imagens chegam pela internet.
import Foundation

public struct CatalogFace: Equatable, Hashable, Identifiable {
    public let number: Int
    public let name: String

    public init(number: Int, name: String) {
        self.number = number
        self.name = name
    }

    public var id: Int { number }
    /// O nome que a pulseira dá ao arquivo.
    public var fileName: String { String(format: "SM-R390_%05d_256x402.bin", number) }
    public var fileURL: URL { FaceCatalog.base.appendingPathComponent(fileName) }
}

public enum FaceCatalog {
    static let base = URL(string: "https://pedrodesanti.github.io/fit3-archive/stock")!
    public static var listURL: URL { base.appendingPathComponent("catalogue.json") }

    public static func parse(_ data: Data) throws -> [CatalogFace] {
        struct Item: Decodable {
            let id: String
            let name: String
        }
        return try JSONDecoder().decode([Item].self, from: data)
            .compactMap { item in Int(item.id).map { CatalogFace(number: $0, name: item.name) } }
            .sorted { $0.number < $1.number }
    }

    /// Procura por nome ou número, sem ligar para maiúsculas e acentos.
    public static func search(_ faces: [CatalogFace], _ text: String) -> [CatalogFace] {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return faces }
        return faces.filter {
            $0.name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil || String($0.number) == query
        }
    }
}

/// Imagem pequena que vem dentro do arquivo de um mostrador, já em RGBA.
public struct FacePicture: Equatable {
    public let width: Int
    public let height: Int
    public let rgba: [UInt8]
}

public enum FaceFile {
    /// O começo do arquivo: 32 bytes de cabeçalho e o índice, com 74 bytes por item.
    public static let headBytes = 4096
    private static let entryBytes = 74
    private static let pictureHeader = 12

    /// Onde está a imagem de prévia, a partir do começo do arquivo.
    public static func pictureRange(head: [UInt8]) -> Range<Int>? {
        var at = 32
        while at + entryBytes <= head.count {
            let path = String(decoding: head[at..<at + 64].prefix { $0 != 0 }, as: UTF8.self)
            if path.hasSuffix("/preview.bin") {
                let start = int32(head, at + 64)
                let size = int32(head, at + 68)
                return size > pictureHeader && size < 2_000_000 ? start..<start + size : nil
            }
            at += entryBytes
        }
        return nil
    }

    /// Largura, altura, formato 0x82 (RGB565) e os pontos. Um arquivo com vários estilos traz várias
    /// imagens em seguida; vale a primeira.
    public static func picture(_ bytes: [UInt8]) -> FacePicture? {
        guard bytes.count > pictureHeader else { return nil }
        let width = int16(bytes, 0)
        let height = int16(bytes, 2)
        guard int16(bytes, 4) == 0x82, (1...512).contains(width), (1...512).contains(height),
              bytes.count >= pictureHeader + width * height * 2 else { return nil }
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        for i in 0..<width * height {
            let value = int16(bytes, pictureHeader + i * 2)
            let red = value >> 11, green = (value >> 5) & 63, blue = value & 31
            rgba[i * 4] = UInt8(red << 3 | red >> 2)
            rgba[i * 4 + 1] = UInt8(green << 2 | green >> 4)
            rgba[i * 4 + 2] = UInt8(blue << 3 | blue >> 2)
        }
        return FacePicture(width: width, height: height, rgba: rgba)
    }

    private static func int16(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
    private static func int32(_ b: [UInt8], _ i: Int) -> Int { int16(b, i) | int16(b, i + 2) << 16 }
}

/// Colocar um mostrador novo. O iPhone combina tudo com a pulseira (serviços 6 e 30), mas o arquivo só
/// entra por Bluetooth clássico, que o iOS não abre para apps: quem envia é um computador por perto.
public enum FaceTransfer {
    public enum Reply: Equatable {
        case offered(ok: Bool, reason: Int)
        case opened(ok: Bool)
        case closed
    }

    public static func install(_ number: Int, style: UInt8 = 0) -> [UInt8] { [0x04, 0x04, UInt8(truncatingIfNeeded: number), 0x1d, style] }

    /// A pulseira responde duas vezes: ao aceitar o pedido e depois de instalar. 1 = certo.
    public static func installStatus(_ m: [UInt8]) -> Int? {
        m.count >= 7 && m[0] == 0x44 && m[1] == 0x16 ? Int(m[2]) : nil
    }

    public static func offer(name: String, size: Int) -> [UInt8] {
        let text = Array(name.utf8)
        let length = UInt32(truncatingIfNeeded: size)
        var message: [UInt8] = [0x01, 0x03, 6, 0x04, UInt8(truncatingIfNeeded: text.count)]
        message += text
        message.append(0x05)
        for shift in [0, 8, 16, 24] as [UInt32] { message.append(UInt8(truncatingIfNeeded: length >> shift)) }
        return message
    }

    public static let open: [UInt8] = [0x02]
    public static let close: [UInt8] = [0x03]

    public static func reply(_ m: [UInt8]) -> Reply? {
        guard let first = m.first, first & 0x40 != 0 else { return nil }
        let ok = m.count >= 3 && m[1] == 1 && m[2] != 0
        switch first & 0x3f {
        case 1: return .offered(ok: ok, reason: m.count >= 5 && m[3] == 2 ? Int(m[4]) : 0)
        case 2: return .opened(ok: ok)
        case 3: return .closed
        default: return nil
        }
    }
}
