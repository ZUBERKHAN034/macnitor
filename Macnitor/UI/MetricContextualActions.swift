import AppKit
import MetricsKit

enum MetricContextualAction: Equatable {
    case activityMonitor
    case storageSettings
    case batterySettings
    case copyLocalAddress

    static func actions(
        for metricID: MetricID,
        hasLocalAddress: Bool
    ) -> [MetricContextualAction] {
        switch metricID {
        case .cpu, .memory, .gpu:
            return [.activityMonitor]
        case .disk:
            return [.storageSettings]
        case .battery:
            return [.batterySettings]
        case .network:
            return hasLocalAddress
                ? [.activityMonitor, .copyLocalAddress]
                : [.activityMonitor]
        case .sensors, .fans:
            return []
        }
    }
}

@MainActor
enum MetricContextualActionRunner {
    static func run(
        _ action: MetricContextualAction,
        metricID: MetricID,
        localAddress: (interface: String, address: String)? = nil
    ) -> Bool {
        switch action {
        case .activityMonitor:
            return ActivityMonitorLauncher.open(tab: ActivityMonitorTab(metricID: metricID))
        case .storageSettings:
            return openSettings("com.apple.settings.Storage")
        case .batterySettings:
            return openSettings("com.apple.Battery-Settings.extension")
        case .copyLocalAddress:
            guard let localAddress else { return false }
            let visibleValue = "\(localAddress.address) (\(localAddress.interface))"
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            return pasteboard.setString(visibleValue, forType: .string)
        }
    }

    private static func openSettings(_ paneIdentifier: String) -> Bool {
        guard let url = URL(
            string: "x-apple.systempreferences:\(paneIdentifier)"
        ) else { return false }
        return NSWorkspace.shared.open(url)
    }
}

/// Activity Monitor's persisted toolbar order. GPU has no dedicated toolbar tab;
/// its process information is available alongside CPU activity.
enum ActivityMonitorTab: Int {
    case cpu = 0
    case memory = 1
    case energy = 2
    case disk = 3
    case network = 4

    init?(metricID: MetricID) {
        switch metricID {
        case .cpu, .gpu: self = .cpu
        case .memory: self = .memory
        case .battery: self = .energy
        case .disk: self = .disk
        case .network: self = .network
        case .sensors, .fans: return nil
        }
    }
}

/// Activity Monitor reads SelectedTab at launch and may overwrite it on exit.
/// This undocumented preference is best-effort: never force-quit the user's app.
@MainActor
enum ActivityMonitorLauncher {
    private static let bundleID = "com.apple.ActivityMonitor"
    private static var openingTask: Task<Void, Never>?
    private static var requestedTab: ActivityMonitorTab?

    /// Returns whether the application was found and the request was accepted.
    @discardableResult
    static func open(tab: ActivityMonitorTab?) -> Bool {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return false }
        // Coalesce clicks while waiting for termination. The most recent choice
        // before launch wins; clicks during launch do not start another restart.
        requestedTab = tab
        guard openingTask == nil else { return true }
        openingTask = Task { @MainActor in
            defer { openingTask = nil }
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            if requestedTab != nil {
                running.forEach { _ = $0.terminate() }
                for _ in 0..<60 {
                    guard running.contains(where: { !$0.isTerminated }) else { break }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                // If quitting was refused or timed out, only bring the app forward.
                // Writing while it is still running would race its exit-time save.
                if !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                    .contains(where: { !$0.isTerminated }), let tab = requestedTab {
                    CFPreferencesSetAppValue(
                        "SelectedTab" as CFString,
                        NSNumber(value: tab.rawValue),
                        bundleID as CFString
                    )
                    CFPreferencesAppSynchronize(bundleID as CFString)
                }
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            do {
                _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
            } catch {
                NSLog("Could not open Activity Monitor: %@", error.localizedDescription)
            }
        }
        return true
    }
}
