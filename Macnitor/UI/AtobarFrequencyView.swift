import SwiftUI

/// Atobar's frequency sampler is demand-driven and released with the CPU detail view.
struct AtobarFrequencyView: View {
    @State private var reading: AtobarIOReportReading?
    @State private var hasEfficiencyFrequency = false
    @State private var hasPerformanceFrequency = false

    var body: some View {
        VStack(spacing: 0) {
            if hasEfficiencyFrequency || hasPerformanceFrequency {
                AtobarDetail.PopoverCard(title: String(localized: "detail.frequency", defaultValue: "Frequency")) {
                    if hasEfficiencyFrequency {
                        row(String(localized: "detail.eCluster", defaultValue: "E-cluster"), reading?.eClusterMHz)
                    }
                    if hasPerformanceFrequency {
                        row(String(localized: "detail.pCluster", defaultValue: "P-cluster"), reading?.pClusterMHz)
                    }
                }
            }
        }
        .task {
            let sampler = AtobarIOReportSampler()
            defer { sampler.reset() }
            while !Task.isCancelled {
                let next = await Task.detached(priority: .utility) { sampler.sample() }.value
                guard !Task.isCancelled else { return }
                reading = next
                hasEfficiencyFrequency = hasEfficiencyFrequency || next?.eClusterMHz != nil
                hasPerformanceFrequency = hasPerformanceFrequency || next?.pClusterMHz != nil
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func row(_ label: String, _ mhz: Double?) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(mhz.map { String(format: "%.0f MHz", $0) } ?? "–")
                .fontWeight(.medium).monospacedDigit()
        }.font(.system(size: 11))
    }
}
