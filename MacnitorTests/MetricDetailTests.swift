import MetricsKit
import XCTest
@testable import Macnitor

final class MetricDetailTests: XCTestCase {
    func testGPUOnlyLayoutMovesToCPUAndMigrationIsIdempotent() {
        let first = MenuBarPlacement.mergingGPUIntoCPU(
            components: [.gpu: [.temperature]], grouped: [.gpu, .disk],
            order: ["disk", "gpu", "device"]
        )
        XCTAssertEqual(first.components, [.cpu: [.valueGraph]])
        XCTAssertEqual(first.grouped, [.cpu, .disk])
        XCTAssertEqual(first.order, ["disk", "cpu", "device"])
        let second = MenuBarPlacement.mergingGPUIntoCPU(
            components: first.components, grouped: first.grouped, order: first.order
        )
        XCTAssertEqual(second.components, first.components)
        XCTAssertEqual(second.grouped, first.grouped)
        XCTAssertEqual(second.order, first.order)
    }

    func testExistingCPUChoicesAndOrderSurviveGPURemoval() {
        let merged = MenuBarPlacement.mergingGPUIntoCPU(
            components: [.cpu: [.coreBars], .gpu: [.value], .memory: [.usedBytes]],
            grouped: [.cpu, .gpu], order: ["gpu", "memory", "cpu", "device"]
        )
        XCTAssertEqual(merged.components, [.cpu: [.coreBars], .memory: [.usedBytes]])
        XCTAssertEqual(merged.grouped, [.cpu])
        XCTAssertEqual(merged.order, ["memory", "cpu", "device"])
    }

    func testRemovingGPUDoesNotAddItemsToAnExistingCPUCard() {
        let merged = MenuBarPlacement.mergingGPUIntoCPU(
            components: [.gpu: [.valueGraph]], grouped: [.cpu], order: ["cpu", "gpu"]
        )
        XCTAssertTrue(merged.components.isEmpty)
        XCTAssertEqual(merged.grouped, [.cpu])
        XCTAssertEqual(merged.order, ["cpu"])
    }

    func testMissingDetailIsADashButMeasuredZeroIsNot() {
        let sample = MetricSample(value: 0.5, detail: ["up": 0])
        XCTAssertEqual(MetricDetailReadings.value(sample, key: "down", format: String.init(describing:)), "–")
        XCTAssertEqual(MetricDetailReadings.value(sample, key: "up", format: String.init(describing:)), "0.0")
        XCTAssertEqual(MetricDetailReadings.value(sample, key: nil, format: String.init(describing:)), "0.5")
        XCTAssertEqual(MetricDetailReadings.value(nil, key: nil, format: String.init(describing:)), "–")
        XCTAssertEqual(MetricDetailReadings.value(MetricSample(value: .nan), key: nil, format: String.init(describing:)), "–")
    }
    func testFrequencyUsesActiveResidencyAndLeavesIdleMissing() {
        let states: [(name: String, residency: Int64)] = [("IDLE", 100), ("P1", 10), ("P2", 30)]
        let reading = AtobarIOReportMath.effectiveMHz(states: states, table: [1_000, 2_000])
        XCTAssertEqual(reading?.mhz, 1_750)
        XCTAssertEqual(reading?.active, 40)
        XCTAssertNil(AtobarIOReportMath.effectiveMHz(states: [("IDLE", 100)], table: [1_000]))
        XCTAssertNil(AtobarIOReportMath.effectiveMHz(states: states, table: []))
        XCTAssertNil(AtobarIOReportMath.clusterMHz([]))
        XCTAssertEqual(AtobarIOReportMath.clusterMHz([(1_000, 10), (2_000, 30)]), 1_750)
    }

    func testDiskRatesIgnoreNewProcessesReusedPIDsAndResetCounters() {
        let previous: [Int: TopProcesses.DiskReading] = [
            1: .init(pid: 1, name: "steady", startTime: 10, bytes: 100),
            2: .init(pid: 2, name: "reused", startTime: 20, bytes: 100),
            3: .init(pid: 3, name: "reset", startTime: 30, bytes: 100)
        ]
        let current: [Int: TopProcesses.DiskReading] = [
            1: .init(pid: 1, name: "steady", startTime: 10, bytes: 500),
            2: .init(pid: 2, name: "reused", startTime: 99, bytes: 1000),
            3: .init(pid: 3, name: "reset", startTime: 30, bytes: 0),
            4: .init(pid: 4, name: "new", startTime: 40, bytes: 1000)
        ]
        let rates = TopProcesses.diskRates(current: current, previous: previous, elapsed: 4)
        XCTAssertEqual(rates, [TopProcessEntry(pid: 1, name: "steady", value: 100)])
        XCTAssertTrue(TopProcesses.diskRates(current: current, previous: previous, elapsed: 0).isEmpty)
        XCTAssertTrue(TopProcesses.diskRates(current: current, previous: [:], elapsed: 4).isEmpty)
    }
}
