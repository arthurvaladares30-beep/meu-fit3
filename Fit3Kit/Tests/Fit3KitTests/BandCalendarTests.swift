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

    func testNothingUpcoming() {
        XCTAssertEqual(BandCalendar.next([], timeZone: zone, now: now), [0x43])
        XCTAssertEqual(BandCalendar.upcoming([], timeZone: zone, now: now), [0x43])
    }
}
