import XCTest
@testable import Fit3Kit

final class QuickMessagesTests: XCTestCase {
    func testListaDeFrases() {
        XCTAssertEqual(QuickMessages.set(["Oi", " Oi ", "", "Não"]), [0, 0, 2, 1, 2, 0x4f, 0x69, 1, 4, 0x4e, 0xc3, 0xa3, 0x6f])
        XCTAssertEqual(QuickMessages.set(Array(1...30).map(String.init))[2], 20)
        XCTAssertEqual(QuickMessages.enable(true), [2, 3, 1])
    }

    func testFraseLongaCabeEmUmByteDeTamanho() {
        let packet = QuickMessages.set([String(repeating: "ã", count: 200)])
        XCTAssertEqual(packet[4], 120)
        XCTAssertEqual(packet.count, 5 + 120)
    }

    func testAvisoComResposta() {
        func packet(_ canReply: Bool) -> [UInt8] {
            NotificationCodec.newNotification(sequence: 7, title: "Claude", text: "Oi", appName: "Claude", packageName: "a.b",
                                              when: Date(timeIntervalSince1970: 0), appId: 300, category: "msg", canReply: canReply)
        }
        let without = packet(false), with = packet(true)
        XCTAssertEqual(with.count, without.count + 2)
        XCTAssertEqual(with[1], without[1] + 1)
        // O pedido de resposta vem logo depois da categoria: 12, 3, "msg", 13, 1.
        let category: [UInt8] = [12, 3, 0x6d, 0x73, 0x67, 13, 1]
        XCTAssertTrue((0...(with.count - category.count)).contains { Array(with[$0..<($0 + category.count)]) == category })
    }

    func testRespostaDoPulso() {
        let text = Array("Resumo do meu dia".utf8)
        let reply: [UInt8] = [0x8a, 2, 1, 10, 5, 0, 0, 10, UInt8(text.count)] + text
        XCTAssertEqual(NotificationCodec.parseBandCommand(reply), .reply(sequence: 0x050a, text: "Resumo do meu dia"))
        let fixed: [UInt8] = [0x0a, 1, 9, 0, 0, 0, 6, 2, 0x33, 0x30, 10, 3] + Array("Sim".utf8)
        XCTAssertEqual(NotificationCodec.parseBandCommand(fixed), .reply(sequence: 9, text: "Sim"))
    }

    func testRespostaIncompletaNaoVale() {
        XCTAssertNil(NotificationCodec.parseBandCommand([0x0a, 1, 9, 0, 0, 0]))
        XCTAssertNil(NotificationCodec.parseBandCommand([0x0a, 1, 9, 0, 0, 0, 10, 9, 0x41]))
        XCTAssertNil(NotificationCodec.parseBandCommand([0x0a, 1, 9, 0, 0, 0, 10, 1, 0x20]))
        XCTAssertNil(NotificationCodec.parseBandCommand([0x0a, 99, 1, 2]))
    }

    func testTextoCurtoFicaInteiro() {
        XCTAssertEqual(WristText.parts("  Hoje está\n livre ", limit: 4), ["Hoje está livre"])
        XCTAssertEqual(WristText.parts(" \n ", limit: 4), [])
    }

    func testTextoLongoViraPartesNumeradas() {
        let words = (1...60).map { "palavra\($0)" }
        let parts = WristText.parts(words.joined(separator: " "), limit: 9)
        XCTAssertTrue(parts.allSatisfy { $0.utf8.count <= WristText.maxBytes })
        XCTAssertTrue(parts[0].hasPrefix("1/\(parts.count) palavra1 "))
        XCTAssertTrue(parts[0].hasSuffix("…"))
        XCTAssertFalse(parts.last!.hasSuffix("…"))
        let joined = parts.map { $0.drop { $0 != " " }.dropFirst().replacingOccurrences(of: "…", with: "") }.joined(separator: " ")
        XCTAssertEqual(joined, words.joined(separator: " "))
    }

    func testPassouDoLimiteAvisaQueContinua() {
        let parts = WristText.parts(String(repeating: "coração ", count: 200), limit: 3)
        XCTAssertEqual(parts.count, 3)
        XCTAssertTrue(parts[2].hasSuffix("…"))
        XCTAssertTrue(parts.allSatisfy { $0.utf8.count <= WristText.maxBytes })
    }

    func testPalavraMaiorQueOAviso() {
        let link = "https://" + String(repeating: "a", count: 300)
        let parts = WristText.parts("Veja \(link)", limit: 9)
        XCTAssertTrue(parts.allSatisfy { $0.utf8.count <= WristText.maxBytes })
        XCTAssertGreaterThan(parts.count, 3)
    }

    func testTiraFormatacao() {
        XCTAssertEqual(WristText.parts("## Hoje\n- **Dentista** às `15h`\n- Mercado", limit: 4), ["Hoje • Dentista às 15h • Mercado"])
    }
}
