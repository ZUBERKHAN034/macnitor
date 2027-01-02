import Foundation
import XCTest
@testable import MetricsKit

final class NetworkInterfaceTests: XCTestCase {
    func testInterfaceRatesExcludeVPNAndIgnoreNewInterfaceCounters() {
        let provider = NetworkProvider()
        let start = Date(timeIntervalSince1970: 100)
        XCTAssertNil(provider.makeInterfaceSample(["en0": .init(down: 1000, up: 200), "utun0": .init(down: 1000, up: 200)], now: start))
        let next = provider.makeInterfaceSample(["en0": .init(down: 3000, up: 400), "utun0": .init(down: 3000, up: 400), "en1": .init(down: 900000, up: 900000)], now: start.addingTimeInterval(2))
        XCTAssertEqual(next?.detail["down"], 1000)
        XCTAssertEqual(next?.detail["up"], 100)
        let reset = provider.makeInterfaceSample(["en0": .init(down: 10, up: 10)], now: start.addingTimeInterval(4))
        XCTAssertEqual(reset?.value, 0)
        let rejoined = provider.makeInterfaceSample(["en0": .init(down: 10, up: 10), "en1": .init(down: 999999, up: 999999)], now: start.addingTimeInterval(6))
        XCTAssertEqual(rejoined?.value, 0)
    }
    func testSessionTotalsSurviveInterfaceRemoval() {
        let provider = NetworkProvider()
        let start = Date(timeIntervalSince1970: 100)
        _ = provider.makeInterfaceSample(["en0": .init(down: 100, up: 0), "en1": .init(down: 100, up: 0)], now: start)
        let active = provider.makeInterfaceSample(["en0": .init(down: 200, up: 0), "en1": .init(down: 500, up: 0)], now: start.addingTimeInterval(1))
        XCTAssertEqual(active?.detail["downTotal"], 500)
        let removed = provider.makeInterfaceSample(["en0": .init(down: 300, up: 0)], now: start.addingTimeInterval(2))
        XCTAssertEqual(removed?.detail["downTotal"], 600)
        let rejoined = provider.makeInterfaceSample(["en0": .init(down: 300, up: 0), "en1": .init(down: 10000, up: 0)], now: start.addingTimeInterval(3))
        XCTAssertEqual(rejoined?.detail["downTotal"], 600)
    }

    func testCounterWidthControlsWrapHandling() {
        var tracker = InterfaceCounterTracker()
        _ = tracker.advance(name: "en0", rx: UInt64(UInt32.max) - 9, tx: 0)
        XCTAssertEqual(tracker.advance(name: "en0", rx: 10, tx: 0).rxDelta, 20)
        _ = tracker.advance(name: "en1", rx: 1000, tx: 0, is64Bit: true)
        XCTAssertEqual(tracker.advance(name: "en1", rx: 10, tx: 0, is64Bit: true).rxDelta, 0)
    }
}
