// SPDX-License-Identifier: GPL-3.0-only
import XCTest
@testable import Fit3Kit

final class VolumeTrackerTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)
    private func press(_ action: BandMedia.VolumeAction, _ value: Int? = nil) -> BandMedia.Volume {
        BandMedia.Volume(action: action, value: value)
    }

    func testFastPressesAddUpWhileThePhoneStillReportsTheOldVolume() {
        var volume = VolumeTracker(steps: 16)
        XCTAssertEqual(volume.target(for: press(.up), reading: 5, at: start), 6)
        XCTAssertEqual(volume.target(for: press(.up), reading: 5, at: start.addingTimeInterval(0.3)), 7)
        XCTAssertEqual(volume.target(for: press(.down), reading: 5, at: start.addingTimeInterval(0.6)), 6)
    }

    func testRealVolumeWinsAfterItSettlesOrAfterAWhile() {
        var volume = VolumeTracker(steps: 16)
        XCTAssertEqual(volume.target(for: press(.up), reading: 5, at: start), 6)
        volume.settle()
        XCTAssertEqual(volume.target(for: press(.up), reading: 10, at: start.addingTimeInterval(0.5)), 11)
        XCTAssertEqual(volume.target(for: press(.down), reading: 3, at: start.addingTimeInterval(60)), 2)
    }

    func testStaysInsideTheScale() {
        var volume = VolumeTracker(steps: 16)
        XCTAssertEqual(volume.target(for: press(.up), reading: 16, at: start), 16)
        volume.settle()
        XCTAssertEqual(volume.target(for: press(.down), reading: 0, at: start), 0)
    }

    func testSetIgnoresValuesOutsideTheScale() {
        var volume = VolumeTracker(steps: 16)
        XCTAssertEqual(volume.target(for: press(.set, 9), reading: 2, at: start), 9)
        XCTAssertNil(volume.target(for: press(.set, 200), reading: 2, at: start))
        XCTAssertNil(volume.target(for: press(.set, -1), reading: 2, at: start))
        XCTAssertNil(volume.target(for: press(.set), reading: 2, at: start))
    }

    func testUnmuteBringsTheOldVolumeBack() {
        var volume = VolumeTracker(steps: 16)
        XCTAssertEqual(volume.target(for: press(.muteOn), reading: 11, at: start), 0)
        volume.settle()
        XCTAssertEqual(volume.target(for: press(.muteOn), reading: 0, at: start.addingTimeInterval(5)), 0)
        volume.settle()
        XCTAssertEqual(volume.target(for: press(.muteOff), reading: 0, at: start.addingTimeInterval(10)), 11)
    }

    func testUnmuteWithoutAMuteStaysQuiet() {
        var volume = VolumeTracker(steps: 16)
        XCTAssertEqual(volume.target(for: press(.muteOff), reading: 0, at: start), 4)
        volume.settle()
        XCTAssertEqual(volume.target(for: press(.muteOff), reading: 7, at: start), 7)
    }
}
