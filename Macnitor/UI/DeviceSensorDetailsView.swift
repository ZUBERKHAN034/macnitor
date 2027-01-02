// Sensor layout and grouping adapted from Atobar, revision
// df6e2127a24eabc451a771548c1291d9a08e2566. SPDX-License-Identifier: GPL-3.0-only
// Changes: Macnitor samples, localized labels, read-only fans, bounded history.
import SwiftUI
import MetricsKit

/// Only Device details owns this live leaf; the overview card never requests SMC reads.
struct DeviceSensorDetailsView: View {
    @Bindable var model: AppModel
    @State private var historySeconds: Double = 60
    private var sample: MetricSample? { model.latest[.sensors] }
    private var detail: [String: Double] { sample?.detail ?? [:] }
    private var temperature: Double? { detail["cpuAverage"] ?? detail["cpuMax"] ?? sample?.value }
    private func degrees(_ value: Double) -> String { String(format: "%.0f°C", value) }
    private var tint: Color {
        guard let temperature else { return .secondary }
        return temperature >= 90 ? .red : temperature >= 75 ? .orange : .green
    }

    var body: some View {
        VStack(spacing: 10) {
            AtobarDetail.PopoverCard {
                HStack(spacing: 12) {
                    if let temperature, temperature.isFinite {
                        AtobarDetail.ArcGauge(value: temperature, range: 0...110, label: degrees(temperature),
                            caption: temperature >= 90 ? String(localized: "detail.hot", defaultValue: "Hot") : temperature >= 75 ? String(localized: "detail.warm", defaultValue: "Warm") : String(localized: "detail.normal", defaultValue: "Normal"),
                            captionColor: tint, warn: 75, critical: 90)
                    } else {
                        Text("–").font(.system(size: 24)).frame(width: 78, height: 78)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(String(localized: "detail.cpuTemperature", defaultValue: "CPU Temperature").uppercased())
                            .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        sensorFact(String(localized: "detail.hottest", defaultValue: "Hottest"), detail["hottest"].map(degrees) ?? "–")
                        sensorFact(MetricID.gpu.localizedName, detail["gpuMax"].map(degrees) ?? "–")
                        if let watts = detail["power.PSTR"] {
                            sensorFact(String(localized: "battery.power", defaultValue: "Power"), String(format: "%.1f W", watts))
                        }
                    }
                }
                if model.metricState(for: .sensors, isEnabled: true) != .live {
                    MetricStatusBadge(state: model.metricState(for: .sensors, isEnabled: true))
                }
            }
            AtobarDetail.PopoverCard(title: String(localized: "detail.history", defaultValue: "History"),
                trailing: historySummary) {
                MetricDetailChart(samples: history, key: "cpuAverage", color: .orange,
                    floor: 100, format: degrees, height: 60)
                MetricDetailHistoryPicker(seconds: $historySeconds)
            }
            if !temperatureRows.isEmpty {
                AtobarDetail.PopoverCard(title: String(localized: "detail.temperatures", defaultValue: "Temperatures")) {
                    ForEach(temperatureRows, id: \.0) { label, value in
                        HStack(spacing: 8) {
                            Text(label).font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            AtobarDetail.CapacityBar(fraction: value / 110, color: value >= 90 ? .red : value >= 75 ? .orange : .green)
                                .frame(width: 70)
                            Text(degrees(value)).font(.system(size: 11, weight: .medium).monospacedDigit())
                                .frame(width: 40, alignment: .trailing)
                        }
                    }
                }
            }
            if !powerRows.isEmpty {
                AtobarDetail.PopoverCard(title: String(localized: "battery.power", defaultValue: "Power")) {
                    ForEach(powerRows, id: \.0) { sensorFact($0.0, String(format: "%.1f W", $0.1)) }
                }
            }
            if let fans = model.latest[.fans], let count = fans.detail["fanCount"], count > 0 {
                AtobarDetail.PopoverCard(title: MetricID.fans.localizedName) {
                    ForEach(0..<Int(count), id: \.self) { index in
                        if let rpm = fans.detail["fan\(index)Rpm"] {
                            sensorFact(String(localized: "detail.fanNumber", defaultValue: "Fan \(index + 1)"), String(format: "%.0f RPM", rpm))
                        }
                    }
                }
            }
        }
        .environment(\.detailHistorySeconds, historySeconds)
    }

    private var history: [MetricSample] {
        let samples = model.historySamples(.sensors, count: model.engine.store.capacity)
        guard let end = samples.last?.timestamp else { return [] }
        return samples.filter { end.timeIntervalSince($0.timestamp) <= historySeconds }
    }

    private var historySummary: String? {
        let values = history.compactMap { $0.detail["cpuAverage"] }.filter(\.isFinite)
        guard let peak = values.max(), !values.isEmpty else { return nil }
        let average = degrees(values.reduce(0, +) / Double(values.count))
        let maximum = degrees(peak)
        return String(localized: "detail.trendSummary", defaultValue: "avg \(average) · peak \(maximum)")
    }

    private func sensorFact(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).monospacedDigit().fontWeight(.medium)
        }.font(.system(size: 11))
    }

    private var temperatureRows: [(String, Double)] {
        let groups: [(String, (String) -> Bool)] = [
            (String(localized: "detail.performanceCores", defaultValue: "CPU Performance Cores"), { $0.hasPrefix("Tp") }),
            (String(localized: "detail.efficiencyCores", defaultValue: "CPU Efficiency Cores"), { $0.hasPrefix("Te") }),
            (MetricID.cpu.localizedName, { $0.hasPrefix("TC") }),
            (MetricID.gpu.localizedName, { $0.hasPrefix("Tg") || $0.hasPrefix("TG") }),
            (String(localized: "detail.ssd", defaultValue: "SSD"), { $0.hasPrefix("TH") && $0.dropFirst(2).first?.isNumber == true }),
            (MetricID.battery.localizedName, { $0.hasPrefix("TB") && $0.hasSuffix("T") }),
            (String(localized: "detail.palmRest", defaultValue: "Palm Rest"), { $0 == "Ts0P" || $0 == "Ts1P" }),
            (String(localized: "Wi-Fi"), { $0 == "TW0P" }),
            (String(localized: "detail.ambient", defaultValue: "Ambient"), { $0 == "TA0P" || $0 == "TAOL" })
        ]
        return groups.compactMap { label, matches in
            let values = detail.compactMap { key, value -> Double? in
                guard key.hasPrefix("temperature."), matches(String(key.dropFirst(12))), value.isFinite else { return nil }
                return value
            }
            guard !values.isEmpty else { return nil }
            return (label, values.reduce(0, +) / Double(values.count))
        }
    }
    private var powerRows: [(String, Double)] {
        [("PSTR", String(localized: "detail.systemPower", defaultValue: "System Total Power")),
         ("PDTR", String(localized: "detail.inputPower", defaultValue: "DC In Power")),
         ("PCPC", String(localized: "detail.cpuPower", defaultValue: "CPU Package Power"))].compactMap { key, label in
            detail["power." + key].map { (label, $0) }
        }
    }
}
