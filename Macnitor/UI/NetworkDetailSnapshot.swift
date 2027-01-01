import Foundation
@preconcurrency import CoreWLAN
import Darwin

struct NetworkDetailSnapshot: Sendable {
    struct Address: Identifiable, Sendable {
        let interface: String
        let value: String
        var id: String { interface + ":" + value }
    }
    var wifiInterface: String?
    var rssi: Int?
    var linkRate: Double?
    var addresses: [Address] = []
    /// Nil before the first read; the scanner returns only sockets macOS permits this user to inspect.
    var ports: [AtobarListeningPort]?

    /// Called on a utility task only while Network details is open. No DNS or remote requests.
    static func read() -> Self {
        var result = Self()
        if let wifi = CWWiFiClient.shared().interface(), wifi.powerOn() {
            result.wifiInterface = wifi.interfaceName
            let signal = wifi.rssiValue()
            result.rssi = signal < 0 && signal >= -120 ? signal : nil
            let rate = wifi.transmitRate()
            result.linkRate = result.rssi != nil && rate > 0 && rate.isFinite ? rate : nil
        }
        result.addresses = localAddresses()
        result.ports = AtobarListeningPortsScanner().scan()
        return result
    }

    private static func localAddresses() -> [Address] {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return [] }
        defer { freeifaddrs(first) }
        var result: [String: Address] = [:]
        for item in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = item.pointee
            guard let address = interface.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET) || address.pointee.sa_family == UInt8(AF_INET6),
                  interface.ifa_flags & UInt32(IFF_UP) != 0,
                  interface.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let entry = Address(interface: String(cString: interface.ifa_name), value: String(cString: host))
            result[entry.id] = entry
        }
        return result.values.sorted {
            $0.interface == $1.interface ? $0.value < $1.value : $0.interface < $1.interface
        }
    }
}
