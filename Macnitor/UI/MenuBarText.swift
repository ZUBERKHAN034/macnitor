import Foundation
import CoreGraphics
import MetricsKit

/// Produces the per-module menu bar string and whether to show a sparkline.
///
/// Menu bar strings are numeric/symbolic (not natural language) so they are not
/// localized; user-facing prose lives in the popover/settings via String Catalog.
enum MenuBarText {
    // Atobar UnitFormatter.formatCompactScaled, adapted for optional byte readings.
    static func compactNetworkRate(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return "–" }
        let units = ["B", "KB", "MB", "GB", "TB", "PB", "EB", "ZB", "YB"]
        var amount = value
        var index = 0
        // Promote before rounding would produce a fourth digit (for example 1000KB).
        while amount >= 999.5 - 1e-9 && index < units.count - 1 { amount /= 1000; index += 1 }
        return String(format: index == 0 || amount >= 9.95 ? "%.0f%@" : "%.1f%@", amount, units[index])
    }

    static func showsSparkline(_ id: MetricID) -> Bool {
        switch id {
        case .cpu, .memory, .gpu: return true
        default: return false
        }
    }

    static func string(for id: MetricID, sample: MetricSample) -> String {
        switch id {
        case .cpu:
            return MetricFormat.percent(sample.value, decimals: 0)
        case .memory:
            return MetricFormat.percent(sample.value, decimals: 0)
        case .battery:
            let pct = Int((sample.value * 100).rounded())
            let charging = (sample.detail["charging"] ?? 0) > 0
            return "\(charging ? "⚡" : "")\(pct)%"
        case .network:
            // Stacked two lines (down over up) so the item stays narrow. The renderer
            // splits on the newline and draws each line right-aligned in a small font.
            let down = sample.detail["down"]
            let up = sample.detail["up"]
            return "↓\(compactNetworkRate(down))\n↑\(compactNetworkRate(up))"
        case .disk:
            return MetricFormat.percent(sample.value, decimals: 0)
        case .sensors:
            // value is °C (not normalized); show the hottest CPU-cluster temp.
            return "\(Int(sample.value.rounded()))°"
        case .fans:
            // Show the fastest fan's RPM compactly (e.g. "2.4K").
            return MetricFormat.menuRate(sample.detail["maxRpm"] ?? 0)
        default:
            return MetricFormat.percent(sample.value, decimals: 0)
        }
    }
}

/// Shared triangle geometry; coordinates use a top-left origin.
enum NetworkTrafficDirection {
    case download, upload

    func path(in rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        let base = self == .download ? rect.minY : rect.maxY
        let tip = self == .download ? rect.maxY : rect.minY
        path.move(to: CGPoint(x: rect.minX, y: base))
        path.addLine(to: CGPoint(x: rect.maxX, y: base))
        path.addLine(to: CGPoint(x: rect.midX, y: tip))
        path.closeSubpath()
        return path
    }
}
