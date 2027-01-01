import SwiftUI
import Charts
import MetricsKit

/// Detail sections use a quiet inset surface so charts and facts remain readable
/// within both the glass popover and a standard detail window.
struct MetricDetailSection<Content: View>: View {
    var title: String? = nil
    var value: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        AtobarDetail.PopoverCard(title: title, trailing: value) { content }

    }
}

struct MetricDetailFacts: View {
    let rows: [(String, String)]
    var columns = 2

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: columns),
                  alignment: .leading, spacing: 8) {
            ForEach(rows, id: \.0) { row in
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.0).font(.system(size: 10)).foregroundStyle(.secondary)
                    Text(row.1).font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Missing fields stay missing; they must never become zero-valued chart points.
enum MetricDetailReadings {
    static func value(_ sample: MetricSample?, key: String?, format: (Double) -> String) -> String {
        let value = key.map { sample?.detail[$0] } ?? sample?.value
        guard let value, value.isFinite else { return "–" }
        return format(value)
    }
}

/// Shared, bounded live ranges; the app does not keep a persistent history archive.
struct MetricDetailHistoryPicker: View {
    @Binding var seconds: Double

    var body: some View {
        HStack {
            Text(String(localized: "detail.recentHistory", defaultValue: "Recent history"))
                .font(.system(size: 9)).foregroundStyle(.tertiary)
            Spacer()
            HStack(spacing: 0) {
                ForEach([60.0, 300.0], id: \.self) { range in
                    Button { seconds = range } label: {
                        Text(range == 60 ? "1m" : "5m")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(seconds == range ? Color.white : .secondary)
                            .frame(width: 34, height: 16)
                            .background {
                                if seconds == range {
                                    RoundedRectangle(cornerRadius: 4).fill(.orange)
                                }
                            }
                    }.buttonStyle(.plain)
                        .accessibilityAddTraits(seconds == range ? .isSelected : [])
                }
            }
            .background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 4))
            .accessibilityLabel(String(localized: "detail.historyRange", defaultValue: "History range"))
        }
    }
}

// HistoryChart presentation adapted from Atobar's PopoverComponents.swift (GPL-3.0-only).
// Macnitor supplies timestamped, bounded samples; missing readings split the series.
private struct DetailHistorySecondsKey: EnvironmentKey {
    static let defaultValue: Double = 60
}
extension EnvironmentValues {
    var detailHistorySeconds: Double {
        get { self[DetailHistorySecondsKey.self] }
        set { self[DetailHistorySecondsKey.self] = newValue }
    }
}

struct MetricDetailChart: View {
    let samples: [MetricSample]
    var key: String? = nil
    var color: Color = .accentColor
    var floor: Double = 1
    var format: (Double) -> String = { MetricFormat.percent($0, decimals: 0) }
    var height: CGFloat = 76
    var showsAxis = true
    var showsTimestamps = false
    @Environment(\.detailHistorySeconds) private var historySeconds
    @State private var hoverDate: Date?

    private struct Point: Identifiable {
        let id: Int
        let date: Date
        let value: Double
        let segment: Int
        let isolated: Bool
    }
    private var points: [Point] {
        let values = samples.map { sample -> Double? in
            let value = key.map { sample.detail[$0] } ?? sample.value
            return value.flatMap { $0.isFinite ? $0 : nil }
        }
        var segment = 0
        return samples.indices.compactMap { index in
            guard let value = values[index] else { segment += 1; return nil }
            let before = index > 0 ? values[index - 1] : nil
            let after = index + 1 < values.count ? values[index + 1] : nil
            return Point(id: index, date: samples[index].timestamp, value: max(0, value),
                segment: segment, isolated: before == nil && after == nil)
        }
    }

    var body: some View {
        let points = points
        let peak = points.map(\.value).max() ?? 0
        let maximum = max(peak > floor ? peak * 1.15 : floor, 0.0001)
        let end = samples.last?.timestamp ?? Date()
        let start = end.addingTimeInterval(-max(historySeconds, 1))
        let hovered = hoverDate.flatMap { date in
            points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
        }
        Chart {
            ForEach(points) { point in
                AreaMark(x: .value("Time", point.date), yStart: .value("Base", 0),
                    yEnd: .value("Value", point.value), series: .value("Series", point.segment))
                    .foregroundStyle(LinearGradient(colors: [color.opacity(0.4), color.opacity(0.03)],
                        startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Time", point.date), y: .value("Value", point.value),
                    series: .value("Series", point.segment))
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 1.4, lineJoin: .round))
                    .interpolationMethod(.monotone)
                if point.isolated {
                    PointMark(x: .value("Time", point.date), y: .value("Value", point.value))
                        .symbolSize(10).foregroundStyle(color)
                }
            }
            if let hovered {
                RuleMark(x: .value("Hover", hovered.date))
                    .foregroundStyle(Color.primary.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 0.75))
            }
        }
        .chartYScale(domain: 0...maximum)
        .chartXScale(domain: start...end)
        .chartXAxis(.hidden)
        .chartLegend(.hidden)
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, maximum / 2, maximum]) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                    .foregroundStyle(Color.primary.opacity(0.15))
                if showsAxis {
                    AxisValueLabel {
                        if let amount = value.as(Double.self) {
                            Text(format(amount)).font(.system(size: 8).monospacedDigit()).foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            guard let plot = proxy.plotFrame else { return }
                            hoverDate = proxy.value(atX: location.x - geometry[plot].origin.x)
                        case .ended: hoverDate = nil
                        }
                    }
            }
        }
        .overlay(alignment: .topLeading) {
            if let hovered {
                Text(format(hovered.value)).font(.system(size: 10, weight: .medium).monospacedDigit())
                    .padding(4).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .overlay {
            if points.isEmpty {
                Text(String(localized: "state.collecting", defaultValue: "Collecting"))
                    .font(.system(size: 9)).foregroundStyle(.tertiary)
            }
        }
        .frame(height: height)
        .onDisappear { hoverDate = nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "chart.recentTrend", defaultValue: "Recent trend"))
        .accessibilityValue(points.last.map { format($0.value) } ?? "–")
    }
}

/// Shared proportions for detail headers and selectable summary tiles.
struct MetricDetailNumber: View {
    let value: String
    var size: CGFloat = 24

    private var numberAndUnit: (number: String, unit: String) {
        guard value.first?.isNumber == true,
              let boundary = value.firstIndex(where: { !$0.isNumber && $0 != "." && $0 != "," }) else {
            return (value, "")
        }
        var number = String(value[..<boundary])
        let unit = value[boundary...].trimmingCharacters(in: .whitespaces)
        if unit == "%", number.hasSuffix(".0") { number.removeLast(2) }
        return (number, unit)
    }

    var body: some View {
        let parts = numberAndUnit
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(parts.number).font(.system(size: size, weight: .semibold, design: .rounded).monospacedDigit())
            if !parts.unit.isEmpty {
                Text(parts.unit).font(.system(size: size / 2, weight: .medium)).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
    }
}

enum MetricDetailPalette {
    static func color(_ id: MetricID) -> Color {
        switch id {
        case .cpu: .blue
        case .gpu: .purple
        case .memory: .green
        case .battery: .green
        case .disk: .teal
        case .network: .indigo
        case .fans: .orange
        case .sensors: .orange
        }
    }
}
