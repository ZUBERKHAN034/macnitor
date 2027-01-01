// Adapted from Atobar, https://github.com/loc-dp/atobar
// Upstream revision: df6e2127a24eabc451a771548c1291d9a08e2566
// SPDX-License-Identifier: GPL-3.0-only
// Full upstream sources and license are in ThirdParty/Atobar.
// Changes: namespacing, localized rows, signed registry current and visibility-scoped SMC power.
import Foundation

/// The readings behind the Power Flow card: what the adapter delivers, what the Mac uses, which way the battery
/// moves, and the rails that make up the use. Every number is a reading; a missing sensor is nil, never an estimate.
public struct AtobarPowerFlow: Equatable, Sendable {
    public struct Rail: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            case gpu, cpu, neuralEngine, memory
        }

        public var kind: Kind
        public var watts: Double

        public init(kind: Kind, watts: Double) {
            self.kind = kind
            self.watts = watts
        }
    }

    /// `PDTR`. 0 while AtoBar holds the adapter cut; nil when the key does not exist.
    public var adapterWatts: Double?
    /// `PSTR`: what the whole system draws.
    public var systemWatts: Double?
    /// Positive into the battery, negative out of it; nil when the key or the direction is unknown.
    public var batteryWatts: Double?
    public var isAdapterPaused: Bool
    /// GPU, CPU, Neural Engine and memory, in that order, each only once its channel has read above 0.
    public var rails: [Rail]

    public init(
        adapterWatts: Double? = nil, systemWatts: Double? = nil, batteryWatts: Double? = nil,
        isAdapterPaused: Bool = false, rails: [Rail] = []
    ) {
        self.adapterWatts = adapterWatts
        self.systemWatts = systemWatts
        self.batteryWatts = batteryWatts
        self.isAdapterPaused = isAdapterPaused
        self.rails = rails
    }

    /// Uses Macnitor's signed registry current; Power keys are collected only while Battery details is visible.
    static func fromBatteryReadings(_ detail: [String: Double]) -> AtobarPowerFlow {
        func power(_ key: String) -> Double? {
            guard let value = detail[key], value.isFinite, value >= 0 else { return nil }
            return value
        }
        var signedBattery: Double?
        if let voltage = detail["voltage"], let current = detail["amperage"],
           voltage.isFinite, voltage > 0, current.isFinite {
            let watts = voltage * current / 1000
            if watts.isFinite { signedBattery = watts }
        }
        return AtobarPowerFlow(adapterWatts: power("adapterPowerWatts"), systemWatts: power("systemPowerWatts"),
            batteryWatts: signedBattery,
            rails: power("cpuPowerWatts").map { [Rail(kind: .cpu, watts: $0)] } ?? [])
    }
}
import Foundation
#if os(macOS)
import SwiftUI

/// What the Power Flow card says, apart from how it looks.
enum AtobarPowerFlowLogic {
    /// One line of the card. A nil value means the Mac gave no number, drawn as a dash.
    struct Row: Equatable {
        var title: String
        var value: String?
    }

    /// Below this the battery is neither charging nor discharging: current this small is measurement noise.
    static let idleWatts = 0.05

    static func rows(_ flow: AtobarPowerFlow) -> [Row] {
        var rows = [
            Row(
                title: String(localized: "detail.adapterToSystem", defaultValue: "Adapter → System"),
                value: flow.adapterWatts.map(format)
            ),
            batteryRow(flow.batteryWatts)
        ]
        rows += flow.rails.map { Row(title: title(of: $0.kind), value: format($0.watts)) }
        return rows
    }

    private static func batteryRow(_ watts: Double?) -> Row {
        // Without a direction there is no flow to name and no number to show.
        guard let watts else { return Row(title: String(localized: "Battery"), value: nil) }
        if abs(watts) < idleWatts { return Row(title: String(localized: "detail.batteryIdle", defaultValue: "Battery idle"), value: format(0)) }
        return Row(title: watts > 0 ? String(localized: "detail.systemToBattery", defaultValue: "System → Battery") : String(localized: "detail.batteryToSystem", defaultValue: "Battery → System"), value: format(abs(watts)))
    }

    private static func title(of kind: AtobarPowerFlow.Rail.Kind) -> String {
        switch kind {
        case .gpu: return String(localized: "module.gpu", defaultValue: "GPU")
        case .cpu: return String(localized: "module.cpu", defaultValue: "CPU")
        case .neuralEngine: return String(localized: "detail.neuralEngine", defaultValue: "Neural Engine")
        case .memory: return String(localized: "module.memory", defaultValue: "Memory")
        }
    }

    private static func format(_ watts: Double) -> String { String(format: "%.1f W", watts) }
}

/// Where the power goes: the adapter into the Mac, the battery in or out, and the rails that use it.
struct AtobarPowerFlowCard: View {
    let flow: AtobarPowerFlow

    var body: some View {
        AtobarDetail.PopoverCard(title: String(localized: "detail.powerFlow", defaultValue: "Power flow")) {
            ForEach(AtobarPowerFlowLogic.rows(flow), id: \.title) { row in
                HStack(alignment: .firstTextBaseline) {
                    Text(row.title).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text(row.value ?? "—").fontWeight(.medium).monospacedDigit()
                }.font(.system(size: 11))
            }
        }
    }
}
#endif
