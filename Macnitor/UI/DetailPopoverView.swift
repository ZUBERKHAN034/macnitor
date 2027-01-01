// Detail layouts adapted from Atobar (GPL-3.0). See ThirdParty/Atobar.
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
    @State private var selectedSeries = "total"
    @State private var historySeconds: Double = 60

    private var detailTint: Color {
        MetricDetailPalette.color(moduleID)
    }

    private var sample: MetricSample? { model.latest[moduleID] }
    private var state: MetricDataState {
        model.metricState(
            for: moduleID,
            isEnabled: honorsEnabledState ? nil : true
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AtobarDetail.PopoverMetrics.sectionSpacing) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: AtobarDetail.PopoverMetrics.sectionSpacing) {
                    header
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
            .frame(maxHeight: 580)
            .fixedSize(horizontal: false, vertical: true)
            if !contextualActions.isEmpty {
                contextualActionButtons
            }
            if showsGlobalActions {
                Divider()
                footer
            }
        }
        .padding(AtobarDetail.PopoverMetrics.cardPadding)
        .environment(\.detailHistorySeconds, historySeconds)
        .frame(width: width)
        .background {
            if let dashboardAppearance, dashboardAppearance == .regular {
                DashboardCardBackground(fillOpacity: dashboardBackgroundOpacity, appearance: dashboardAppearance)
            }
        }
        .onAppear { model.setBatteryPowerDetailVisible(moduleID == .battery, source: visibilitySource); model.setGPUDetailVisible(moduleID == .cpu && model.supportsGPUDetails, source: visibilitySource) }
        .onChange(of: moduleID) { _, id in
            selectedSeries = "total"
            model.setBatteryPowerDetailVisible(id == .battery, source: visibilitySource)
            model.setGPUDetailVisible(id == .cpu && model.supportsGPUDetails, source: visibilitySource)
        }
        .onDisappear { model.setBatteryPowerDetailVisible(false, source: visibilitySource); model.setGPUDetailVisible(false, source: visibilitySource) }
    }

    private var usageTitle: String {
        String(localized: "detail.usage", defaultValue: "Usage")
    }

    @ViewBuilder
    private var metricContent: some View {
        switch moduleID {
        case .cpu, .gpu:
            processorContent
        case .memory:
            memoryContent
        case .disk:
            diskContent
        case .network:
            AtobarDetail.PopoverCard(title: String(localized: "detail.activity", defaultValue: "Activity")) {
                ratePanel(String(localized: "net.down", defaultValue: "Download"), key: "down", color: detailTint)
                ratePanel(String(localized: "net.up", defaultValue: "Upload"), key: "up", color: .orange)
                historyPicker
            }
            NetworkDetailInspectorView(model: model)
            AtobarDetail.PopoverCard(title: String(localized: "detail.sessionTraffic", defaultValue: "Session traffic")) {
                AtobarDetail.StatGrid(items: [
                    .init(label: String(localized: "net.totalDown", defaultValue: "Total downloaded"), value: reading("downTotal", format: MetricFormat.bytes), dot: detailTint),
                    .init(label: String(localized: "net.totalUp", defaultValue: "Total uploaded"), value: reading("upTotal", format: MetricFormat.bytes), dot: .orange)
                ])
            }
        case .battery:
            batteryContent
        case .fans, .sensors:
            AtobarDetail.PopoverCard(title: String(localized: "detail.activity", defaultValue: "Activity")) {
                MetricDetailChart(samples: recentSamples(moduleID), color: detailTint,
                                  floor: moduleID == .fans ? 1000 : 100,
                                  format: { moduleID == .fans ? String(format: "%.0f RPM", $0) : String(format: "%.0f°C", $0) })
            }
            AtobarDetail.PopoverCard { MetricDetailFacts(rows: rows) }
        }
    }

    // Layout adapted from Atobar's CPU, memory, and disk sections (GPL-3.0).
    // Macnitor supplies samples and owns bounded history and process tasks.
    private static let coreKinds = AtobarCoreTopology.kinds(
        clusterTypes: AtobarCoreTopology.readClusterTypes(),
        totalCores: ProcessInfo.processInfo.processorCount, perfLevel1Count: nil
    )

    private func recentSamples(_ id: MetricID) -> [MetricSample] {
        let samples = model.historySamples(id, count: model.engine.store.capacity)
        guard let end = samples.last?.timestamp else { return [] }
        return samples.filter { end.timeIntervalSince($0.timestamp) <= historySeconds }
    }

    private var historyPicker: some View {
        MetricDetailHistoryPicker(seconds: $historySeconds)
    }

    private func processorValue(_ sample: MetricSample, series: String) -> Double? {
        if series == "total" { return sample.value }
        let kind: AtobarCoreKind = series == "performance" ? .performance : .efficiency
        let values = Self.coreKinds.indices.filter { Self.coreKinds[$0] == kind }
            .compactMap { sample.detail["core\($0)"] }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    private var processorHistory: [MetricSample] {
        recentSamples(moduleID).map {
            MetricSample(timestamp: $0.timestamp, value: processorValue($0, series: selectedSeries) ?? .nan)
        }
    }

    private var processorTiles: [AtobarDetail.MetricTile] {
        let definitions: [(String, String, Color)] = [
            ("total", String(localized: "detail.total", defaultValue: "Total"), .blue),
            ("performance", String(localized: "detail.performance", defaultValue: "Performance"), .indigo),
            ("efficiency", String(localized: "detail.efficiency", defaultValue: "Efficiency"), .teal)
        ]
        return definitions.map { id, label, color in
            AtobarDetail.MetricTile(id: id, label: label.uppercased(),
                value: sample.flatMap { processorValue($0, series: id) }.map { MetricFormat.percent($0, decimals: 0) } ?? "–",
                values: recentSamples(.cpu).compactMap { processorValue($0, series: id) }, color: color, maxValue: 1)
        }
    }

    @ViewBuilder private var processorContent: some View {
        AtobarDetail.PopoverCard(title: usageTitle, trailing: trendSummary(processorHistory)) {
            if moduleID == .cpu, Self.coreKinds.contains(.efficiency) {
                AtobarDetail.MetricTileRow(tiles: processorTiles, selection: $selectedSeries)
            }
            MetricDetailChart(samples: processorHistory, color: selectedSeries == "performance" ? .indigo : selectedSeries == "efficiency" ? .teal : .blue)
            historyPicker
            AtobarDetail.StatGrid(items: [
                .init(label: String(localized: "detail.user", defaultValue: "User"), value: reading("user", format: percent), dot: .blue),
                .init(label: String(localized: "detail.system", defaultValue: "System"), value: reading("system", format: percent), dot: .red),
                .init(label: String(localized: "detail.idle", defaultValue: "Idle"), value: reading("idle", format: percent))
            ])
        }
        if moduleID == .cpu {
            AtobarFrequencyView()
            if !coreValues.isEmpty {
                AtobarDetail.PopoverCard(title: String(localized: "cpu.cores", defaultValue: "Cores"), trailing: String(coreValues.count)) {
                    VStack(spacing: 4) {
                        HStack(alignment: .bottom, spacing: 3) {
                            ForEach(coreDisplayOrder, id: \.self) { index in
                                GeometryReader { geometry in
                                    ZStack(alignment: .bottom) {
                                        RoundedRectangle(cornerRadius: 2).fill(.primary.opacity(0.07))
                                        RoundedRectangle(cornerRadius: 2).fill(coreColor(index))
                                            .frame(height: max(2, geometry.size.height * coreValues[index]))
                                    }
                                }
                                .help(String(localized: "detail.coreUsage", defaultValue: "Core \(index + 1): \(MetricFormat.percent(coreValues[index], decimals: 0))"))
                            }
                        }.frame(height: 38)
                        HStack(spacing: 3) {
                            ForEach(coreDisplayOrder, id: \.self) { index in
                                Text(coreLetter(index)).font(.system(size: 8, weight: .medium))
                                    .foregroundStyle(.tertiary).frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
            }
            AtobarDetail.PopoverCard(title: String(localized: "detail.loadAverage", defaultValue: "Load Average")) {
                AtobarDetail.StatGrid(items: [("1 min", "load1"), ("5 min", "load5"), ("15 min", "load15")].map {
                    .init(label: $0.0, value: reading($0.1) { String(format: "%.2f", $0) })
                })
            }
            if model.supportsGPUDetails {
                AtobarDetail.PopoverCard(title: MetricID.gpu.localizedName,
                    trailing: MetricDetailReadings.value(model.latest[.gpu], key: nil, format: percent)) {
                    MetricDetailChart(samples: recentSamples(.gpu), color: .purple)
                    MetricDetailFacts(rows: gpuRows)
                }
            }
            processSection
        }
    }

    private var coreDisplayOrder: [Int] {
        let known = AtobarCoreTopology.displayOrder(Self.coreKinds).filter { $0 < coreValues.count }
        return known + coreValues.indices.filter { !known.contains($0) }
    }
    private func coreColor(_ index: Int) -> Color {
        guard Self.coreKinds.indices.contains(index) else { return .gray }
        switch Self.coreKinds[index] { case .performance: return .indigo; case .efficiency: return .teal; case .middle: return .purple; case .other: return .gray }
    }
    private func coreLetter(_ index: Int) -> String {
        guard Self.coreKinds.indices.contains(index) else { return "?" }
        switch Self.coreKinds[index] { case .performance: return "P"; case .efficiency: return "E"; case .middle: return "M"; case .other: return "?" }
    }
    private func reading(_ key: String, format: (Double) -> String) -> String {
        MetricDetailReadings.value(sample, key: key, format: format)
    }
    private func percent(_ value: Double) -> String { MetricFormat.percent(value, decimals: 1) }
    private func trendSummary(_ samples: [MetricSample]) -> String? {
        let values = samples.map(\.value).filter(\.isFinite)
        guard let peak = values.max(), !values.isEmpty else { return nil }
        let average = MetricFormat.percent(values.reduce(0, +) / Double(values.count), decimals: 0)
        let maximum = MetricFormat.percent(peak, decimals: 0)
        return String(localized: "detail.trendSummary", defaultValue: "avg \(average) · peak \(maximum)")
    }

    private var memoryContent: some View {
        Group {
            AtobarDetail.PopoverCard(title: String(localized: "detail.composition", defaultValue: "Composition")) {
                AtobarDetail.SegmentedUsageBar(segments: memorySegments, legendColumns: 3)
                Text(String(localized: "detail.cachedMemoryNote", defaultValue: "Inactive memory can be reclaimed when apps need it."))
                    .font(.system(size: 9)).foregroundStyle(.tertiary)
            }
            AtobarDetail.PopoverCard(title: String(localized: "mem.pressure", defaultValue: "Pressure"),
                trailing: sample?.detail["pressureLevel"].map(Self.pressureLabel),
                trailingColor: (sample?.detail["pressureLevel"] ?? 0) >= 2 ? .orange : .green) {
                MetricDetailChart(samples: recentSamples(.memory), key: "pressurePercent", color: .green, floor: 100,
                    format: { String(format: "%.0f%%", $0) })
                historyPicker
                AtobarDetail.StatGrid(items: [
                    .init(label: String(localized: "mem.swap", defaultValue: "Swap"), value: reading("swapUsed", format: MetricFormat.bytes)),
                    .init(label: String(localized: "detail.pageIns", defaultValue: "Page ins/s"), value: reading("pageInsPerSecond") { String(format: "%.0f", $0) }),
                    .init(label: String(localized: "detail.pageOuts", defaultValue: "Page outs/s"), value: reading("pageOutsPerSecond") { String(format: "%.0f", $0) })
                ])
            }
            processSection
        }
    }

    private var memorySegments: [AtobarDetail.UsageSegment] {
        let detail = sample?.detail ?? [:]
        let total = max(detail["total"] ?? 1, 1)
        let definitions: [(String, String, Color, Bool)] = [
            ("active", String(localized: "mem.active", defaultValue: "Active"), .green, false),
            ("wired", String(localized: "mem.wired", defaultValue: "Wired"), .green.opacity(0.65), false),
            ("compressed", String(localized: "mem.compressed", defaultValue: "Compressed"), .green.opacity(0.4), false),
            ("inactive", String(localized: "detail.inactive", defaultValue: "Inactive"), .green, true),
            ("free", String(localized: "mem.free", defaultValue: "Free"), .primary.opacity(0.2), false)
        ]
        return definitions.map { key, label, color, hatched in
            .init(label: label, fraction: (detail[key] ?? 0) / total, color: color,
                  detail: reading(key, format: MetricFormat.bytes), hatched: hatched)
        }
    }

    private static let volumeName = (try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeNameKey]))?.volumeName ?? "–"
    private var diskContent: some View {
        Group {
            AtobarDetail.PopoverCard(title: String(localized: "detail.activity", defaultValue: "Activity")) {
                ratePanel(String(localized: "disk.read", defaultValue: "Read"), key: "readRate", color: .teal)
                ratePanel(String(localized: "disk.write", defaultValue: "Write"), key: "writeRate", color: .orange)
                historyPicker
            }
            AtobarDetail.PopoverCard {
                TopProcessesView(mode: .disk, accent: .teal)
            }
            AtobarDetail.PopoverCard(title: String(localized: "detail.volumes", defaultValue: "Volumes")) {
                HStack {
                    Text(Self.volumeName).font(.system(size: 11, weight: .medium))
                    Spacer(minLength: 4)
                    Text(String(localized: "detail.volumeCapacity", defaultValue: "\(reading("free", format: MetricFormat.storageBytes)) free of \(reading("total", format: MetricFormat.storageBytes))"))
                        .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
                    Button { NSWorkspace.shared.open(URL(fileURLWithPath: "/")) } label: {
                        Image(systemName: "folder").foregroundStyle(.orange)
                    }.buttonStyle(.plain).help(String(localized: "detail.openVolume", defaultValue: "Open volume in Finder"))
                }
                let total = max(sample?.detail["total"] ?? 1, 1)
                let purgeable = sample?.detail["purgeable"] ?? 0
                // DiskProvider already excludes reclaimable space from used bytes.
                // The striped segment adds that space back beside the solid fill.
                AtobarDetail.CapacityBar(fraction: (sample?.detail["used"] ?? 0) / total,
                    color: .teal, hatchedFraction: purgeable / total, height: 6)
                if let purgeable = sample?.detail["purgeable"], purgeable > 0 {
                    Label(String(localized: "detail.purgeableCapacity", defaultValue: "\(MetricFormat.storageBytes(purgeable)) purgeable"), systemImage: "line.diagonal")
                        .font(.system(size: 9)).foregroundStyle(.tertiary)
                        .help(String(localized: "disk.purgeable", defaultValue: "Purgeable"))
                }
            }
        }
    }

    private var batteryContent: some View {
        Group {
            AtobarDetail.PopoverCard {
                HStack(spacing: 12) {
                    batteryGauge
                    VStack(alignment: .leading, spacing: 4) {
                        Text(batteryStatus.localizedName).font(.system(size: 13, weight: .semibold))
                        Text(batteryStatus == .onBattery ? MetricID.battery.localizedName : String(localized: "battery.powerAdapter", defaultValue: "Power Adapter"))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if let label = batteryStatus.estimateLabel {
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
                            Text(batteryStatus.estimate(in: sample?.detail ?? [:]).map { DashboardFormat.duration(minutes: $0) }
                                ?? String(localized: "battery.calculating", defaultValue: "Calculating…"))
                                .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                        }
                    }
                }
            }
            AtobarPowerFlowCard(flow: .fromBatteryReadings(sample?.detail ?? [:]))
            AtobarDetail.PopoverCard(title: MetricID.battery.localizedName, trailing: trendSummary(recentSamples(.battery))) {
                historyChart(.battery)
            }
            AtobarDetail.PopoverCard(title: String(localized: "battery.health", defaultValue: "Health"),
                trailing: batteryHealthLabel, trailingColor: (sample?.detail["serviceRecommended"] ?? 0) > 0 ? .orange : .green) {
                AtobarDetail.StatGrid(items: [
                    .init(label: String(localized: "detail.capacity", defaultValue: "Capacity"), value: reading("healthPercent") { String(format: "%.0f%%", $0) }),
                    .init(label: String(localized: "battery.cycles", defaultValue: "Charge cycles"), value: reading("cycleCount") { String(format: "%.0f", $0) }),
                    .init(label: String(localized: "battery.temp", defaultValue: "Temperature"), value: reading("temperature") { String(format: "%.1f°C", $0) })
                ])
            }
            AtobarDetail.PopoverCard(title: String(localized: "detail.systemPower", defaultValue: "System Total Power")) {
                AtobarDetail.PairStats(items: [
                    .init(label: String(localized: "detail.now", defaultValue: "Now"), value: reading("systemPowerWatts", format: watts)),
                    .init(label: String(localized: "detail.average", defaultValue: "Average"), value: batteryPowerAverage.map(watts) ?? "–"),
                    .init(label: String(localized: "detail.peak", defaultValue: "Peak"), value: batteryPowerValues.max().map(watts) ?? "–")
                ])
                MetricDetailChart(samples: recentSamples(.battery), key: "systemPowerWatts", color: .yellow, floor: 1,
                    format: watts, height: 60)
                historyPicker
                Divider()
                fact(String(localized: "detail.voltage", defaultValue: "Voltage"), reading("voltage") { String(format: "%.2f V", $0) })
                fact(String(localized: "detail.current", defaultValue: "Current"), reading("amperage") { String(format: "%.0f mA", $0) })
            }
            AtobarAccessoryBatteryView()
        }
    }

    private func watts(_ value: Double) -> String { String(format: "%.1f W", value) }
    private var batteryPowerValues: [Double] {
        recentSamples(.battery).compactMap { $0.detail["systemPowerWatts"] }.filter { $0.isFinite && $0 >= 0 }
    }
    private var batteryPowerAverage: Double? {
        let values = batteryPowerValues
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
    private var batteryHealthLabel: String? {
        guard let service = sample?.detail["serviceRecommended"] else { return nil }
        return service > 0
            ? String(localized: "battery.service.recommended", defaultValue: "Service recommended")
            : String(localized: "battery.service.normal", defaultValue: "Normal")
    }

    private var batteryStatus: BatteryPowerStatus {
        BatteryPowerStatus.resolve(sample?.detail ?? [:], isOnBattery: model.isOnBattery)
    }

    private var batteryGauge: some View {
        AtobarDetail.BatteryGlyph(fraction: sample?.value ?? 0, charging: batteryStatus == .charging,
            color: .green, width: 64)
    }

    private var headerSubtitle: String {
        switch moduleID {
        case .cpu:
            let performance = Self.coreKinds.filter { $0 == .performance }.count
            let efficiency = Self.coreKinds.filter { $0 == .efficiency }.count
            if efficiency > 0 {
                return String(localized: "detail.coreSummary", defaultValue: "\(performance) performance · \(efficiency) efficiency cores")
            }
            return "\(String(localized: "cpu.cores", defaultValue: "Cores")): \(coreValues.isEmpty ? "–" : String(coreValues.count))"
        case .memory:
            let used = reading("used", format: MetricFormat.bytes)
            let total = reading("total", format: MetricFormat.bytes)
            return String(localized: "detail.memorySummary", defaultValue: "\(used) of \(total) used")
        case .disk:
            let available = reading("free", format: MetricFormat.storageBytes)
            return String(localized: "detail.diskSummary", defaultValue: "\(Self.volumeName) · \(available) available")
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
        AtobarDetail.PopoverCard {
            TopProcessesView(mode: moduleID == .cpu ? .cpu : .memory, accent: detailTint)
        }
    }

    private func historyChart(_ id: MetricID) -> some View {
        VStack(spacing: 8) {
            MetricDetailChart(samples: recentSamples(id), color: MetricDetailPalette.color(id))
            historyPicker
        }
    }

    private func ratePanel(_ title: String, key: String, color: Color) -> some View {
        AtobarDetail.SeriesPanel(label: title,
            current: MetricDetailReadings.value(sample, key: key, format: MetricFormat.bytesPerSecond),
            values: recentSamples(moduleID).map { $0.detail[key] }, color: color,
            chart: {
            MetricDetailChart(samples: recentSamples(moduleID), key: key,
                              color: color, floor: SparklineScale.networkFloor,
                              format: MetricFormat.bytesPerSecond, height: 40, showsAxis: false)
        }, format: MetricFormat.bytesPerSecond)
    }

    private func fact(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 10)
            Text(value).monospacedDigit().multilineTextAlignment(.trailing).textSelection(.enabled)
        }
        .font(.system(size: 11))
    }

    private var coreValues: [Double] {
        guard let detail = sample?.detail else { return [] }
        return (0..<Int(detail["coreCount"] ?? 0)).compactMap { detail["core\($0)"] }
    }

    private var header: some View {
        AtobarDetail.MetricHeader(
            symbol: MetricSymbol.name(for: moduleID), title: moduleID.localizedName,
            subtitle: headerSubtitle, value: primaryValueString, tint: detailTint
        )
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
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
        if [.cpu, .gpu, .memory, .disk, .battery].contains(moduleID), let sample, sample.value.isFinite {
            return MetricFormat.percent(sample.value, decimals: 0)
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
