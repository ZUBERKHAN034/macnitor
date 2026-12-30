import AppKit
import SwiftUI
import MetricsKit

/// Static hardware facts are loaded once per presentation.
private struct DeviceInformation {
    let model: String
    let chip: String
    let cores: Int
    let memory: Double
    let version: String

    static func read() -> Self {
        let process = ProcessInfo.processInfo
        return Self(
            model: systemString("hw.model") ?? "–",
            chip: systemString("machdep.cpu.brand_string") ?? "–",
            cores: process.processorCount,
            memory: Double(process.physicalMemory),
            version: DashboardFormat.systemVersion(process.operatingSystemVersion)
        )
    }

    private static func systemString(_ key: String) -> String? {
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname(key, &bytes, &size, nil, 0) == 0 else { return nil }
        let value = String(cString: bytes)
        return value.isEmpty ? nil : value
    }
}

struct DeviceDetailView: View {
    @Bindable var model: AppModel
    @State private var visibilitySource = UUID()
    let accent: Color
    let isLaptop: Bool
    @State private var information: DeviceInformation?

    private static let systemInformationURL = NSWorkspace.shared.urlForApplication(
        withBundleIdentifier: "com.apple.SystemProfiler"
    )

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: isLaptop ? "laptopcomputer" : "desktopcomputer")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accent)
                        .frame(width: 30, height: 30)
                        .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityHidden(true)
                    Text(DeviceCardName.localized).font(.system(size: 13, weight: .semibold))
                }
                if model.supportsSensorDetails {
                    DeviceSensorDetailsView(model: model)
                }
                MetricDetailSection(title: String(localized: "device.hardware", defaultValue: "Hardware")) {
                    row(String(localized: "device.model", defaultValue: "Model"), information?.model ?? "–")
                    row(String(localized: "device.chip", defaultValue: "Chip"), information?.chip ?? "–")
                    Divider()
                    MetricDetailFacts(rows: [
                        (String(localized: "cpu.cores", defaultValue: "Cores"), information.map { String($0.cores) } ?? "–"),
                        (MetricID.memory.localizedName, information.map { MetricFormat.bytes($0.memory) } ?? "–")
                    ])
                }
                MetricDetailSection(title: String(localized: "device.system", defaultValue: "System")) {
                    row("macOS", information?.version ?? "–")
                    TimelineView(.periodic(from: .now, by: 60)) { _ in
                        row(String(localized: "cpu.uptime", defaultValue: "Uptime"),
                            DashboardFormat.uptime(SystemUptime.sinceBoot))
                    }
                }
                if let url = Self.systemInformationURL {
                    Button {
                        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                    } label: {
                        Label(String(localized: "device.openSystemInformation", defaultValue: "Open System Information"), systemImage: "info.circle")
                    }
                    .buttonStyle(.borderless).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .frame(maxHeight: 560)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { model.setDeviceDetailVisible(true, source: visibilitySource) }
        .onDisappear { model.setDeviceDetailVisible(false, source: visibilitySource) }
        .task {
            if information == nil { information = DeviceInformation.read() }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value).monospacedDigit().multilineTextAlignment(.trailing).textSelection(.enabled)
        }
        .font(.system(size: 12))
        .accessibilityElement(children: .combine)
    }
}
