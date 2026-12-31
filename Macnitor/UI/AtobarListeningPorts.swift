// Adapted from Atobar, https://github.com/loc-dp/atobar
// Upstream revision: df6e2127a24eabc451a771548c1291d9a08e2566
// SPDX-License-Identifier: GPL-3.0-only
// Full upstream sources and license are in ThirdParty/Atobar.
// Changes: namespaced types; project/Docker enrichment omitted; PID listing included.
import Foundation
#if os(macOS)
import Darwin
#endif

/// One listening TCP socket as read from the kernel, before processes are resolved.
public struct AtobarRawListener: Equatable, Sendable {
    public let pid: Int32
    public let port: UInt16
    public let address: String
    public let isIPv6: Bool

    public init(pid: Int32, port: UInt16, address: String, isIPv6: Bool) {
        self.pid = pid
        self.port = port
        self.address = address
        self.isIPv6 = isIPv6
    }
}

/// Pure logic behind `AtobarListeningPortsScanner`.
public enum AtobarListeningPortMath {
    /// libproc stores the port in network byte order in the low 16 bits of an Int32.
    public static func hostPort(fromNetworkOrder raw: Int32) -> UInt16 {
        UInt16(bigEndian: UInt16(truncatingIfNeeded: raw))
    }

    public static func scope(forAddress address: String) -> AtobarBindScope {
        switch address {
        case "::1": return .localhost
        case "0.0.0.0", "::": return .all
        default: return address.hasPrefix("127.") ? .localhost : .specific(address)
        }
    }

    /// One row per (pid, port): a dual-stack listener appears as an IPv4 and an IPv6 socket, and the
    /// widest scope wins. Listeners whose process is gone are dropped. Sorted by port, then pid.
    public static func merge(
        _ raw: [AtobarRawListener],
        identity: (Int32) -> (name: String, AtobarProcessIdentity)?
    ) -> [AtobarListeningPort] {
        struct Key: Hashable { let pid: Int32; let port: UInt16 }
        var widest: [Key: AtobarBindScope] = [:]
        for listener in raw {
            let scope = scope(forAddress: listener.address)
            let key = Key(pid: listener.pid, port: listener.port)
            if let existing = widest[key], rank(existing) >= rank(scope) { continue }
            widest[key] = scope
        }

        var identities: [Int32: (name: String, AtobarProcessIdentity)?] = [:]
        var rows: [AtobarListeningPort] = []
        for (key, scope) in widest {
            if identities[key.pid] == nil { identities[key.pid] = .some(identity(key.pid)) }
            guard let resolved = identities[key.pid] ?? nil else { continue }
            let path = resolved.1.path
            rows.append(AtobarListeningPort(
                port: key.port,
                pid: key.pid,
                processName: resolved.name,
                startTime: resolved.1.startTime,
                uid: resolved.1.uid,
                executablePath: path,
                scope: scope,
                appBundlePath: path.flatMap(AtobarProcessAppResolver.outermostBundle(forExecutable:)),
                isAppHelper: path.flatMap(AtobarProcessAppResolver.helperBundle(forExecutable:)) != nil
            ))
        }
        return rows.sorted { ($0.port, $0.pid) < ($1.port, $1.pid) }
    }

    private static func rank(_ scope: AtobarBindScope) -> Int {
        switch scope {
        case .localhost: return 0
        case .specific: return 1
        case .all: return 2
        }
    }
}

public protocol AtobarListeningPortsScanning: Sendable {
    func scan() -> [AtobarListeningPort]
}

/// Lists the current user's listening TCP sockets through libproc, without root.
public final class AtobarListeningPortsScanner: AtobarListeningPortsScanning {

    public init() {}

    public func scan() -> [AtobarListeningPort] {
        let uid = getuid()
        var raw: [AtobarRawListener] = []
        for pid in Self.listPIDs() {
            var bsd = proc_bsdshortinfo()
            let bsdSize = Int32(MemoryLayout<proc_bsdshortinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &bsd, bsdSize) == bsdSize,
                  bsd.pbsi_uid == uid else { continue }
            raw += Self.listeners(pid: pid)
        }
        let rows = AtobarListeningPortMath.merge(raw) { pid in
            guard let identity = AtobarProcessIdentityReader.read(pid: pid), identity.uid == uid else { return nil }
            return (Self.name(pid: pid, path: identity.path), identity)
        }
        return rows
    }

