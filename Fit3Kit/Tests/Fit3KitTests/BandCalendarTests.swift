// SPDX-License-Identifier: GPL-3.0-only
// Vetores montados à mão a partir do formato do plugin oficial, não de uma captura.
import XCTest
@testable import Fit3Kit

final class BandCalendarTests: XCTestCase {
    private let zone = TimeZone(secondsFromGMT: -3 * 3600)!
    private let now = Date(timeIntervalSince1970: 1_700_000_000) // 14/11/2023 22:13:20 UTC

    private func event(_ title: String = "Oi", hours: Double = 1) -> BandEvent {
        BandEvent(id: 5, title: title, start: now, end: now.addingTimeInterval(hours * 3600), timeZone: zone, color: 0xff112233)
    }

    func testRequests() {
        XCTAssertEqual(BandCalendar.request([0x0e, 17, 0, 0, 0, 0, 0, 0, 0, 0]), .week(lastSync: 0, detailed: true))
        XCTAssertEqual(BandCalendar.request([0x07, 17] + LE.i64(1_700_000_000)),
                       .week(lastSync: 1_700_000_000_000, detailed: false))
        XCTAssertEqual(BandCalendar.request([0x07]), .week(lastSync: 0, detailed: false))
        var detail: [UInt8] = [0x09, 18]
        detail += LE.i64(5)
        detail += [6]
        detail += LE.i64(1_700_000_000)
        XCTAssertEqual(BandCalendar.request(detail),
                       .detail(id: 5, start: 1_700_000_000_000))
        XCTAssertNil(BandCalendar.request([0x09, 18]))
        XCTAssertEqual(BandCalendar.request([0x0c]), .settings)
        XCTAssertNil(BandCalendar.request([0x47]))
        XCTAssertNil(BandCalendar.request([]))
    }

    func testWeekWithoutDetails() {
        let packets = BandCalendar.week([event()], detailed: false, sequence: 7, updatedAt: 1, timeZone: zone, now: now)
        XCTAssertEqual(packets.map(\.hex), [
            ["c806", "2107", "2201", "2300", "1001", "0901302a", "110100000000000000",
             "0100", "120500000000000000", "0201", "03332211ff", "04024f69", "0500",
             "0600f1536500000000", "0701302a", "0810ff536500000000", "0e00"].joined()
        ])
    }

    func testEmptyWeek() {
        let packets = BandCalendar.week([], detailed: true, sequence: 1, updatedAt: 2, timeZone: zone, now: now)
        XCTAssertEqual(packets.map(\.hex), ["d006210122012300" + "10000901302a110200000000000000"])
    }

    func testDetailsWithAndWithoutReminders() {
        var e = event()
        XCTAssertTrue(BandCalendar.detail(e, timeZone: zone, now: now).hex.hasSuffix("17001819"))
        e.reminders = [30]
        XCTAssertTrue(BandCalendar.detail(e, timeZone: zone, now: now).hex.hasSuffix("17011801191e000000"))
    }

    func testLongWeekIsSplit() {
        let many = (0..<40).map { _ in event(String(repeating: "á", count: 80)) }
        let packets = BandCalendar.week(many, detailed: false, sequence: 1, updatedAt: 1, timeZone: zone, now: now)
        XCTAssertGreaterThan(packets.count, 1)
        XCTAssertTrue(packets.allSatisfy { $0.count <= 980 && Int($0[5]) == packets.count })
        XCTAssertEqual(packets.map { Int($0[7]) }, Array(0..<packets.count))
        XCTAssertEqual(packets.reduce(0) { $0 + Int($1[9]) }, 40)
    }

    func testAtMostTenEventsPerMessage() {
        for detailed in [false, true] {
            let packets = BandCalendar.week((0..<25).map { _ in event() }, detailed: detailed, sequence: 1,
                                            updatedAt: 1, timeZone: zone, now: now)
            XCTAssertTrue(packets.allSatisfy { $0[9] <= 10 && $0.count <= 980 })
            XCTAssertEqual(packets.reduce(0) { $0 + Int($1[9]) }, 25)
        }
        let short = BandCalendar.week((0..<25).map { _ in event() }, detailed: false, sequence: 1,
                                      updatedAt: 1, timeZone: zone, now: now)
        XCTAssertEqual(short.map { Int($0[9]) }, [10, 10, 5])
    }

    /// O campo 5 diz como o evento cai em relação a hoje.
    private func kind(_ start: Double, _ end: Double) throws -> UInt8 {
        // Meia-noite de 14/11/2023 em -03:00, com "agora" às 19:13 do mesmo dia.
        let midnight = Date(timeIntervalSince1970: 1_699_930_800)
        let e = BandEvent(id: 5, title: "Oi", start: midnight.addingTimeInterval(start * 3600),
                          end: midnight.addingTimeInterval(end * 3600), timeZone: zone)
        let bytes = BandCalendar.detail(e, timeZone: zone, now: now).hex
        let mark = try XCTUnwrap(bytes.range(of: "04024f6905"))
        return try XCTUnwrap(UInt8(bytes[mark.upperBound...].prefix(2), radix: 16))
    }

    func testEventEndingAtMidnightStaysInItsDay() throws {
        XCTAssertEqual(try kind(22, 24), 0)
        XCTAssertEqual(try kind(22, 24.5), 2)
        XCTAssertEqual(try kind(-2, 1), 3)
        XCTAssertEqual(try kind(-2, 24), 3)
        XCTAssertEqual(try kind(-2, 30), 4)
        XCTAssertEqual(try kind(24, 24), 0)
    }

    func testNextEventComesFromTheList() {
        XCTAssertEqual(BandCalendar.noData, [0x43])
    }
}
