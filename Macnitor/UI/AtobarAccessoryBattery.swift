// Adapted from Atobar, https://github.com/loc-dp/atobar
// Upstream revision: df6e2127a24eabc451a771548c1291d9a08e2566
// SPDX-License-Identifier: GPL-3.0-only
// Full upstream sources and license are in ThirdParty/Atobar.
// Changes: namespaced types, Macnitor localization, HID reader included, malformed capacities rejected.
import Foundation
#if os(macOS)
import IOKit.ps
#endif

/// One battery part of a Bluetooth accessory, as reported by IOPS "Accessory Source" entries.
public struct AtobarAccessoryBatteryEntry: Equatable, Sendable {
    public enum Part: Sendable { case left, right, chargingCase, whole }
    public let groupKey: String
    public let name: String
    public let part: Part
    public let percent: Int
    public let isCharging: Bool
    public let category: String

    public init(groupKey: String, name: String, part: Part, percent: Int, isCharging: Bool, category: String) {
        self.groupKey = groupKey
        self.name = name
        self.part = part
        self.percent = percent
        self.isCharging = isCharging
        self.category = category
    }
}

public enum AtobarAccessoryBattery {
    private static func number(_ value: Any?) -> Double? {
        if let n = value as? NSNumber { return n.doubleValue }
        return nil
    }

    private static func flag(_ value: Any?) -> Bool {
        if let n = value as? NSNumber { return n.intValue != 0 }
        return false
    }

    public static func entry(from description: [String: Any]) -> AtobarAccessoryBatteryEntry? {
        guard (description["Type"] as? String) == "Accessory Source",
              let current = number(description["Current Capacity"]),
              let maxCap = number(description["Max Capacity"]), maxCap > 0, maxCap.isFinite, current.isFinite else {
            return nil
        }
        let percent = min(100, max(0, Int((min(1, max(0, current / maxCap)) * 100).rounded())))
        let name = (description["Name"] as? String) ?? String(localized: "detail.bluetoothDevice", defaultValue: "Bluetooth Device")
        let groupKey = (description["Group Identifier"] as? String)
            ?? (description["Accessory Identifier"] as? String)
            ?? name
        let part: AtobarAccessoryBatteryEntry.Part
        switch description["Part Identifier"] as? String {
        case "Left": part = .left
        case "Right": part = .right
        case "Case": part = .chargingCase
        default: part = .whole
        }
        return AtobarAccessoryBatteryEntry(
            groupKey: groupKey,
            name: name,
            part: part,
            percent: percent,
            isCharging: flag(description["Is Charging"]),
            category: (description["Accessory Category"] as? String) ?? "Bluetooth"
        )
    }

    public static func group(_ entries: [AtobarAccessoryBatteryEntry]) -> [AtobarBluetoothBatteryDevice] {
        var order: [String] = []
        var buckets: [String: [AtobarAccessoryBatteryEntry]] = [:]
        for e in entries {
            if buckets[e.groupKey] == nil { order.append(e.groupKey) }
            buckets[e.groupKey, default: []].append(e)
        }
        return order.compactMap { key in
            guard let parts = buckets[key], let first = parts.first else { return nil }
            func level(_ p: AtobarAccessoryBatteryEntry.Part) -> Int? { parts.first { $0.part == p }?.percent }
            let whole = level(.whole), left = level(.left), right = level(.right), pcase = level(.chargingCase)
            let sides = [left, right].compactMap { $0 }
            let percent = whole ?? sides.min() ?? pcase ?? first.percent
            let isSplit = left != nil || right != nil || pcase != nil
            return AtobarBluetoothBatteryDevice(
                id: key,
                name: first.name,
                percent: percent,
                category: first.category,
                leftPercent: isSplit ? left : nil,
                rightPercent: isSplit ? right : nil,
                casePercent: isSplit ? pcase : nil,
                isCharging: parts.contains { $0.isCharging }
            )
        }
    }

    private static func normalized(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func merge(
        accessories: [AtobarBluetoothBatteryDevice], hid: [AtobarBluetoothBatteryDevice]
    ) -> [AtobarBluetoothBatteryDevice] {
        let names = Set(accessories.map { normalized($0.name) })
        let ids = Set(accessories.map(\.id))
        let kept = hid.filter { !names.contains(normalized($0.name)) && !ids.contains($0.id) }
        return (accessories + kept).sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    #if os(macOS)
    private typealias CopyByType = @convention(c) (Int32) -> Unmanaged<CFTypeRef>?

    /// `IOPSCopyPowerSourcesByType` is private; resolved once, nil when missing.
    private static let copyByType: CopyByType? = {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
              let sym = dlsym(handle, "IOPSCopyPowerSourcesByType") else { return nil }
        return unsafeBitCast(sym, to: CopyByType.self)
    }()

    /// Battery levels of Bluetooth accessories (earbuds, headsets, ...) via IOPS type 4.
    public static func readAccessories() -> [AtobarBluetoothBatteryDevice] {
        guard let copy = copyByType, let blob = copy(4)?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            return []
        }
        var entries: [AtobarAccessoryBatteryEntry] = []
        for ps in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  let entry = entry(from: desc) else { continue }
            entries.append(entry)
        }
        return group(entries)
    }
    static func readHID() -> [AtobarBluetoothBatteryDevice] {
        var devices: [AtobarBluetoothBatteryDevice] = []
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("AppleDeviceManagementHIDEventService"),
            &iterator
        ) == KERN_SUCCESS else {
            return devices
        }
        defer { IOObjectRelease(iterator) }

        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            guard let percent = ioRegistryProperty(service, "BatteryPercent") as? Int else {
                continue
            }
            let product = (ioRegistryProperty(service, "Product") as? String) ?? String(localized: "detail.bluetoothDevice", defaultValue: "Bluetooth Device")
            let addr = (ioRegistryProperty(service, "DeviceAddress") as? String) ?? product
            let transport = (ioRegistryProperty(service, "Transport") as? String) ?? "Bluetooth"
            devices.append(
                AtobarBluetoothBatteryDevice(
                    id: addr,
                    name: product,
                    percent: min(100, max(0, percent)),
                    category: transport
                )
            )
        }
        return devices
    }
    private static func ioRegistryProperty(_ service: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
    #else
    public static func readAccessories() -> [AtobarBluetoothBatteryDevice] { [] }
    #endif
}

public struct AtobarBluetoothBatteryDevice: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let percent: Int
    public let category: String
    /// Per-part levels for earbuds (AirPods style). Nil for single-battery devices.
    public let leftPercent: Int?
    public let rightPercent: Int?
    public let casePercent: Int?
    public let isCharging: Bool?

    public init(
        id: String, name: String, percent: Int, category: String = "Bluetooth",
        leftPercent: Int? = nil, rightPercent: Int? = nil, casePercent: Int? = nil,
        isCharging: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.percent = percent
        self.category = category
        self.leftPercent = leftPercent
        self.rightPercent = rightPercent
        self.casePercent = casePercent
        self.isCharging = isCharging
    }
}

