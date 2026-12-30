import AppKit
import Darwin
import SwiftUI
import MetricsKit

/// One row of the "top processes" list.
struct TopProcessEntry: Identifiable, Equatable, Sendable {
    let pid: Int
    let name: String
    /// %CPU, resident MB, or disk bytes per second, depending on the list.
    let value: Double

    var id: Int { pid }
}

/// Samples the heaviest processes on demand via `/bin/ps` (spawned only while a
/// popover with the list is open — not part of the periodic engine sampling).
enum TopProcesses {
    enum Mode {
        case cpu, memory, disk
    }

    static func sample(_ mode: Mode, limit: Int = 6) async -> [TopProcessEntry] {
        let sortFlag = mode == .cpu ? "-r" : "-m"
        let column = mode == .cpu ? "pcpu" : "rss"
        guard let output = await run("/bin/ps", ["-Aceo", "pid=,\(column)=,comm=", sortFlag])
        else { return [] }

        return output.split(separator: "\n").prefix(limit).compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3,
                  let pid = Int(parts[0]),
                  let raw = Double(parts[1])
            else { return nil }
            let name = String(parts[2])
            // rss is KB → MB for display.
            let value = mode == .cpu ? raw : raw / 1024
            return TopProcessEntry(pid: pid, name: name, value: value)
        }
    }

    struct DiskReading: Sendable {
        let pid: Int
        let name: String
        let startTime: UInt64
        let bytes: Double
    }

    /// Read process counters only while the disk detail list is visible.
    static func diskCounters() async -> [Int: DiskReading] {
        guard let output = await run("/bin/ps", ["-Aceo", "pid=,comm="]) else { return [:] }
        return await Task.detached(priority: .utility) {
            var readings: [Int: DiskReading] = [:]
            for line in output.split(separator: "\n") {
                let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
                guard parts.count == 2, let pid = Int(parts[0]) else { continue }
                var info = rusage_info_v4()
                let result = withUnsafeMutablePointer(to: &info) { pointer in
                    pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                        proc_pid_rusage(pid_t(pid), RUSAGE_INFO_V4, $0)
                    }
                }
                guard result == 0 else { continue }
                readings[pid] = DiskReading(pid: pid, name: String(parts[1]), startTime: info.ri_proc_start_abstime,
                    bytes: Double(info.ri_diskio_bytesread) + Double(info.ri_diskio_byteswritten))
            }
            return readings
        }.value
    }

    static func diskRates(current: [Int: DiskReading], previous: [Int: DiskReading], elapsed: TimeInterval) -> [TopProcessEntry] {
        guard elapsed > 0, elapsed.isFinite else { return [] }
        return current.values.compactMap { reading -> TopProcessEntry? in
            guard let old = previous[reading.pid], old.startTime == reading.startTime,
                  reading.bytes.isFinite, old.bytes.isFinite, reading.bytes >= old.bytes else { return nil }
            return TopProcessEntry(pid: reading.pid, name: reading.name, value: (reading.bytes - old.bytes) / elapsed)
        }.sorted { $0.value == $1.value ? $0.pid < $1.pid : $0.value > $1.value }
    }

    @MainActor
    static func openActivityMonitor(for mode: Mode) {
        ActivityMonitorLauncher.open(tab: mode == .cpu ? .cpu : mode == .disk ? .disk : .memory)
    }

    private static func run(_ path: String, _ arguments: [String]) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = arguments
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = Pipe()
                do {
                    try process.run()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    continuation.resume(returning: String(data: data, encoding: .utf8))
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

/// Atobar-style process rows using Macnitor's on-demand process sampler.
struct TopProcessesView: View {
    let mode: TopProcesses.Mode
    var accent: Color
    @State private var entries: [TopProcessEntry] = []
    @State private var icons: [Int: NSImage] = [:]
    @State private var history: [Int: [Double]] = [:]
    @State private var showsSearch = false
    @State private var query = ""

    private func formattedValue(_ value: Double) -> String {
        switch mode {
        case .cpu: return String(format: "%.1f%%", value)
        case .memory: return String(format: "%.0f MB", value)
        case .disk: return MetricFormat.bytesPerSecond(value)
        }
    }

    private var visibleEntries: [TopProcessEntry] {
        let filtered = query.isEmpty ? entries : entries.filter {
            $0.name.localizedCaseInsensitiveContains(query)
        }
        return Array(filtered.prefix(showsSearch ? 20 : 6))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text((mode == .disk ? String(localized: "detail.diskProcesses", defaultValue: "Top processes by disk activity") : String(localized: "Top processes")).uppercased())
                    .font(.system(size: 10, weight: .semibold)).tracking(0.5)
                Spacer()
                Button {
                    showsSearch.toggle()
                    if !showsSearch { query = "" }
                } label: {
                    Image(systemName: "magnifyingglass")
                }.buttonStyle(.plain)
                    .help(String(localized: "detail.searchProcesses", defaultValue: "Search processes"))
                Text(mode == .cpu ? "CPU" : mode == .disk ? "" : MetricID.memory.localizedName)
                    .font(.system(size: 10, weight: .medium))
            }.foregroundStyle(.secondary)
            if showsSearch {
                TextField(String(localized: "detail.searchProcesses", defaultValue: "Search processes"), text: $query)
                    .textFieldStyle(.roundedBorder)
            }
            VStack(spacing: 4) {
                if visibleEntries.isEmpty {
                    Text(entries.isEmpty ? String(localized: "state.collecting", defaultValue: "Collecting") : String(localized: "detail.noProcesses", defaultValue: "No matching processes"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(visibleEntries) { entry in
                    Button { TopProcesses.openActivityMonitor(for: mode) } label: {
                        HStack(spacing: 7) {
                            if let icon = icons[entry.pid] {
                                Image(nsImage: icon).resizable().frame(width: 14, height: 14).accessibilityHidden(true)
                            }
                            Text((entry.name as NSString).lastPathComponent)
                                .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                            AtobarDetail.Sparkline(values: history[entry.pid] ?? [], color: accent, filled: false, fromZero: mode == .cpu)
                                .frame(width: 40, height: 13).accessibilityHidden(true)
                            Text(formattedValue(entry.value))
                                .fontWeight(.semibold).monospacedDigit().foregroundStyle(.secondary)
                                .frame(width: 61, alignment: .trailing)
                        }
                        .font(.system(size: 11)).padding(.horizontal, 6).frame(height: 22)
                        .background(alignment: .leading) {
                            GeometryReader { geometry in
                                RoundedRectangle(cornerRadius: 4).fill(accent.opacity(0.12))
                                    .frame(width: geometry.size.width * min(max(entry.value / max(entries.first?.value ?? 1, 1), 0), 1))
                            }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .help(String(localized: "topProcs.open", defaultValue: "Open Activity Monitor"))
                }
            }.frame(minHeight: 6 * 22 + 5 * 4, alignment: .top)
        }
        .task(id: showsSearch) {
            var previousDisk: [Int: TopProcesses.DiskReading] = [:]
            var previousTime: TimeInterval?
            while !Task.isCancelled {
                let fresh: [TopProcessEntry]
                if mode == .disk {
                    let counters = await TopProcesses.diskCounters()
                    let now = ProcessInfo.processInfo.systemUptime
                    fresh = Array(TopProcesses.diskRates(current: counters, previous: previousDisk,
                        elapsed: previousTime.map { now - $0 } ?? 0).prefix(showsSearch ? 64 : 6))
                    previousDisk = counters
                    previousTime = now
                } else {
                    fresh = await TopProcesses.sample(mode, limit: showsSearch ? 64 : 6)
                }
                guard !Task.isCancelled else { return }
                entries = fresh
                icons = Dictionary(uniqueKeysWithValues: fresh.map {
                    ($0.pid, icons[$0.pid] ?? NSRunningApplication(processIdentifier: pid_t($0.pid))?.icon
                     ?? NSWorkspace.shared.icon(for: .applicationBundle))
                })
                history = Dictionary(uniqueKeysWithValues: fresh.map {
                    ($0.pid, Array(((history[$0.pid] ?? []) + [$0.value]).suffix(30)))
                })
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }
}
