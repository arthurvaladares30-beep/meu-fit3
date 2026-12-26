// SPDX-License-Identifier: GPL-3.0-only
import XCTest
@testable import Fit3Kit

final class FaceCatalogTests: XCTestCase {
    func testCatalogueIsReadAndSearched() throws {
        let json = #"[{"id":"00112","appId":"x","name":"Black and white"},{"id":"00005","appId":"y","name":"Digital heart"},{"id":"z","name":"?"}]"#
        let faces = try FaceCatalog.parse(Data(json.utf8))
        XCTAssertEqual(faces, [CatalogFace(number: 5, name: "Digital heart"), CatalogFace(number: 112, name: "Black and white")])
        XCTAssertEqual(faces[0].fileName, "SM-R390_00005_256x402.bin")
        XCTAssertEqual(faces[0].fileURL.absoluteString, "https://pedrodesanti.github.io/fit3-archive/stock/SM-R390_00005_256x402.bin")
        XCTAssertEqual(FaceCatalog.search(faces, " HEART ").map(\.number), [5])
        XCTAssertEqual(FaceCatalog.search(faces, "112").map(\.number), [112])
        XCTAssertEqual(FaceCatalog.search(faces, "").count, 2)
        XCTAssertThrowsError(try FaceCatalog.parse(Data("<html>".utf8)))
    }

    private func entry(_ path: String, _ offset: Int, _ size: Int) -> [UInt8] {
        var bytes = Array(path.utf8) + [UInt8](repeating: 0, count: 64 - path.utf8.count)
        for value in [offset, size] { bytes += (0..<4).map { UInt8(value >> (8 * $0) & 255) } }
        return bytes + [0, 0]
    }

    func testPictureIsFoundInTheIndex() {
        let head = [UInt8](repeating: 0, count: 32) + entry("./SM-R390_00005_256x402/a.bin", 400, 10)
            + entry("./SM-R390_00005_256x402/preview.bin", 70_000, 99_696)
        XCTAssertEqual(FaceFile.pictureRange(head: head), 70_000..<169_696)
        XCTAssertNil(FaceFile.pictureRange(head: Array(head.prefix(120))))
        XCTAssertNil(FaceFile.pictureRange(head: []))
    }

    func testPictureColours() {
        // Vermelho, verde, azul e branco em RGB565.
        let bytes: [UInt8] = [2, 0, 2, 0, 0x82, 0, 0, 0, 0, 0, 0, 0, 0x00, 0xf8, 0xe0, 0x07, 0x1f, 0x00, 0xff, 0xff]
        let picture = FaceFile.picture(bytes)
        XCTAssertEqual(picture?.width, 2)
        XCTAssertEqual(picture?.rgba, [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 255])
        XCTAssertNil(FaceFile.picture(Array(bytes.dropLast())))
        XCTAssertNil(FaceFile.picture([1, 2, 3]))
    }

    func testInstallMessages() {
        XCTAssertEqual(FaceTransfer.install(21).hex, "0404151d00")
        XCTAssertEqual(FaceTransfer.offer(name: "SM-R390_00021_256x402.bin", size: 3_956_234).hex,
                       "01030604" + "19534d2d523339305f30303032315f323536783430322e62696e" + "050a5e3c00")
        XCTAssertEqual(FaceTransfer.installStatus([UInt8](hex: "44160104151d00")!), 1)
        XCTAssertEqual(FaceTransfer.installStatus([UInt8](hex: "44160504151d00")!), 5)
        XCTAssertNil(FaceTransfer.installStatus([0x43, 4, 22, 0x1d, 3]))
        XCTAssertEqual(FaceTransfer.reply([UInt8](hex: "410101020003060610000000")!), .offered(ok: true, reason: 0))
        XCTAssertEqual(FaceTransfer.reply([UInt8](hex: "4101000202")!), .offered(ok: false, reason: 2))
        XCTAssertEqual(FaceTransfer.reply([UInt8](hex: "4201010200")!), .opened(ok: true))
        XCTAssertNil(FaceTransfer.reply([0x02]), "um pedido não é resposta")
        XCTAssertNil(FaceTransfer.reply([]))
    }
}
