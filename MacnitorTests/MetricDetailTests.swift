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
}
