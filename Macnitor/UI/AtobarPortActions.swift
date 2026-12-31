// Adapted from Atobar (GPL-3.0-only), revision df6e2127a24eabc451a771548c1291d9a08e2566.
// See ThirdParty/Atobar for the complete source and license.
// Changes: namespacing; local-process actions only; unknown executables are excluded.
import Foundation
#if os(macOS)
import Darwin
#endif

/// A process an action is aimed at, pinned by PID and start time.
public struct AtobarProcessTarget: Equatable, Sendable {
    public let pid: Int32
    public let startTime: UInt64
    public let uid: UInt32
    public let executablePath: String?
    public let bundleIdentifier: String?

    public init(pid: Int32, startTime: UInt64, uid: UInt32, executablePath: String?, bundleIdentifier: String?) {
        self.pid = pid
        self.startTime = startTime
        self.uid = uid
        self.executablePath = executablePath
        self.bundleIdentifier = bundleIdentifier
    }
}

/// The single gate every Stop/Quit action goes through.
public enum AtobarProcessActionPolicy {
    public static let protectedBundleIDs: Set<String> = [
        "com.apple.finder",
        "com.apple.dock",
        "com.apple.SystemUIServer",
        "com.apple.WindowManager",
        "com.apple.loginwindow",
        "com.apple.controlcenter",
        "com.apple.Spotlight",
        "com.apple.notificationcenterui",
    ]

    /// False for: pid <= 1, our own pid, a process owned by someone else (root included),
    /// a protected bundle id, or an executable under /System/.
    public static func allows(_ t: AtobarProcessTarget, ownUID: UInt32 = getuid(), ownPID: Int32 = getpid()) -> Bool {
        guard t.pid > 1, t.pid != ownPID else { return false }
        guard t.uid == ownUID else { return false }
        if let id = t.bundleIdentifier, protectedBundleIDs.contains(id) { return false }
        if let path = t.executablePath, path.hasPrefix("/System/") { return false }
        return true
    }

    /// OS-provided executables: /System/, /usr/ (except /usr/local/), /sbin/, /bin/.
    public static func isSystemExecutable(_ path: String?) -> Bool {
        guard let path else { return false }
        if path.hasPrefix("/usr/local/") { return false }
        return ["/System/", "/usr/", "/sbin/", "/bin/"].contains(where: { path.hasPrefix($0) })
    }
}

public enum AtobarSignalOutcome: Equatable, Sendable {
    case sent, gone, replaced, failed(Int32)
}

/// Sends a signal only if the PID still belongs to the process the user saw.
public struct AtobarProcessSignaller: Sendable {
    private let currentStartTime: @Sendable (Int32) -> UInt64?
    private let send: @Sendable (Int32, Int32) -> Int32

    /// `send(pid, signal)` returns 0 on success, otherwise an errno value.
    public init(currentStartTime: @escaping @Sendable (Int32) -> UInt64? = { AtobarProcessIdentityReader.startTime(pid: $0) },
                send: @escaping @Sendable (Int32, Int32) -> Int32 = { Darwin.kill($0, $1) == 0 ? 0 : errno }) {
        self.currentStartTime = currentStartTime
        self.send = send
    }

    public func signal(_ signal: Int32, to target: AtobarProcessTarget) -> AtobarSignalOutcome {
        // kill(0) and kill(-1) address whole process groups / every process we may signal.
        guard target.pid > 1 else { return .failed(EINVAL) }
        guard let now = currentStartTime(target.pid) else { return .gone }
        guard now == target.startTime else { return .replaced }
        let err = send(target.pid, signal)
        if err == 0 { return .sent }
        return err == ESRCH ? .gone : .failed(err)
    }

    public func isAlive(_ target: AtobarProcessTarget) -> Bool {
        currentStartTime(target.pid) == target.startTime
    }
}

/// One row of the listening-ports card: a scanned listener, or a pinned port nothing listens on.
public struct AtobarPortCardEntry: Identifiable, Equatable, Sendable {
    public let port: UInt16
    /// nil: a pinned port with no listener.
    public let row: AtobarListeningPort?
    public let isPinned: Bool

    public var id: String { row?.id ?? "pin:\(port)" }

    public init(port: UInt16, row: AtobarListeningPort?, isPinned: Bool) {
        self.port = port
        self.row = row
        self.isPinned = isPinned
    }
}

public enum AtobarPinnedPorts {
    /// Pinned ports first, in the order they were pinned, each with all of its listeners (by pid)
    /// or one not-listening entry; then every other listener by port, then pid.
    public static func merge(scan: [AtobarListeningPort], pinned: [UInt16]) -> [AtobarPortCardEntry] {
        let byPort = Dictionary(grouping: scan, by: \.port)
        var seen = Set<UInt16>()
        var out: [AtobarPortCardEntry] = []
        for port in pinned where seen.insert(port).inserted {
            let rows = (byPort[port] ?? []).sorted { $0.pid < $1.pid }
            if rows.isEmpty {
                out.append(AtobarPortCardEntry(port: port, row: nil, isPinned: true))
            } else {
                out += rows.map { AtobarPortCardEntry(port: port, row: $0, isPinned: true) }
            }
        }
        let rest = scan.filter { !seen.contains($0.port) }.sorted { ($0.port, $0.pid) < ($1.port, $1.pid) }
        return out + rest.map { AtobarPortCardEntry(port: $0.port, row: $0, isPinned: false) }
    }

    /// Unpins `port` when pinned, else pins it last.
    public static func toggled(_ pinned: [UInt16], port: UInt16) -> [UInt16] {
        pinned.contains(port) ? pinned.filter { $0 != port } : pinned + [port]
    }
}

// Adapted from ListeningPortPolicy: app helpers, OS services, runtime engines and other users stay protected.
extension AtobarListeningPort {
    var stopTarget: AtobarProcessTarget? {
        guard !isAppHelper, appBundlePath == nil, let executablePath,
              !AtobarProcessActionPolicy.isSystemExecutable(executablePath),
              !["docker", "com.docker", "orbstack", "orb", "colima", "podman", "containerd", "vpnkit", "qemu", "lima"].contains(where: { processName.lowercased().contains($0) }) else { return nil }
        let target = AtobarProcessTarget(pid: pid, startTime: startTime, uid: uid,
            executablePath: executablePath, bundleIdentifier: nil)
        return AtobarProcessActionPolicy.allows(target) ? target : nil
    }
}
