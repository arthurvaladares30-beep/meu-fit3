import XCTest
@testable import Fit3Kit

final class ComputerReplyTests: XCTestCase {
    func testPedidoTemSoONumero() {
        XCTAssertEqual(ComputerReply.request(92), Array("INSTALAR 92\n".utf8))
    }

    func testLeAsRespostas() {
        XCTAssertEqual(ComputerReply("TAMANHO 1930613"), .size(1_930_613))
        XCTAssertEqual(ComputerReply("ESPERANDO"), .waiting)
        XCTAssertEqual(ComputerReply("PROGRESSO 41"), .progress(41))
        XCTAssertEqual(ComputerReply("ENTREGUE"), .delivered)
        XCTAssertEqual(ComputerReply("ERRO O envio parou no meio. Tente de novo"), .failed("O envio parou no meio. Tente de novo"))
    }

    func testIgnoraOQueNaoConhece() {
        for line in ["", "OI", "TAMANHO", "TAMANHO 0", "TAMANHO x", "PROGRESSO 101", "PROGRESSO -1"] {
            XCTAssertNil(ComputerReply(line), line)
        }
    }

    func testJuntaLinhasPicadas() {
        var reader = LineReader()
        XCTAssertEqual(reader.add(Array("TAMANHO 12".utf8)), [])
        XCTAssertEqual(reader.add(Array("34\r\nESPERANDO\nPROG".utf8)), ["TAMANHO 1234", "ESPERANDO"])
        XCTAssertEqual(reader.add(Array("RESSO 5\n\n".utf8)), ["PROGRESSO 5"])
    }

    /// "ã" tem 2 bytes e pode chegar partido.
    func testAcentoPartidoEntreDoisPedacos() {
        let bytes = Array("ERRO não\n".utf8)
        var reader = LineReader()
        XCTAssertEqual(reader.add(Array(bytes[..<7])), [])
        XCTAssertEqual(reader.add(Array(bytes[7...])), ["ERRO não"])
    }
}
