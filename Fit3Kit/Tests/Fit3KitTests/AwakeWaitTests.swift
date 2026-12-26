// SPDX-License-Identifier: GPL-3.0-only
import XCTest
@testable import Fit3Kit

final class AwakeWaitTests: XCTestCase {
    /// Quantos passos até vencer, dado quanto cada um levou (o último valor se repete).
    private func steps(_ total: TimeInterval, _ took: [TimeInterval]) -> Int {
        var left = total
        var count = 0
        while left > 0.01, count < 100 {
            let step = AwakeWait.step(left)
            left = AwakeWait.remaining(left, step: step, took: max(step, count < took.count ? took[count] : step))
            count += 1
        }
        return count
    }

    func testAwakeTheWaitIsTheUsual() {
        XCTAssertEqual(steps(8, []), 8)
        XCTAssertEqual(steps(0.22, []), 1)
    }

    func testTimeAsleepDoesNotCount() {
        XCTAssertEqual(steps(8, [600]), 9, "acordar depois de 10 minutos ainda deixa 8 segundos para a resposta")
        XCTAssertEqual(steps(8, [1, 1, 1, 1, 1, 1, 1, 600]), 11, "no último passo, sobram pelo menos 3 segundos")
        XCTAssertEqual(steps(0.2, [600]), 4)
    }
}
