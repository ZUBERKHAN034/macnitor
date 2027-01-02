// Adapted from Atobar, https://github.com/loc-dp/atobar
// Upstream revision: df6e2127a24eabc451a771548c1291d9a08e2566
// SPDX-License-Identifier: GPL-3.0-only
// Full upstream sources and license are in ThirdParty/Atobar.
// Changes: Macnitor localization, compact-width part rows and visibility-scoped sampling.
import SwiftUI

struct AtobarAccessoryBatteryView: View {
    @State private var devices: [AtobarBluetoothBatteryDevice] = []

    var body: some View {
        AtobarAccessoryBatteryCard(devices: devices)
            .task {
                while !Task.isCancelled {
                    let next = await Task.detached(priority: .utility) {
                        AtobarAccessoryBattery.merge(accessories: AtobarAccessoryBattery.readAccessories(),
                            hid: AtobarAccessoryBattery.readHID())
                    }.value
                    guard !Task.isCancelled else { return }
                    devices = next
                    try? await Task.sleep(for: .seconds(60))
                }
            }
    }
}

struct AtobarAccessoryBatteryCard: View {
    let devices: [AtobarBluetoothBatteryDevice]
    var body: some View {
        if !devices.isEmpty {
            AtobarDetail.PopoverCard(title: String(localized: "detail.devices", defaultValue: "Devices")) {
                ForEach(devices) { dev in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Text(dev.name).font(.system(size: 11)).lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            AtobarDetail.CapacityBar(fraction: Double(dev.percent) / 100, color: dev.percent <= 20 ? .red : .green)
                                .frame(width: 70)
                            if dev.isCharging == true {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.green)
                            }
                            Text("\(dev.percent)%")
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                                .frame(width: 34, alignment: .trailing)
                        }
                        if dev.leftPercent != nil || dev.rightPercent != nil || dev.casePercent != nil {
                            HStack(spacing: 4) {
                                if let left = dev.leftPercent { AtobarAccessoryPartPill(label: "detail.accessoryLeft", percent: left) }
                                if let right = dev.rightPercent { AtobarAccessoryPartPill(label: "detail.accessoryRight", percent: right) }
                                if let box = dev.casePercent { AtobarAccessoryPartPill(label: "detail.accessoryCase", percent: box) }
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct AtobarAccessoryPartPill: View {
    let label: LocalizedStringKey
    let percent: Int

    var body: some View {
        HStack(spacing: 2) {
            Text(label)
            Text("\(percent)%").monospacedDigit()
        }
        .fixedSize()
        .font(.system(size: 9, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
        .padding(.vertical, 1)
        .background(Capsule().fill(Color.secondary.opacity(0.15)))
    }
}

