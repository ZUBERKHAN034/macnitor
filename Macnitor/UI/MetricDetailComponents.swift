import SwiftUI
import MetricsKit

/// Detail sections use a quiet inset surface so charts and facts remain readable
/// within both the glass popover and a standard detail window.
struct MetricDetailSection<Content: View>: View {
    var title: String? = nil
    var value: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                HStack(alignment: .firstTextBaseline) {
                    Text(title.uppercased()).font(.system(size: 10, weight: .semibold))
                        .tracking(0.5).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    if let value {
                        Text(value).font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.06), lineWidth: 0.5)
        }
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
            Picker(String(localized: "detail.historyRange", defaultValue: "History range"), selection: $seconds) {
                Text("1m").tag(60.0)
                Text("5m").tag(300.0)
            }
            .labelsHidden().pickerStyle(.segmented).controlSize(.mini).fixedSize().tint(.orange)
        }
    }
}

struct MetricDetailChart: View {
    let samples: [MetricSample]
    var key: String? = nil
    var color: Color = .accentColor
    var floor: Double = 1
    var format: (Double) -> String = { MetricFormat.percent($0, decimals: 0) }

    var height: CGFloat = 80
    var showsAxis = true
    var showsTimestamps = false

    private var readings: [(Date, Double?)] {
        samples.map { sample in
            let value = key.map { sample.detail[$0] } ?? sample.value
            return (sample.timestamp, value.flatMap { $0.isFinite ? $0 : nil })
        }
    }

    var body: some View {
        let points = readings
        let values = points.compactMap(\.1)
        let maximum = max(values.max() ?? 0, floor, 0.0001)
        VStack(spacing: 5) {
            HStack(alignment: .top, spacing: 6) {
                Canvas { context, size in
                    for fraction in [0.0, 0.5, 1.0] {
                        var grid = Path()
                        grid.move(to: CGPoint(x: 0, y: size.height * fraction))
                        grid.addLine(to: CGPoint(x: size.width, y: size.height * fraction))
                        context.stroke(grid, with: .color(.secondary.opacity(0.15)),
                                       style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    }
                    guard let first = points.first?.0, let last = points.last?.0,
                          last > first else { return }
                    var path = Path()
                    var hasPrevious = false
                    var segment: [CGPoint] = []
                    func fillSegment() {
                        guard let first = segment.first, let last = segment.last, segment.count > 1 else { return }
                        var area = Path()
                        area.move(to: CGPoint(x: first.x, y: size.height))
                        for point in segment { area.addLine(to: point) }
                        area.addLine(to: CGPoint(x: last.x, y: size.height))
                        area.closeSubpath()
                        context.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.24), color.opacity(0.015)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                    }
                    for (date, value) in points {
                        guard let value else { fillSegment(); segment.removeAll(keepingCapacity: true); hasPrevious = false; continue }
                        let point = CGPoint(
                            x: date.timeIntervalSince(first) / last.timeIntervalSince(first) * size.width,
                            y: size.height * (1 - min(max(value / maximum, 0), 1))
                        )
                        if hasPrevious { path.addLine(to: point) } else { path.move(to: point) }
                        segment.append(point)
                        hasPrevious = true
                    }
                    fillSegment()
                    context.stroke(path, with: .color(color),
                                   style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                }
                .frame(height: height)
                .overlay {
                    if values.count < 2 {
                        Text(String(localized: "state.collecting", defaultValue: "Collecting"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if showsAxis {
                VStack {
                    Text(format(maximum))
                    Spacer()
                    Text(format(maximum / 2))
                    Spacer()
                    Text(format(0))
                }
                .font(.system(size: 9).monospacedDigit()).foregroundStyle(.tertiary)
                .frame(height: height)
                }
            }
            if showsTimestamps {
            HStack {
                if let first = points.first?.0, let last = points.last?.0, last > first {
                    Text(first, style: .time)
                    Spacer()
                    Text(last, style: .time)
                }
            }
            .font(.system(size: 9).monospacedDigit()).foregroundStyle(.tertiary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "chart.recentTrend", defaultValue: "Recent trend"))
        .accessibilityValue(values.last.map(format) ?? "–")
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
        case .gpu: .pink
        case .memory: .purple
        case .battery: .green
        case .disk: .teal
        case .network: .cyan
        case .fans: .orange
        case .sensors: .red
        }
    }
}
