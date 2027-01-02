// Adapted from Atobar, https://github.com/loc-dp/atobar
// Upstream revision: df6e2127a24eabc451a771548c1291d9a08e2566
// SPDX-License-Identifier: GPL-3.0-only
// Changes: namespace isolation, Macnitor localization and system heading font.
// Full upstream sources and license are in ThirdParty/Atobar.
import SwiftUI

/// Atobar's shared detail presentation, isolated from Macnitor's existing views.
enum AtobarDetail {
    enum PopoverMetrics {
        static let width: CGFloat = 340
        static let cardRadius: CGFloat = 12
        static let cardPadding: CGFloat = 12
        static let sectionSpacing: CGFloat = 10
    }

    /// Atobar's low-contrast card layer over the native NSPopover material.
    struct CardSurface: View {
        var cornerRadius: CGFloat = PopoverMetrics.cardRadius
        var fillOpacity: Double = 0.05
        @Environment(\.colorSchemeContrast) private var contrast
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            shape
                .fill(reduceTransparency ? Color(nsColor: .controlBackgroundColor) : Color.primary.opacity(fillOpacity))
                .overlay {
                    shape.strokeBorder(Color.primary.opacity(contrast == .increased ? 0.25 : 0.06), lineWidth: 0.5)
                }
        }
    }

    struct PopoverCard<Content: View>: View {
        var title: String?
        var trailing: String?
        var trailingColor: Color = .secondary
        /// When set, the header gets a magnifying-glass button that toggles this flag (a search field).
        var searchActive: Binding<Bool>? = nil
        @ViewBuilder var content: Content

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                if title != nil || trailing != nil {
                    HStack(alignment: .firstTextBaseline) {
                        if let title {
                            Text((title).uppercased())
                                .font(.system(size: 10, weight: .semibold))
                                .tracking(0.5)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        if let searchActive {
                            Button {
                                searchActive.wrappedValue.toggle()
                            } label: {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(searchActive.wrappedValue ? Color.accentColor : Color.secondary)
                            }
                            .buttonStyle(.plain)
                            .help((searchActive.wrappedValue ? "Close search" : "Search processes"))
                        }
                        if let trailing {
                            Text((trailing))
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .foregroundStyle(trailingColor)
                                .lineLimit(1)
                        }
                    }
                }
                content
            }
            .padding(PopoverMetrics.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CardSurface())
        }
    }

    struct MetricHeader: View {
        let symbol: String
        let title: String
        let subtitle: String
        let value: String
        var valueColor: Color = .primary
        var tint: Color = .accentColor

        var body: some View {
            HStack(spacing: 10) {
                IconTile(symbol: symbol, tint: tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text((title))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text((subtitle))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                ValueWithUnit(value: value, color: valueColor, size: 24)
            }
        }
    }

    struct IconTile: View {
        let symbol: String
        let tint: Color
        var size: CGFloat = 30

        var body: some View {
            Image(systemName: symbol)
                .font(.system(size: size * 0.47, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                        .fill(tint.opacity(0.16))
                )
        }
    }

    struct ValueWithUnit: View {
        let value: String
        var color: Color = .primary
        var size: CGFloat = 24

        static func split(_ value: String) -> (number: String, unit: String) {
            let numeric = value.prefix { $0.isNumber || $0 == "." || $0 == "," || $0 == "-" }
            guard !numeric.isEmpty, numeric.contains(where: \.isNumber) else { return (value, "") }
            return (String(numeric), value.dropFirst(numeric.count).trimmingCharacters(in: .whitespaces))
        }

        var body: some View {
            let parts = Self.split(value)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text((parts.number))
                    .font(.system(size: size, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(color)
                if !parts.unit.isEmpty {
                    Text(parts.unit)
                        .font(.system(size: size * 0.5, weight: .medium, design: .rounded))
                        .foregroundStyle(color == .primary ? Color.secondary : color.opacity(0.8))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        }
    }

    struct StatItem: Identifiable {
        var id: String { label }
        let label: String
        let value: String
        var dot: Color?
        var valueColor: Color = .primary
    }

    struct StatGrid: View {
        let items: [StatItem]
        var columns: Int = 3

        var body: some View {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .leading), count: columns),
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            if let dot = item.dot {
                                Circle().fill(dot).frame(width: 6, height: 6)
                            }
                            Text((item.label))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        Text((item.value))
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(item.valueColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
            }
        }
    }

    struct Sparkline: View {
        let values: [Double]
        var color: Color = .accentColor
        var maxValue: Double?
        var filled = true
        /// false scales between the series' min and max, so slow drifts (memory) stay visible.
        var fromZero = true

        var body: some View {
            GeometryReader { geo in
                let hi = maxValue ?? (values.max() ?? 0)
                let lo = fromZero ? 0 : (values.min() ?? 0)
                let span = hi - lo
                let step = values.count > 1 ? geo.size.width / CGFloat(values.count - 1) : 0
                let pts: [CGPoint] = values.enumerated().map { i, v in
                    // A flat series sits in the middle instead of pinned to the top.
                    let f = span > max(abs(hi) * 0.002, 0.0001) ? (v - lo) / span : 0.5
                    return CGPoint(
                        x: CGFloat(i) * step,
                        y: geo.size.height - geo.size.height * CGFloat(min(1, max(0, f)))
                    )
                }
                ZStack {
                    if filled, let last = pts.last, pts.count > 1 {
                        Path { p in
                            p.move(to: CGPoint(x: 0, y: geo.size.height))
                            pts.forEach { p.addLine(to: $0) }
                            p.addLine(to: CGPoint(x: last.x, y: geo.size.height))
                            p.closeSubpath()
                        }
                        .fill(LinearGradient(colors: [color.opacity(0.3), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    }
                    Path { p in
                        guard let first = pts.first else { return }
                        p.move(to: first)
                        pts.dropFirst().forEach { p.addLine(to: $0) }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.1, lineJoin: .round))
                }
            }
        }
    }

    struct MetricTile: Identifiable {
        let id: String
        let label: String
        let value: String
        let values: [Double]
        let color: Color
        var maxValue: Double?
    }

    struct MetricTileRow: View {
        let tiles: [MetricTile]
        @Binding var selection: String

        var body: some View {
            HStack(spacing: 6) {
                ForEach(tiles) { tile in
                    let selected = tile.id == selection
                    Button {
                        selection = tile.id
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text((tile.label))
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(selected ? tile.color : .secondary)
                                .lineLimit(1)
                            ValueWithUnit(value: tile.value, size: 14)
                            Sparkline(values: Array(tile.values.suffix(30)), color: tile.color, maxValue: tile.maxValue)
                                .frame(height: 12)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(selected ? tile.color.opacity(0.12) : Color.primary.opacity(0.04))
                        )
                        .overlay(alignment: .bottom) {
                            if selected {
                                Capsule().fill(tile.color).frame(height: 2).padding(.horizontal, 8)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    struct ArcGauge: View {
        let value: Double
        let range: ClosedRange<Double>
        let label: String
        var caption: String?
        var captionColor: Color = .secondary
        /// Values where the arc turns orange and red.
        var warn: Double
        var critical: Double
        var size: CGFloat = 78

        var body: some View {
            ZStack {
                ArcGaugeRing(value: value, range: range, warn: warn, critical: critical, size: size)
                    .rotationEffect(.degrees(90))
                VStack(spacing: 0) {
                    ValueWithUnit(value: label, size: size * 0.23)
                    if let caption {
                        Text((caption))
                            .font(.system(size: max(9, size * 0.12), weight: .medium))
                            .foregroundStyle(captionColor)
                    }
                }
                .offset(y: size * 0.03)
            }
            .frame(width: size, height: size)
        }
    }

    struct ArcGaugeRing: View {
        let value: Double
        let range: ClosedRange<Double>
        let warn: Double
        let critical: Double
        let size: CGFloat

        private let startTrim = 0.1
        private let endTrim = 0.9

        private func trim(for v: Double) -> Double {
            let span = range.upperBound - range.lowerBound
            let f = span > 0 ? (min(range.upperBound, max(range.lowerBound, v)) - range.lowerBound) / span : 0
            return startTrim + f * (endTrim - startTrim)
        }

        var body: some View {
            let lineWidth = size * 0.09
            let warnStop = trim(for: warn)
            let critStop = trim(for: critical)
            let valueTrim = trim(for: value)
            ZStack {
                Circle()
                    .trim(from: startTrim, to: endTrim)
                    .stroke(Color.primary.opacity(0.09), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                Circle()
                    .trim(from: startTrim, to: valueTrim)
                    .stroke(
                        AngularGradient(
                            stops: [
                                .init(color: .green, location: 0),
                                .init(color: .green, location: max(0, warnStop - 0.05)),
                                .init(color: .orange, location: warnStop),
                                .init(color: .orange, location: max(warnStop, critStop - 0.04)),
                                .init(color: .red, location: critStop),
                                .init(color: .red, location: 1)
                            ],
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
                Circle()
                    .fill(Color.white)
                    .frame(width: lineWidth * 1.15, height: lineWidth * 1.15)
                    .shadow(color: .black.opacity(0.35), radius: 1)
                    .offset(x: (size - lineWidth) / 2)
                    .rotationEffect(.degrees(valueTrim * 360))
            }
            .padding(lineWidth / 2)
            .frame(width: size, height: size)
        }
    }

    struct HatchPattern: Shape {
        var spacing: CGFloat = 4

        func path(in rect: CGRect) -> Path {
            var p = Path()
            var x = rect.minX - rect.height
            while x < rect.maxX {
                p.move(to: CGPoint(x: x, y: rect.maxY))
                p.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
                x += spacing
            }
            return p
        }
    }

    struct UsageSegment: Identifiable {
        var id: String { label }
        let label: String
        let fraction: Double
        let color: Color
        var detail: String = ""
        /// Drawn striped: capacity in use but reclaimable on demand.
        var hatched = false
    }

    struct SegmentedUsageBar: View {
        let segments: [UsageSegment]
        var showLegend = true
        var legendColumns: Int?

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                GeometryReader { geo in
                    HStack(spacing: 1.5) {
                        ForEach(segments) { seg in
                            let width = max(0, geo.size.width * CGFloat(min(1, max(0, seg.fraction))) - 1.5)
                            if seg.hatched {
                                ZStack {
                                    Rectangle().fill(seg.color.opacity(0.15))
                                    HatchPattern().stroke(seg.color.opacity(0.85), lineWidth: 1)
                                }
                                .frame(width: width)
                                .clipped()
                            } else {
                                Rectangle().fill(seg.color).frame(width: width)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                }
                .frame(height: 9)
                if showLegend {
                    StatGrid(
                        items: segments.map { StatItem(label: $0.label, value: $0.detail, dot: $0.color) },
                        columns: legendColumns ?? min(4, max(1, segments.count))
                    )
                }
            }
        }
    }

    struct CapacityBar: View {
        let fraction: Double
        var color: Color = .accentColor
        /// Extra striped part after the solid fill (e.g. purgeable disk space).
        var hatchedFraction: Double = 0
        var height: CGFloat = 5

        var body: some View {
            GeometryReader { geo in
                let solid = geo.size.width * CGFloat(min(1, max(0, fraction)))
                let hatched = geo.size.width * CGFloat(min(1, max(0, hatchedFraction)))
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    if hatched > 0 {
                        HatchPattern(spacing: 3)
                            .stroke(color.opacity(0.75), lineWidth: 1)
                            .frame(width: solid + hatched)
                            .clipShape(Capsule())
                    }
                    if fraction > 0.001 {
                        Capsule()
                            .fill(color)
                            .frame(width: max(height * 0.6, solid))
                    }
                }
            }
            .frame(height: height)
        }
    }

    struct BatteryGlyph: View {
        let fraction: Double
        let charging: Bool
        var color: Color = .green
        var width: CGFloat = 64

        var body: some View {
            let height = width * 0.46
            HStack(spacing: 2) {
                ZStack {
                    RoundedRectangle(cornerRadius: height * 0.24, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.35), lineWidth: 1.5)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            HatchPattern(spacing: 4)
                                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
                            RoundedRectangle(cornerRadius: height * 0.14, style: .continuous)
                                .fill(color)
                                .frame(width: max(3, geo.size.width * CGFloat(min(1, max(0, fraction)))))
                        }
                        .clipShape(RoundedRectangle(cornerRadius: height * 0.14, style: .continuous))
                    }
                    .padding(3.5)
                    if charging {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: height * 0.55, weight: .bold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.35), radius: 1)
                    }
                }
                .frame(width: width, height: height)
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.primary.opacity(0.35))
                    .frame(width: 3, height: height * 0.36)
            }
        }
    }
}

// Upstream PairStats and SeriesPanel, with Macnitor owning bounded chart history.
extension AtobarDetail {
    struct PairStats: View {
        let items: [StatItem]

        var body: some View {
            HStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        Rectangle()
                            .fill(Color.primary.opacity(0.12))
                            .frame(width: 0.5, height: 30)
                            .padding(.horizontal, 12)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        ValueWithUnit(value: item.value, color: item.valueColor, size: 18)
                        HStack(spacing: 4) {
                            if let dot = item.dot {
                                Circle().fill(dot).frame(width: 6, height: 6)
                            }
                            Text(item.label)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    struct SeriesPanel<Chart: View>: View {
        let label: String
        let current: String
        let values: [Double?]
        let color: Color
        @ViewBuilder var chart: Chart
        let format: (Double) -> String

        var body: some View {
            let peak = values.compactMap { $0 }.filter(\.isFinite).max()
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Circle().fill(color).frame(width: 6, height: 6)
                    Text(label)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text(String(localized: "detail.peakRate", defaultValue: "peak \(peak.map(format) ?? "–")"))
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(.tertiary)
                    ValueWithUnit(value: current, size: 15)
                        .frame(minWidth: 70, alignment: .trailing)
                }
                chart
            }
        }
    }

}
