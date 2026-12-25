import SwiftUI
import MetricsKit

/// Detail sections use a quiet inset surface so charts and facts remain readable
/// within both the glass popover and a standard detail window.
struct MetricDetailSection<Content: View>: View {
    var title: String? = nil
    var value: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.system(size: 12, weight: .semibold))
                    Spacer(minLength: 8)
                    if let value {
                        Text(value).font(.system(size: 12, weight: .medium).monospacedDigit())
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
            RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.07))
        }
    }
}

struct MetricDetailFacts: View {
    let rows: [(String, String)]
    var columns = 2

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: columns),
                  alignment: .leading, spacing: 12) {
            ForEach(rows, id: \.0) { row in
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.0).font(.system(size: 10)).foregroundStyle(.secondary)
                    Text(row.1).font(.system(size: 13, weight: .medium).monospacedDigit())
                        .lineLimit(2).minimumScaleFactor(0.85)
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

struct MetricDetailChart: View {
    let samples: [MetricSample]
    var key: String? = nil
    var color: Color = .accentColor
    var floor: Double = 1
    var format: (Double) -> String = { MetricFormat.percent($0, decimals: 0) }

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
                    for (date, value) in points {
                        guard let value else { hasPrevious = false; continue }
                        let point = CGPoint(
                            x: date.timeIntervalSince(first) / last.timeIntervalSince(first) * size.width,
                            y: size.height * (1 - min(max(value / maximum, 0), 1))
                        )
                        if hasPrevious { path.addLine(to: point) } else { path.move(to: point) }
                        hasPrevious = true
                    }
                    context.stroke(path, with: .color(color),
                                   style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                }
                .frame(height: 64)
                .overlay {
                    if values.count < 2 {
                        Text(String(localized: "state.collecting", defaultValue: "Collecting"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                VStack {
                    Text(format(maximum))
                    Spacer()
                    Text(format(0))
                }
                .font(.system(size: 9).monospacedDigit()).foregroundStyle(.tertiary)
                .frame(height: 64)
            }
            HStack {
                if let first = points.first?.0, let last = points.last?.0, last > first {
                    Text(first, style: .time)
                    Spacer()
                    Text(last, style: .time)
                }
            }
            .font(.system(size: 9).monospacedDigit()).foregroundStyle(.tertiary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "chart.recentTrend", defaultValue: "Recent trend"))
        .accessibilityValue(values.last.map(format) ?? "–")
    }
}