    static func listPIDs() -> [Int32] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        // The kernel fills the buffer in ascending PID order and stops when it is full, so a buffer that is
        // too small drops the newest processes. The estimate is only a start: grow until the answer fits.
        var capacity = max(Int(estimate) * 2 + 256, 1024)
        while true {
            var pids = [Int32](repeating: 0, count: capacity)
            // proc_listallpids returns a pid count (libproc already divided the byte count), not bytes.
            let returned = proc_listallpids(&pids, Int32(capacity * MemoryLayout<Int32>.size))
            guard returned > 0 else { return [] }
            if Int(returned) >= capacity, capacity < 1 << 20 {
                capacity *= 2
                continue
            }
            return pids[0..<min(capacity, Int(returned))].filter { $0 > 0 }
        }
    }

    private static func listeners(pid: Int32) -> [AtobarRawListener] {
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.size
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / stride + 16)
        let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * stride))
        guard got > 0 else { return [] }

        var out: [AtobarRawListener] = []
        for fd in fds.prefix(Int(got) / stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
                  info.psi.soi_kind == SOCKINFO_TCP else { continue }
            let tcp = info.psi.soi_proto.pri_tcp
            guard tcp.tcpsi_state == TSI_S_LISTEN else { continue }
            let ini = tcp.tcpsi_ini
            let isIPv4 = ini.insi_vflag & UInt8(INI_IPV4) != 0
            var address = ini.insi_laddr
            guard let text = isIPv4
                ? format(&address.ina_46.i46a_addr4, family: AF_INET)
                : format(&address.ina_6, family: AF_INET6) else { continue }
            out.append(AtobarRawListener(
                pid: pid,
                port: AtobarListeningPortMath.hostPort(fromNetworkOrder: ini.insi_lport),
                address: text,
                isIPv6: !isIPv4
            ))
        }
        return out
    }

    /// `address` is always a plain C address struct (`in_addr` or `in6_addr`).
    private static func format<T>(_ address: inout T, family: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        let ok = withUnsafeBytes(of: &address) { raw in
            inet_ntop(family, raw.baseAddress, &buffer, socklen_t(buffer.count)) != nil
        }
        return ok ? String(cString: buffer) : nil
    }

    private static func name(pid: Int32, path: String?) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        if proc_name(pid, &buffer, UInt32(buffer.count)) > 0 {
            let name = String(cString: buffer)
            if !name.isEmpty { return name }
        }
        return path.map { ($0 as NSString).lastPathComponent } ?? "pid \(pid)"
    }
}

public enum AtobarBindScope: Codable, Equatable, Sendable {
    case localhost
    case all
    case specific(String)
}

public struct AtobarListeningPort: Identifiable, Codable, Equatable, Sendable {
    public var id: String { "\(pid):\(port)" }
    public let port: UInt16
    public let pid: Int32
    public let processName: String
    public let startTime: UInt64
    public let uid: UInt32
    public let executablePath: String?
    public let scope: AtobarBindScope
    /// Outermost `.app` of the executable (for the icon); nil for a plain command-line tool.
    public let appBundlePath: String?
    /// The executable is one of the app's own helpers, not the app itself.
    public let isAppHelper: Bool
}
import Foundation
#if os(macOS)
import Darwin
#endif

/// A process as identified at one moment. `startTime` (Mach absolute time) distinguishes a
/// process from a later one that reuses the same PID.
public struct AtobarProcessIdentity: Equatable, Sendable {
    public let pid: Int32
    public let startTime: UInt64
    public let uid: UInt32
    public let path: String?

    public init(pid: Int32, startTime: UInt64, uid: UInt32, path: String?) {
        self.pid = pid
        self.startTime = startTime
        self.uid = uid
        self.path = path
    }
}

public enum AtobarProcessIdentityReader {
    /// Start time, owner and executable path of `pid`; nil when the process is gone.
    public static func read(pid: Int32) -> AtobarProcessIdentity? {
        guard pid > 0, let start = startTime(pid: pid) else { return nil }
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        let got = withUnsafeMutablePointer(to: &info) {
            proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, $0, size)
        }
        guard got == size else { return nil }
        return AtobarProcessIdentity(pid: pid, startTime: start, uid: info.pbsi_uid, path: executablePath(pid: pid))
    }

    /// Same source as `ProcessRawSample.startTime`: `ri_proc_start_abstime`.
    public static func startTime(pid: Int32) -> UInt64? {
        guard pid > 0 else { return nil }
        var rusage = rusage_info_v4()
        let kr = withUnsafeMutablePointer(to: &rusage) { ptr -> Int32 in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rPtr in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, rPtr)
            }
        }
        return kr == 0 ? rusage.ri_proc_start_abstime : nil
    }

    private static func executablePath(pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }
}
public enum AtobarProcessAppResolver {
    /// Locations inside an app bundle that hold its own helper executables.
    public static let helperPrefixes = [
        "Contents/MacOS/", "Contents/Frameworks/", "Contents/Helpers/",
        "Contents/XPCServices/", "Contents/Library/LoginItems/",
    ]

    /// The outermost enclosing `.app` directory of `path`, or nil when not inside a bundle.
    public static func outermostBundle(forExecutable path: String) -> String? {
        var url = URL(fileURLWithPath: path)
        var outermost: URL?
        while url.path != "/" {
            if url.pathExtension == "app" { outermost = url }
            url.deleteLastPathComponent()
        }
        return outermost?.path
    }

    /// The outermost bundle, but only when the executable sits in one of the bundle's helper
    /// locations. Tools merely stored inside an app (Resources, Developer toolchains) give nil.
    /// So does a `.app` that lies inside a `.framework` with no `.app` around it (Homebrew and
    /// python.org framework builds run from `Python.framework/.../Python.app`): it is part of a
    /// framework, not an app. Chrome's helper apps sit inside a framework inside Chrome.app,
    /// whose outermost bundle is Chrome.app, so they still fold into Chrome.
    public static func helperBundle(forExecutable path: String) -> String? {
        guard let bundle = outermostBundle(forExecutable: path) else { return nil }
        if URL(fileURLWithPath: bundle).pathComponents.contains(where: { $0.hasSuffix(".framework") }) { return nil }
        let prefix = bundle + "/"
        guard path.hasPrefix(prefix) else { return nil }
        let relative = String(path.dropFirst(prefix.count))
        return helperPrefixes.contains(where: { relative.hasPrefix($0) }) ? bundle : nil
    }

}
