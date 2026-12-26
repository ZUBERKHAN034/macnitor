import SwiftUI
import MetricsKit

/// The detail popover shown when a menu bar item is clicked.
struct DetailPopoverView: View {
    @Bindable var model: AppModel
    let moduleID: MetricID
    var showsGlobalActions = true
    var honorsEnabledState = false
    /// Where this detail's "Enable" puts a module that is currently off. The surface
    /// decides, because the answer is wherever the reader already is: a detail opened
    /// inside the Dashboard brings the module back as a card, not as a menu bar item
    /// somewhere behind the popover they are looking at.
    var recoveryPlacement: MenuBarPlacement = .ownItems
    /// Outer width, padding included. The dashboard hosts this view at its own width.
    var width: CGFloat = 340
    /// Set for standalone menu-bar detail popovers. Detail windows leave this unset.
    var dashboardAppearance: DashboardAppearance?
    var dashboardBackgroundOpacity = DashboardAppearance.defaultBackgroundOpacity
    @State private var copyConfirmationVisible = false
    @State private var visibilitySource = UUID()
    @State private var selectedProcessor: MetricID = .cpu

    private var detailTint: Color { MetricDetailPalette.color(moduleID) }

    private var sample: MetricSample? { model.latest[moduleID] }
    private var state: MetricDataState {
        model.metricState(
            for: moduleID,
            isEnabled: honorsEnabledState ? nil : true
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 10) {
                    if sample == nil {
                        MetricEmptyState(state: state, actionTitle: recoveryActionTitle, action: recoveryAction)
                    } else {
                        if state != .live {
                            InlineNotice(state: state, actionTitle: recoveryActionTitle, action: recoveryAction)
                        }
                        metricContent
                    }
                }
                .padding(.bottom, 2)
            }
            .scrollIndicators(.hidden)
            .frame(maxHeight: 470)
            .fixedSize(horizontal: false, vertical: true)
            if !contextualActions.isEmpty {
                contextualActionButtons
            }
            if showsGlobalActions {
                Divider()
                footer
            }
        }
        .padding(12)
        .frame(width: width)
        .background {
            if let dashboardAppearance {
                DashboardCardBackground(fillOpacity: dashboardBackgroundOpacity, appearance: dashboardAppearance)
            }
        }
        .onAppear { model.setGPUDetailVisible(moduleID == .cpu && model.supportsGPUDetails, source: visibilitySource) }
        .onChange(of: moduleID) { _, id in
            selectedProcessor = .cpu
            model.setGPUDetailVisible(id == .cpu && model.supportsGPUDetails, source: visibilitySource)
        }
        .onDisappear { model.setGPUDetailVisible(false, source: visibilitySource) }
    }

    private var usageTitle: String {
        String(localized: "detail.usage", defaultValue: "Usage")
    }

    @ViewBuilder
    private var metricContent: some View {
        switch moduleID {
        case .cpu, .gpu:
            MetricDetailSection(title: usageTitle) {
                if moduleID == .cpu, model.supportsGPUDetails { processorTiles }
                if selectedProcessor == .gpu, model.metricState(for: .gpu, isEnabled: true) != .live {
                    MetricStatusBadge(state: model.metricState(for: .gpu, isEnabled: true))
                }
                historyChart(moduleID == .cpu ? selectedProcessor : moduleID)
                MetricDetailFacts(rows: selectedProcessor == .gpu ? gpuRows : Array(rows.prefix(3)), columns: 3)
            }
            if moduleID == .cpu {
                if !coreValues.isEmpty {
                    MetricDetailSection(title: String(localized: "cpu.cores", defaultValue: "Cores"),
                                        value: "\(coreValues.count)") {
                        VStack(spacing: 4) {
                            CoreBarsView(values: coreValues, accent: detailTint).frame(height: 38)
                            HStack(spacing: 4) {
                                ForEach(coreValues.indices, id: \.self) { index in
                                    Text("\(index + 1)").font(.system(size: 8)).foregroundStyle(.tertiary)
                                        .frame(maxWidth: .infinity)
                                }
                            }
                        }
                    }
                }

                processSection
            }
        case .memory:
            MetricDetailSection(title: String(localized: "detail.composition", defaultValue: "Composition")) {
                memoryComposition
                MetricDetailFacts(rows: Array(rows.prefix(6)), columns: 3)
            }
            MetricDetailSection(title: usageTitle) {
                historyChart(.memory)
                MetricDetailFacts(rows: Array(rows.dropFirst(6)), columns: 2)
            }
            processSection
        case .disk:
            if sample?.detail["readRate"] != nil || sample?.detail["writeRate"] != nil {
                MetricDetailSection(title: String(localized: "detail.activity", defaultValue: "Activity")) {
                    ratePanel(String(localized: "disk.read", defaultValue: "Read"), key: "readRate", color: detailTint)
                    Divider()
                    ratePanel(String(localized: "disk.write", defaultValue: "Write"), key: "writeRate", color: .orange)
                }
            }
            MetricDetailSection(title: String(localized: "detail.capacity", defaultValue: "Capacity")) {
                CapacityBarView(
                    used: sample?.detail["used"] ?? 0,
                    purgeable: sample?.detail["purgeable"] ?? 0,
                    total: sample?.detail["total"] ?? 0,
                    accent: detailTint
                )
                MetricDetailFacts(rows: diskCapacityRows, columns: 3)
                if let purgeable = sample?.detail["purgeable"], purgeable > 0 {
                    fact(String(localized: "disk.purgeable", defaultValue: "Purgeable"), MetricFormat.storageBytes(purgeable))
                }
            }
        case .network:
            MetricDetailSection(title: String(localized: "detail.activity", defaultValue: "Activity")) {
                ratePanel(String(localized: "net.down", defaultValue: "Download"), key: "down", color: detailTint)
                Divider()
                ratePanel(String(localized: "net.up", defaultValue: "Upload"), key: "up", color: .orange)
            }
            MetricDetailSection(title: String(localized: "detail.connection", defaultValue: "Connection")) {
                if let name = model.duoBarNetworkName, !name.isEmpty {
                    fact(String(localized: "Wi-Fi"), name)
                }
                ForEach(Array(rows.dropFirst(2)), id: \.0) { fact($0.0, $0.1) }
            }
        case .battery:
            MetricDetailSection {
                HStack(spacing: 12) {
                    batteryGauge
                    VStack(alignment: .leading, spacing: 3) {
                        Text(batteryStatus.estimateLabel ?? batteryStatus.localizedName)
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                        Text(batteryStatus.estimate(in: sample?.detail ?? [:]).map {
                            DashboardFormat.duration(minutes: $0)
                        } ?? (batteryStatus.estimateLabel == nil ? primaryValueString : String(localized: "battery.calculating", defaultValue: "Calculating…")))
                            .font(.system(size: 18, weight: .semibold).monospacedDigit())
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(String(localized: "battery.powerSource", defaultValue: "Power Source"))
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                        Text(batteryStatus == .onBattery ? MetricID.battery.localizedName : String(localized: "battery.powerAdapter", defaultValue: "Power Adapter"))
                            .font(.system(size: 12, weight: .semibold)).multilineTextAlignment(.trailing)
                    }
                }
                if let watts = sample?.detail["powerWatts"] {
                    fact(String(localized: "battery.power", defaultValue: "Power"), String(format: "%.1f W", watts))
                }
            }
            MetricDetailSection(title: MetricID.battery.localizedName) { historyChart(.battery) }
            MetricDetailSection(title: String(localized: "battery.health", defaultValue: "Health")) {
                MetricDetailFacts(rows: rows.filter { $0.0 != String(localized: "battery.status", defaultValue: "Status") && $0.0 != batteryStatus.estimateLabel }, columns: 3)
            }
        case .fans, .sensors:
            MetricDetailSection(title: String(localized: "detail.activity", defaultValue: "Activity")) {
                MetricDetailChart(samples: model.historySamples(moduleID, count: 90), color: detailTint,
                                  floor: moduleID == .fans ? 1000 : 100,
                                  format: { moduleID == .fans ? String(format: "%.0f RPM", $0) : String(format: "%.0f°C", $0) })
            }
            MetricDetailSection { MetricDetailFacts(rows: rows) }
        }
    }

    private var batteryStatus: BatteryPowerStatus {
        BatteryPowerStatus.resolve(sample?.detail ?? [:], isOnBattery: model.isOnBattery)
    }

    private var batteryGauge: some View {
        HStack(spacing: 2) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 6).strokeBorder(.secondary.opacity(0.5), lineWidth: 1.5)
                RoundedRectangle(cornerRadius: 3)
                    .fill(detailTint)
                    .frame(width: 58 * min(max(sample?.value ?? 0, 0), 1))
                    .padding(4)
                if batteryStatus == .charging {
                    Image(systemName: "bolt.fill").font(.system(size: 19, weight: .bold))
                        .foregroundStyle(.primary).frame(maxWidth: .infinity)
                }
            }
            .frame(width: 66, height: 30)
            Capsule().fill(.secondary.opacity(0.5)).frame(width: 3, height: 11)
        }
        .accessibilityHidden(true)
    }

    private var processorTiles: some View {
        HStack(spacing: 6) {
            ForEach([MetricID.cpu, .gpu], id: \.self) { id in
                Button { selectedProcessor = id } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(id.localizedName).font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(selectedProcessor == id ? MetricDetailPalette.color(id) : .secondary)
                        MetricDetailNumber(value: MetricDetailReadings.value(model.latest[id], key: nil) {
                            MetricFormat.percent($0, decimals: 0)
                        }, size: 14)
                        SparklineView(values: model.history(id, count: 30), accent: MetricDetailPalette.color(id), scaleFloor: 1)
                            .frame(height: 12)
                    }
                    .padding(7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(selectedProcessor == id ? MetricDetailPalette.color(id).opacity(0.12) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(alignment: .bottom) {
                        if selectedProcessor == id { Capsule().fill(MetricDetailPalette.color(id)).frame(height: 2).padding(.horizontal, 8) }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selectedProcessor == id ? .isSelected : [])
            }
        }
    }

    private var headerSubtitle: String {
        switch moduleID {
        case .cpu:
            return "\(String(localized: "cpu.cores", defaultValue: "Cores")): \(coreValues.isEmpty ? "–" : String(coreValues.count))"
        case .memory, .disk:
            let format = moduleID == .disk ? MetricFormat.storageBytes : MetricFormat.bytes
            return "\(MetricDetailReadings.value(sample, key: "used", format: format)) / \(MetricDetailReadings.value(sample, key: "total", format: format))"
        case .battery: return batteryStatus.localizedName
        case .network: return model.duoBarNetworkName ?? localAddress?.interface ?? "–"
        case .gpu: return String(localized: "detail.usage", defaultValue: "Usage")
        case .fans, .sensors: return String(localized: "detail.activity", defaultValue: "Activity")
        }
    }

    private var gpuRows: [(String, String)] {
        var result: [(String, String)] = []
        if let memory = model.latest[.gpu]?.detail["inUseMemory"] {
            result.append((String(localized: "gpu.memory", defaultValue: "In-use memory"), MetricFormat.bytes(memory)))
        }
        if let temperature = model.temperature(for: .gpu) {
            result.append((String(localized: "gpu.temperature", defaultValue: "Temperature"), String(format: "%.1f°C", temperature)))
        }
        return result
    }

    private var processSection: some View {
        MetricDetailSection {
            TopProcessesView(mode: moduleID == .cpu ? .cpu : .memory, accent: detailTint)
        }
    }

    private func historyChart(_ id: MetricID) -> some View {
        MetricDetailChart(samples: model.historySamples(id, count: 90), color: MetricDetailPalette.color(id))
    }

    private func ratePanel(_ title: String, key: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Circle().fill(color).frame(width: 6, height: 6).accessibilityHidden(true)
                Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Text(MetricDetailReadings.value(sample, key: key, format: MetricFormat.bytesPerSecond))
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
            }
            MetricDetailChart(samples: model.historySamples(moduleID, count: 90), key: key,
                              color: color, floor: SparklineScale.networkFloor,
                              format: MetricFormat.bytesPerSecond)
        }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 10)
            Text(value).monospacedDigit().multilineTextAlignment(.trailing).textSelection(.enabled)
        }
        .font(.system(size: 11))
    }

    private var memoryComposition: some View {
        let detail = sample?.detail ?? [:]
        let total = max(detail["total"] ?? 0, 1)
        let segments = ["active", "wired", "compressed"]
        return GeometryReader { geometry in
            HStack(spacing: 1) {
                ForEach(Array(segments.enumerated()), id: \.offset) { index, key in
                    Rectangle().fill(detailTint.opacity(1 - Double(index) * 0.25))
                        .frame(width: max(0, geometry.size.width * min(max((detail[key] ?? 0) / total, 0), 1)))
                }
                Spacer(minLength: 0)
            }
            .background(.primary.opacity(0.08))
            .clipShape(Capsule())
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }

    private var coreValues: [Double] {
        guard let detail = sample?.detail else { return [] }
        return (0..<Int(detail["coreCount"] ?? 0)).compactMap { detail["core\($0)"] }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: MetricSymbol.name(for: moduleID))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(detailTint)
                .frame(width: 30, height: 30)
                .background(detailTint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(moduleID.localizedName).font(.system(size: 13, weight: .semibold))
                Text(headerSubtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                if state != .live { MetricStatusBadge(state: state) }
            }
            Spacer(minLength: 4)
            MetricDetailNumber(value: primaryValueString)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var diskCapacityRows: [(String, String)] {
        guard sample != nil else { return [] }
        return [
            (String(localized: "disk.used", defaultValue: "Used"), MetricDetailReadings.value(sample, key: "used", format: MetricFormat.storageBytes)),
            (String(localized: "disk.free", defaultValue: "Free"), MetricDetailReadings.value(sample, key: "free", format: MetricFormat.storageBytes)),
            (String(localized: "disk.total", defaultValue: "Total"), MetricDetailReadings.value(sample, key: "total", format: MetricFormat.storageBytes))
        ]
    }

    private var footer: some View {
        PopoverActionBar(
            onOpenSettings: { model.onOpenSettings?() },
            onMenuDismissed: { model.onPopoverActionMenuDismissed?() }
        )
    }

    private var localAddress: (interface: String, address: String)? {
        moduleID == .network ? NetworkInfo.primaryIPv4() : nil
    }

    private var contextualActions: [MetricContextualAction] {
        MetricContextualAction.actions(
            for: moduleID,
            hasLocalAddress: localAddress != nil
        )
    }

    private var contextualActionButtons: some View {
        VStack(alignment: .leading, spacing: ExperienceSpacing.xSmall) {
            ForEach(contextualActions, id: \.self) { action in
                Button {
                    let succeeded = MetricContextualActionRunner.run(
                        action,
                        metricID: moduleID,
                        localAddress: localAddress
                    )
                    copyConfirmationVisible =
                        action == .copyLocalAddress && succeeded
                } label: {
                    Label(action.title, systemImage: action.symbolName)
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
            if copyConfirmationVisible {
                Label(
                    String(
                        localized: "net.localAddressCopied",
                        defaultValue: "Local address copied."
                    ),
                    systemImage: "checkmark"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isStaticText)
            }
        }
        .font(.callout)
    }

    private var recoveryActionTitle: String? {
        switch state {
        case .collecting, .stale, .error:
            return String(localized: "state.action.refresh", defaultValue: "Refresh")
        case .permissionRequired:
            return String(
                localized: "state.action.openSystemSettings",
                defaultValue: "Open System Settings"
            )
        case .disabled:
            return String(localized: "state.action.enable", defaultValue: "Enable")
        default:
            return nil
        }
    }

    private var recoveryAction: (() -> Void)? {
        switch state {
        case .collecting, .stale, .error:
            return { model.refreshMetrics() }
        case .permissionRequired:
            return {
                guard let url = URL(
                    string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
                ) else { return }
                NSWorkspace.shared.open(url)
            }
        case .disabled:
            return { model.setPlacement(recoveryPlacement, for: moduleID) }
        default:
            return nil
        }
    }

    // MARK: - Value formatting

    /// The dashboard's reading for the same module, so a card and the detail it
    /// opens show the same number. Temperatures keep the detail's decimal.
    private var primaryValueString: String {
        if moduleID == .sensors, let sample {
            return String(format: "%.1f°C", sample.value)
        }
        return DashboardFormat.primaryValue(for: moduleID, sample: sample)
    }

    /// Row label/value pairs. Labels are localized; values are numeric/units.
    private var rows: [(String, String)] {
        guard let sample else { return [] }
        let d = sample.detail
        switch moduleID {
        case .cpu:
            var r: [(String, String)] = [
                (String(localized: "cpu.cores", defaultValue: "Cores"), MetricDetailReadings.value(sample, key: "coreCount") { String(Int($0)) })
            ]
            let cores = Int(d["coreCount"] ?? 0)
            let perCore = (0..<cores).compactMap { d["core\($0)"] }
            if let maxCore = perCore.max() {
                r.append((String(localized: "cpu.busiestCore", defaultValue: "Busiest core"),
                          MetricFormat.percent(maxCore, decimals: 0)))
            }
            // Hardware-domain grouping: the CPU temperature lives here, not in a
            // separate sensors module.
            if let t = model.latest[.sensors]?.detail["cpuMax"] {
                r.append((String(localized: "cpu.temperature", defaultValue: "Temperature"),
                          String(format: "%.1f°C", t)))
            }
            // Since boot, sleep included — the dashboard's Device card says the same.
            r.append((String(localized: "cpu.uptime", defaultValue: "Uptime"),
                      DashboardFormat.uptime(SystemUptime.sinceBoot)))
            return r
        case .memory:
            var r: [(String, String)] = [
                (String(localized: "mem.used", defaultValue: "Used"), MetricDetailReadings.value(sample, key: "used", format: MetricFormat.bytes)),
                (String(localized: "mem.total", defaultValue: "Total"), MetricDetailReadings.value(sample, key: "total", format: MetricFormat.bytes)),
                (String(localized: "mem.active", defaultValue: "Active"), MetricDetailReadings.value(sample, key: "active", format: MetricFormat.bytes)),
                (String(localized: "mem.wired", defaultValue: "Wired"), MetricDetailReadings.value(sample, key: "wired", format: MetricFormat.bytes)),
                (String(localized: "mem.compressed", defaultValue: "Compressed"), MetricDetailReadings.value(sample, key: "compressed", format: MetricFormat.bytes)),
                (String(localized: "mem.free", defaultValue: "Free"), MetricDetailReadings.value(sample, key: "free", format: MetricFormat.bytes))
            ]
            if let swapTotal = d["swapTotal"], swapTotal > 0 {
                let used = MetricDetailReadings.value(sample, key: "swapUsed", format: MetricFormat.bytes)
                r.append((String(localized: "mem.swap", defaultValue: "Swap"),
                          "\(used) / \(MetricFormat.bytes(swapTotal))"))
            }
            if let level = d["pressureLevel"] {
                r.append((String(localized: "mem.pressure", defaultValue: "Pressure"),
                          Self.pressureLabel(level)))
            }
            if let t = model.temperature(for: .memory) {
                r.append((String(localized: "mem.temperature", defaultValue: "Temperature"),
                          String(format: "%.1f°C", t)))
            }
            return r
        case .battery:
            // The same answer as the dashboard's Battery card: a Mac held at its
            // charge limit is plugged in, not on battery, though it is not charging.
            let status = BatteryPowerStatus.resolve(d, isOnBattery: model.isOnBattery)
            var r: [(String, String)] = [
                (String(localized: "battery.status", defaultValue: "Status"), status.localizedName)
            ]
            // Plugged in without charging there is nothing to count down to. Otherwise
            // macOS sometimes has no estimate at all ("Calculating…").
            if let label = status.estimateLabel {
                if let estimate = status.estimate(in: d) {
                    r.append((label, DashboardFormat.duration(minutes: estimate)))
                } else {
                    r.append((label, String(localized: "battery.calculating", defaultValue: "Calculating…")))
                }
            }
            if let h = d["healthPercent"] {
                r.append((String(localized: "battery.health", defaultValue: "Health"), "\(Int(h))%"))
            }
            if let c = d["cycleCount"] {
                r.append((String(localized: "battery.cycles", defaultValue: "Charge cycles"), "\(Int(c))"))
            }
            if let t = d["temperature"] {
                r.append((String(localized: "battery.temp", defaultValue: "Temperature"), String(format: "%.1f°C", t)))
            }
            return r
        case .network:
            var r: [(String, String)] = [
                (String(localized: "net.down", defaultValue: "Download"), MetricDetailReadings.value(sample, key: "down", format: MetricFormat.bytesPerSecond)),
                (String(localized: "net.up", defaultValue: "Upload"), MetricDetailReadings.value(sample, key: "up", format: MetricFormat.bytesPerSecond)),
                (String(localized: "net.totalDown", defaultValue: "Total downloaded"), MetricDetailReadings.value(sample, key: "downTotal", format: MetricFormat.bytes)),
                (String(localized: "net.totalUp", defaultValue: "Total uploaded"), MetricDetailReadings.value(sample, key: "upTotal", format: MetricFormat.bytes))
            ]
            if let info = NetworkInfo.primaryIPv4() {
                r.append((String(localized: "net.localIP", defaultValue: "Local IP"),
                          "\(info.address) (\(info.interface))"))
            }
            return r
        case .disk:
            var r: [(String, String)] = [
                (String(localized: "disk.used", defaultValue: "Used"), MetricDetailReadings.value(sample, key: "used", format: MetricFormat.storageBytes)),
                (String(localized: "disk.free", defaultValue: "Free"), MetricDetailReadings.value(sample, key: "free", format: MetricFormat.storageBytes))
            ]
            if let purgeable = d["purgeable"], purgeable > 0 {
                r.append((String(localized: "disk.purgeable", defaultValue: "Purgeable"),
                          MetricFormat.storageBytes(purgeable)))
            }
            r.append(
                (
                    String(localized: "disk.total", defaultValue: "Total"),
                    MetricDetailReadings.value(sample, key: "total", format: MetricFormat.storageBytes)
                )
            )
            if let readRate = d["readRate"], let writeRate = d["writeRate"] {
                r.append(
                    (
                        String(localized: "disk.read", defaultValue: "Read"),
                        MetricFormat.bytesPerSecond(readRate)
                    )
                )
                r.append(
                    (
                        String(localized: "disk.write", defaultValue: "Write"),
                        MetricFormat.bytesPerSecond(writeRate)
                    )
                )
            }
            return r
        case .gpu:
            var r: [(String, String)] = [
                (String(localized: "gpu.count", defaultValue: "GPUs"), MetricDetailReadings.value(sample, key: "gpuCount") { String(Int($0)) })
            ]
            if let mem = d["inUseMemory"], mem > 0 {
                r.append((String(localized: "gpu.memory", defaultValue: "In-use memory"),
                          MetricFormat.bytes(mem)))
            }
            if let t = model.latest[.sensors]?.detail["gpuMax"] {
                r.append((String(localized: "gpu.temperature", defaultValue: "Temperature"),
                          String(format: "%.1f°C", t)))
            }
            return r
        case .sensors:
            var r: [(String, String)] = []
            if let c = d["cpuMax"] {
                r.append((String(localized: "sensors.cpu", defaultValue: "CPU (hottest)"),
                          String(format: "%.1f°C", c)))
            }
            if let g = d["gpuMax"] {
                r.append((String(localized: "sensors.gpu", defaultValue: "GPU (hottest)"),
                          String(format: "%.1f°C", g)))
            }
            if let m = d["memoryMax"] {
                r.append((String(localized: "sensors.memory", defaultValue: "Memory (hottest)"),
                          String(format: "%.1f°C", m)))
            }
            r.append((String(localized: "sensors.count", defaultValue: "Sensors"),
                      MetricDetailReadings.value(sample, key: "sensorCount") { String(Int($0)) }))
            return r
        case .fans:
            var r: [(String, String)] = [
                (String(localized: "fans.count", defaultValue: "Fans"), MetricDetailReadings.value(sample, key: "fanCount") { String(Int($0)) })
            ]
            let count = Int(d["fanCount"] ?? 0)
            for i in 0..<count {
                if let rpm = d["fan\(i)Rpm"] {
                    let label = String(localized: "fans.fan", defaultValue: "Fan \(i + 1)")
                    r.append((label, "\(Int(rpm)) RPM"))
                }
            }
            return r
        }
    }

    // MARK: - System info formatting

    /// Kernel pressure level (1/2/4) → user-facing label. A value the kernel does not
    /// define is shown as a dash rather than guessed at.
    private static func pressureLabel(_ level: Double) -> String {
        MemoryPressureLevel(rawValue: Int(level))?.localizedName ?? "–"
    }
}

private extension MetricContextualAction {
    var title: String {
        switch self {
        case .activityMonitor:
            return String(
                localized: "action.openActivityMonitor",
                defaultValue: "Open Activity Monitor"
            )
        case .storageSettings:
            return String(
                localized: "action.openStorageSettings",
                defaultValue: "Open Storage Settings"
            )
        case .batterySettings:
            return String(
                localized: "action.openBatterySettings",
                defaultValue: "Open Battery Settings"
            )
        case .copyLocalAddress:
            return String(
                localized: "action.copyLocalAddress",
                defaultValue: "Copy Local Address"
            )
        }
    }

    var symbolName: String {
        switch self {
        case .activityMonitor: return "gauge.with.dots.needle.67percent"
        case .storageSettings: return "internaldrive"
        case .batterySettings: return "battery.100percent"
        case .copyLocalAddress: return "doc.on.doc"
        }
    }
}

/// Horizontal capacity breakdown for the Disk popover: used / purgeable / free
/// segments with a compact legend.
private struct CapacityBarView: View {
    let used: Double
    let purgeable: Double
    let total: Double
    var accent: Color
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: ExperienceSpacing.small) {
            GeometryReader { geo in
                HStack(spacing: ExperienceSpacing.hairline) {
                    segment(
                        width: geo.size.width,
                        fraction: usedStrict,
                        color: accent,
                        outlined: false
                    )
                    segment(width: geo.size.width, fraction: purgeableFraction,
                            color: accent.opacity(0.35), outlined: differentiateWithoutColor)
                    segment(width: geo.size.width, fraction: freeFraction,
                            color: .secondary.opacity(0.15), outlined: true)
                }
                .clipShape(
                    RoundedRectangle(
                        cornerRadius: ExperienceRadius.compact,
                        style: .continuous
                    )
                )
            }
            .frame(height: 14)
            HStack(spacing: ExperienceSpacing.medium) {
                legend(color: accent,
                       label: String(localized: "disk.legend.used", defaultValue: "Used"))
                if purgeable > 0 {
                    legend(color: accent.opacity(0.35),
                           label: String(localized: "disk.legend.purgeable", defaultValue: "Purgeable"))
                }
                legend(color: .secondary.opacity(0.3),
                       label: String(localized: "disk.legend.free", defaultValue: "Free"))
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            String(localized: "disk.capacityChart", defaultValue: "Disk capacity")
        )
        .accessibilityValue(accessibilitySummary)
    }

    // "Used" reported by the provider already excludes purgeable; draw the three
    // segments so they sum to the full width.
    private var usedStrict: Double { total > 0 ? min(used / total, 1) : 0 }
    private var purgeableFraction: Double { total > 0 ? min(purgeable / total, 1) : 0 }
    private var freeFraction: Double { max(1 - usedStrict - purgeableFraction, 0) }

    private func segment(
        width: CGFloat,
        fraction: Double,
        color: Color,
        outlined: Bool
    ) -> some View {
        Rectangle()
            .fill(color)
            .overlay {
                if outlined {
                    Rectangle().strokeBorder(
                        .primary.opacity(
                            contrast == .increased
                                ? ExperienceSurface.increasedBorderOpacity
                                : ExperienceSurface.standardBorderOpacity
                        )
                    )
                }
            }
            .frame(
                width: max(
                    width * CGFloat(fraction),
                    fraction > 0 ? ExperienceSpacing.tiny : 0
                )
            )
    }

    private func legend(color: Color, label: String) -> some View {
        HStack(spacing: ExperienceSpacing.xSmall) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label)
        }
    }

    private var accessibilitySummary: String {
        let format = String(
            localized: "disk.capacityChart.summary",
            defaultValue: "Used %.0f%%, purgeable %.0f%%, free %.0f%%"
        )
        return String(
            format: format,
            usedStrict * 100,
            purgeableFraction * 100,
            freeFraction * 100
        )
    }
}
