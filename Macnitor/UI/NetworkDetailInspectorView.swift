// Adapted from Atobar, https://github.com/loc-dp/atobar
// Upstream revision: df6e2127a24eabc451a771548c1291d9a08e2566
// SPDX-License-Identifier: GPL-3.0-only
// Full upstream sources and license are in ThirdParty/Atobar.
// Changes: local-only diagnostics, Macnitor models/localization, pinned ports and guarded local process actions.
import AppKit
import SwiftUI
import Network

/// Slow, on-demand local diagnostics, isolated from the traffic chart's sample cadence.
struct NetworkDetailInspectorView: View {
    let model: AppModel
    @State private var snapshot: NetworkDetailSnapshot?
    @State private var processIcons: [String: NSImage] = [:]

    var body: some View {
        NetworkDetailCards(snapshot: snapshot, networkName: model.duoBarNetworkName, processIcons: processIcons)
        .task {
            while !Task.isCancelled {
                let next = await Task.detached(priority: .utility) { NetworkDetailSnapshot.read() }.value
                guard !Task.isCancelled else { return }
                var icons: [String: NSImage] = [:]
                for port in next.ports ?? [] {
                    icons[port.id] = processIcons[port.id]
                        ?? port.appBundlePath.map { NSWorkspace.shared.icon(forFile: $0) }
                        ?? NSRunningApplication(processIdentifier: port.pid)?.icon
                        ?? NSWorkspace.shared.icon(forFile: "/usr/bin/true")
                }
                processIcons = icons
                snapshot = next
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }
}

struct NetworkDetailCards: View {
    let snapshot: NetworkDetailSnapshot?
    let networkName: String?
    var processIcons: [String: NSImage] = [:]
    @State private var copiedEndpoint: String?
    @AppStorage("networkDetailPinnedPorts") private var pinnedStorage = ""
    @State private var connectionAvailable: Bool?

    private var pinnedPorts: [UInt16] { pinnedStorage.split(separator: ",").compactMap { UInt16($0) } }
    private func togglePin(_ port: UInt16) {
        pinnedStorage = AtobarPinnedPorts.toggled(pinnedPorts, port: port).map(String.init).joined(separator: ",")
    }


    var body: some View {
        VStack(spacing: 10) {
            AtobarDetail.PopoverCard(title: String(localized: "detail.listeningPorts", defaultValue: "Listening ports"),
                trailing: snapshot?.ports.map { String($0.count) }) {
                if let ports = snapshot?.ports {
                    let entries = AtobarPinnedPorts.merge(scan: ports, pinned: pinnedPorts)
                    if entries.isEmpty {
                        Text(String(localized: "detail.noListeningPorts", defaultValue: "No listening TCP ports."))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    } else {
                        ScrollView {
                            VStack(spacing: 8) {
                                ForEach(entries) { entry in
                                    if let port = entry.row { portRow(port) }
                                    else {
                                        HStack(spacing: 6) {
                                            Text(":\(String(entry.port))").monospacedDigit().fontWeight(.semibold)
                                            Text(String(localized: "detail.notListening", defaultValue: "Not listening")).foregroundStyle(.secondary)
                                            Spacer()
                                            pinButton(entry.port)
                                        }.font(.system(size: 11))
                                    }
                                }
                            }
                        }.frame(height: min(160, CGFloat(entries.count) * 24 - 8))
                    }
                } else {
                    Text(snapshot == nil ? String(localized: "state.collecting", defaultValue: "Collecting")
                         : String(localized: "detail.portsUnavailable", defaultValue: "Port information is unavailable."))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Text(String(localized: "detail.portsNote", defaultValue: "Shows TCP ports opened by your user account."))
                    .font(.system(size: 9)).foregroundStyle(.secondary)
            }
            if let interface = snapshot?.wifiInterface {
                AtobarDetail.PopoverCard(title: String(localized: "Wi-Fi")) {
                    fact(String(localized: "module.network", defaultValue: "Network"), networkName ?? "–")
                    HStack {
                        Text(String(localized: "detail.signal", defaultValue: "Signal")).foregroundStyle(.secondary)
                        Spacer()
                        if let rssi = snapshot?.rssi {
                            Circle().fill(rssi >= -70 ? Color.green : .orange).frame(width: 5, height: 5)
                            Text(signalLabel(rssi)).foregroundStyle(rssi >= -70 ? Color.green : .orange)
                            Text("\(rssi) dBm").monospacedDigit().foregroundStyle(.secondary)
                        } else { Text("–") }
                    }.font(.system(size: 11))
                    fact(String(localized: "detail.linkRate", defaultValue: "Link rate"), snapshot?.linkRate.map { String(format: "%.0f Mbps", $0) } ?? "–")
                    fact(String(localized: "detail.interface", defaultValue: "Interface"), interface)
                }
            }
            AtobarDetail.PopoverCard(title: String(localized: "detail.connection", defaultValue: "Connection")) {
                HStack {
                    Text(String(localized: "detail.connectionStatus", defaultValue: "Status")).foregroundStyle(.secondary)
                    Spacer()
                    Text(connectionAvailable.map { $0
                        ? String(localized: "detail.connected", defaultValue: "Connected")
                        : String(localized: "detail.offline", defaultValue: "Offline") } ?? "–")
                        .foregroundStyle(connectionAvailable == true ? Color.green : .secondary)
                }.font(.system(size: 11))
                if let snapshot {
                    if snapshot.addresses.isEmpty {
                        Text(String(localized: "detail.noLocalAddress", defaultValue: "No active local address."))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    ForEach(snapshot.addresses) { address in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(address.interface).font(.system(size: 10)).foregroundStyle(.secondary)
                                Spacer()
                                copyButton(address.value)
                            }
                            Text(address.value).font(.system(size: 11, weight: .medium)).monospacedDigit()
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } else {
                    Text(String(localized: "state.collecting", defaultValue: "Collecting")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .task {
            let monitor = NWPathMonitor()
            let updates = AsyncStream<Bool> { continuation in
                monitor.pathUpdateHandler = { continuation.yield($0.status == .satisfied) }
                continuation.onTermination = { _ in monitor.cancel() }
                monitor.start(queue: DispatchQueue.global(qos: .utility))
            }
            defer { monitor.cancel() }
            for await connected in updates {
                guard !Task.isCancelled else { break }
                connectionAvailable = connected
            }
        }
    }

    // PortRow from Atobar, with Stop in the context menu to keep the compact row readable.
    private func portRow(_ port: AtobarListeningPort) -> some View {
        HStack(spacing: 6) {
            if let icon = processIcons[port.id] {
                Image(nsImage: icon).resizable().frame(width: 16, height: 16)
            }
            Text(":\(String(port.port))").font(.system(size: 11, weight: .semibold).monospacedDigit())
            Text(port.processName).font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
            Text(scopeText(port.scope))
                .font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                .padding(.horizontal, 5).padding(.vertical, 2).background(.primary.opacity(0.07), in: Capsule())
            Spacer(minLength: 4)
            Button {
                if let url = URL(string: "http://localhost:\(port.port)") { NSWorkspace.shared.open(url) }
            } label: {
                Image(systemName: "arrow.up.right.square")
            }
            .help(String(localized: "detail.openInBrowser", defaultValue: "Open in browser"))
            .accessibilityLabel(String(localized: "detail.openInBrowser", defaultValue: "Open in browser"))
            copyButton(String(port.port), title: String(localized: "detail.copyPort", defaultValue: "Copy port"))
            pinButton(port.port)
        }
        .buttonStyle(.borderless).foregroundStyle(.primary)
        .contextMenu {
            if let target = port.stopTarget {
                Button(String(localized: "detail.stopProcess", defaultValue: "Stop process"), role: .destructive) {
                    stop(port, target: target)
                }
            }
        }
        .help("\(port.processName) · PID \(port.pid) · \(scopeText(port.scope))")
    }

    private func pinButton(_ port: UInt16) -> some View {
        let pinned = pinnedPorts.contains(port)
        let title = pinned ? String(localized: "detail.unpinPort", defaultValue: "Unpin port")
            : String(localized: "detail.pinPort", defaultValue: "Pin port")
        return Button { togglePin(port) } label: {
            Image(systemName: pinned ? "pin.fill" : "pin").foregroundStyle(.orange)
        }.buttonStyle(.plain).help(title).accessibilityLabel(title)
    }

    private func stop(_ port: AtobarListeningPort, target: AtobarProcessTarget) {
        guard AtobarProcessActionPolicy.allows(target) else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "detail.stopProcess", defaultValue: "Stop process")
        alert.informativeText = "\(port.processName) · PID \(port.pid) · :\(String(port.port))"
        alert.addButton(withTitle: String(localized: "detail.stopProcess", defaultValue: "Stop process"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        switch AtobarProcessSignaller().signal(SIGTERM, to: target) {
        case .sent, .gone, .replaced:
            break
        case .failed:
            let error = NSAlert()
            error.messageText = String(localized: "detail.stopFailed", defaultValue: "Could not stop this process.")
            error.runModal()
        }
    }

    private func scopeText(_ scope: AtobarBindScope) -> String {
        switch scope {
        case .localhost: return "localhost"
        case .all: return String(localized: "detail.allInterfaces", defaultValue: "all interfaces")
        case .specific(let address): return address
        }
    }

    private func copyButton(_ value: String, title: String = String(localized: "detail.copyAddress", defaultValue: "Copy address")) -> some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value, forType: .string)
            copiedEndpoint = value
        } label: {
            Image(systemName: copiedEndpoint == value ? "checkmark" : "doc.on.doc")
                .foregroundStyle(.orange).font(.system(size: 11))
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }

    private func fact(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).fontWeight(.medium).monospacedDigit().multilineTextAlignment(.trailing).textSelection(.enabled)
        }.font(.system(size: 11))
    }

    private func signalLabel(_ rssi: Int) -> String {
        if rssi >= -60 { return String(localized: "detail.signalExcellent", defaultValue: "Excellent") }
        if rssi >= -70 { return String(localized: "detail.signalGood", defaultValue: "Good") }
        if rssi >= -80 { return String(localized: "detail.signalFair", defaultValue: "Fair") }
        return String(localized: "detail.signalWeak", defaultValue: "Weak")
    }
}
