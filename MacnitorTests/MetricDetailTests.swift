import MetricsKit
import XCTest
@testable import Macnitor

final class MetricDetailTests: XCTestCase {
    func testListeningPortsMergeDualStackAndDropExitedProcesses() {
        let raw: [AtobarRawListener] = [
            .init(pid: 42, port: 8000, address: "127.0.0.1", isIPv6: false),
            .init(pid: 42, port: 8000, address: "::", isIPv6: true),
            .init(pid: 42, port: 7000, address: "::1", isIPv6: true),
            .init(pid: 99, port: 9000, address: "0.0.0.0", isIPv6: false)
        ]
        let rows = AtobarListeningPortMath.merge(raw) { pid in
            guard pid == 42 else { return nil }
            return ("Example", AtobarProcessIdentity(pid: pid, startTime: 1, uid: 501,
                path: "/Applications/Example.app/Contents/MacOS/Example"))
        }
        XCTAssertEqual(rows.map(\.port), [7000, 8000])
        XCTAssertEqual(rows.map(\.scope), [.localhost, .all])
        XCTAssertEqual(rows.last?.appBundlePath, "/Applications/Example.app")
        XCTAssertEqual(AtobarListeningPortMath.hostPort(fromNetworkOrder: Int32(UInt16(8000).bigEndian)), 8000)
    }

    func testAccessoryPartsKeepLowestEarbudAndMergeDuplicateHIDDevice() {
        let parts: [AtobarAccessoryBatteryEntry] = [
            .init(groupKey: "buds", name: "Earbuds", part: .left, percent: 60, isCharging: false, category: "Bluetooth"),
            .init(groupKey: "buds", name: "Earbuds", part: .right, percent: 40, isCharging: false, category: "Bluetooth"),
            .init(groupKey: "buds", name: "Earbuds", part: .chargingCase, percent: 90, isCharging: true, category: "Bluetooth")
        ]
        let devices = AtobarAccessoryBattery.group(parts)
        XCTAssertEqual(devices.count, 1)
        XCTAssertEqual(devices.first?.percent, 40)
        XCTAssertEqual(devices.first?.leftPercent, 60)
        XCTAssertEqual(devices.first?.casePercent, 90)
        XCTAssertEqual(devices.first?.isCharging, true)
        let merged = AtobarAccessoryBattery.merge(accessories: devices,
            hid: [.init(id: "duplicate", name: " Earbuds ", percent: 50),
                  .init(id: "mouse", name: "Mouse", percent: 70)])
        XCTAssertEqual(merged.map(\.name), ["Earbuds", "Mouse"])
    }

    func testAccessoryReadingRejectsMissingOrMalformedCapacity() {
        XCTAssertNil(AtobarAccessoryBattery.entry(from: ["Type": "Accessory Source"]))
        XCTAssertNil(AtobarAccessoryBattery.entry(from: ["Type": "Accessory Source",
            "Current Capacity": Double.nan, "Max Capacity": 100]))
        XCTAssertNil(AtobarAccessoryBattery.entry(from: ["Type": "Accessory Source",
            "Current Capacity": 50, "Max Capacity": 0]))
        let measured = AtobarAccessoryBattery.entry(from: ["Type": "Accessory Source",
            "Current Capacity": 0, "Max Capacity": 100])
        XCTAssertEqual(measured?.percent, 0)
    }

    func testPowerFlowUsesSignedCurrentAndKeepsMissingRailsAbsent() {
        let flow = AtobarPowerFlow.fromBatteryReadings(["voltage": 12, "amperage": -500])
        XCTAssertEqual(flow.batteryWatts, -6)
        XCTAssertNil(flow.adapterWatts)
        XCTAssertNil(flow.systemWatts)
        XCTAssertNil(AtobarPowerFlow.fromBatteryReadings(["powerWatts": 6]).batteryWatts)
        XCTAssertEqual(AtobarPowerFlow.fromBatteryReadings(["voltage": 12, "amperage": 0]).batteryWatts, 0)
        XCTAssertEqual(AtobarPowerFlow.fromBatteryReadings(["voltage": 12, "amperage": 500]).batteryWatts, 6)
        XCTAssertNil(AtobarPowerFlow.fromBatteryReadings(["voltage": .nan, "amperage": 500]).batteryWatts)
    }

    func testPinnedPortsKeepStoppedListenersVisibleAndDeduplicatePins() {
        let entries = AtobarPinnedPorts.merge(scan: [], pinned: [8000, 7000, 8000])
        XCTAssertEqual(entries.map(\.port), [8000, 7000])
        XCTAssertTrue(entries.allSatisfy { $0.isPinned && $0.row == nil })
        XCTAssertEqual(AtobarPinnedPorts.toggled([8000, 7000], port: 8000), [7000])
    }

    func testStopDoesNotSignalReusedPIDsOrOtherUsers() {
        let target = AtobarProcessTarget(pid: 42, startTime: 100, uid: 501,
            executablePath: "/usr/local/bin/server", bundleIdentifier: nil)
        let signaller = AtobarProcessSignaller(currentStartTime: { _ in 200 }, send: { _, _ in
            preconditionFailure("A reused PID must never be signalled")
        })
        XCTAssertEqual(signaller.signal(15, to: target), .replaced)
        XCTAssertFalse(AtobarProcessActionPolicy.allows(target, ownUID: 502, ownPID: 99))
        XCTAssertFalse(AtobarProcessActionPolicy.allows(target, ownUID: 501, ownPID: 42))
    }

    func testSystemPowerFlowUsesMeasuredSMCFields() {
        let flow = AtobarPowerFlow.fromBatteryReadings([
            "voltage": 12, "amperage": 500, "systemPowerWatts": 7.5, "adapterPowerWatts": 13.4
        ])
        XCTAssertEqual(flow.systemWatts, 7.5)
        XCTAssertEqual(flow.adapterWatts, 13.4)
        XCTAssertEqual(flow.batteryWatts, 6)
        XCTAssertTrue(flow.rails.isEmpty)
        let withoutCurrent = AtobarPowerFlow.fromBatteryReadings(["systemPowerWatts": 7.5])
        XCTAssertEqual(withoutCurrent.systemWatts, 7.5)
        XCTAssertNil(withoutCurrent.batteryWatts)
    }

    func testPowerRailsDoNotDependOnBatteryCurrent() {
        let flow = AtobarPowerFlow.fromBatteryReadings(["cpuPowerWatts": 2.5, "systemPowerWatts": 7.5])
        XCTAssertEqual(flow.rails, [.init(kind: .cpu, watts: 2.5)])
        XCTAssertNil(flow.batteryWatts)
        let invalid = AtobarPowerFlow.fromBatteryReadings(["systemPowerWatts": .nan, "adapterPowerWatts": -1, "cpuPowerWatts": .infinity])
        XCTAssertNil(invalid.systemWatts)
        XCTAssertNil(invalid.adapterWatts)
        XCTAssertTrue(invalid.rails.isEmpty)
    }

    func testAtobarCompactNetworkFormatting() {
        XCTAssertEqual(MenuBarText.compactNetworkRate(1000), "1.0KB")
        XCTAssertEqual(MenuBarText.compactNetworkRate(108_000_000), "108MB")
        XCTAssertEqual(MenuBarText.compactNetworkRate(0), "0B")
        XCTAssertEqual(MenuBarText.compactNetworkRate(nil), "–")
        XCTAssertEqual(MenuBarText.compactNetworkRate(.nan), "–")
    }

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
