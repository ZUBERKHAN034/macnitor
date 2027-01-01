import Foundation
import Darwin

/// Computes network throughput from the kernel's 64-bit interface counters.
///
/// The cumulative ibytes/obytes counters differenced between two consecutive samples,
/// divided by elapsed time, give the rate. Non-loopback, non-VPN interface deltas are summed.
/// `value` = total (down + up) bytes/s. Detail: down, up, downTotal, upTotal.
///
/// The counters come from `sysctl(NET_RT_IFLIST2)`, whose `if_data64` payload is 64-bit
/// and therefore survives long uptimes. The `getifaddrs` path is kept as a fallback for
/// the rare case where the routing sysctl is unavailable; its `if_data` counters are
/// 32-bit and wrap at ~4 GB; Atobar’s wrap arithmetic preserves small rollover deltas.
public final class NetworkProvider: MetricProvider, @unchecked Sendable {
    public let id: MetricID = .network
    /// One `sysctl` call, and throughput is the module's whole point — it stays on the
    /// base cycle so the menu bar reflects traffic as it happens.
    public let cost: SamplingCost = .light


    private var interfaceTracker = InterfaceCounterTracker()
    private var interfaceSampleTime: Date?
    private var knownInterfaces: Set<String> = []
    private var sessionDown: UInt64 = 0
    private var sessionUp: UInt64 = 0
    public init() {}

    public func sample() -> MetricSample? {
        guard let counters = Self.routingTableCounters() ?? Self.interfaceAddressCounters() else { return nil }
        return makeInterfaceSample(counters, now: Date())
    }

    struct InterfaceCounters {
        let down: UInt64
        let up: UInt64
        var is64Bit = true
    }

    // Atobar's per-interface tracking avoids VPN double-counting and spikes when interfaces appear.
    func makeInterfaceSample(_ counters: [String: InterfaceCounters], now: Date) -> MetricSample? {
        let elapsed = interfaceSampleTime.map { now.timeIntervalSince($0) }
        interfaceSampleTime = now
        var down = 0.0, up = 0.0
        for name in knownInterfaces.subtracting(counters.keys) { interfaceTracker.forget(name: name) }
        knownInterfaces = Set(counters.keys)
        for (name, counter) in counters {
            let step = interfaceTracker.advance(name: name, rx: counter.down, tx: counter.up, is64Bit: counter.is64Bit)
            guard !name.hasPrefix("utun"), !name.hasPrefix("ipsec"), !name.hasPrefix("ppp") else { continue }
            if let elapsed, elapsed > 0 {
                down += Double(step.rxDelta) / elapsed
                up += Double(step.txDelta) / elapsed
            }
            sessionDown &+= step.rxDelta
            sessionUp &+= step.txDelta
        }
        guard let elapsed, elapsed > 0 else { return nil }
        return MetricSample(value: down + up, unit: .bytesPerSecond,
            detail: ["down": down, "up": up, "downTotal": Double(sessionDown), "upTotal": Double(sessionUp)])
    }

    /// 64-bit counters from the routing table (`NET_RT_IFLIST2`).
    private static func routingTableCounters() -> [String: InterfaceCounters]? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var size = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0, size > 0 else {
            return nil
        }

        var buffer = [UInt8](repeating: 0, count: size)
        let read = buffer.withUnsafeMutableBytes { raw -> Bool in
            sysctl(&mib, u_int(mib.count), raw.baseAddress, &size, nil, 0) == 0
        }
        guard read, size > 0 else { return nil }

        var counters: [String: InterfaceCounters] = [:]
        let headerSize = MemoryLayout<if_msghdr>.size

        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + headerSize <= size {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                let length = Int(header.ifm_msglen)
                guard length > 0, offset + length <= size else { break }
                defer { offset += length }

                guard Int32(header.ifm_type) == RTM_IFINFO2,
                      length >= MemoryLayout<if_msghdr2>.size
                else { continue }

                let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                guard message.ifm_flags & IFF_LOOPBACK == 0 else { continue }

                var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                guard if_indextoname(UInt32(message.ifm_index), &name) != nil else { continue }
                counters[String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)] = InterfaceCounters(down: message.ifm_data.ifi_ibytes, up: message.ifm_data.ifi_obytes)
            }
        }
        return counters
    }

    /// 32-bit fallback for systems where the routing sysctl returns nothing.
    private static func interfaceAddressCounters() -> [String: InterfaceCounters]? {
        var counters: [String: InterfaceCounters] = [:]
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return nil }
        defer { freeifaddrs(ifaddrPtr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            let ifa = cur.pointee
            if let addr = ifa.ifa_addr,
               Int32(addr.pointee.sa_family) == AF_LINK,
               ifa.ifa_flags & UInt32(IFF_LOOPBACK) == 0,
               let data = ifa.ifa_data {
                let stats = data.assumingMemoryBound(to: if_data.self).pointee
                counters[String(cString: ifa.ifa_name)] = InterfaceCounters(down: UInt64(stats.ifi_ibytes), up: UInt64(stats.ifi_obytes), is64Bit: false)
            }
            ptr = ifa.ifa_next
        }
        return counters
    }
}
