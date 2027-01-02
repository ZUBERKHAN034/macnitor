import Foundation
import MetricsKit

/// Where a module's readings appear in the menu bar.
///
/// This is a choice per module, not one mode for the whole menu bar. Someone who wants
/// CPU in view every second and Disk and Battery only when asked can have exactly that:
/// CPU takes its own items, the other two become cards in the Dashboard's dashboard.
/// A single global "style" could not express it.
///
/// The raw values are persisted and must never change.
enum MenuBarPlacement: String, CaseIterable, Identifiable {
    /// One status item per chosen component — a reading always in view.
    case ownItems
    /// A card in the Dashboard, a click away.
    case grouped
    /// Both: items in the menu bar and a card in the Dashboard.
    case both
    /// Not shown, and not sampled for the menu bar's sake.
    case off

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .ownItems:
            return String(
                localized: "placement.ownItems",
                defaultValue: "Menu bar"
            )
        case .grouped:
            // Named for where it goes, not for what happens to it: "Grouped" left the
            // obvious question — grouped into what? — unanswered on screen.
            return String(
                localized: "placement.grouped",
                defaultValue: "Dashboard"
            )
        case .both:
            return String(
                localized: "placement.both",
                defaultValue: "Both"
            )
        case .off:
            return String(localized: "placement.off", defaultValue: "Off")
        }
    }
}

extension MenuBarPlacement {
    /// GPU readings now live inside CPU. Keep an existing CPU placement intact;
    /// an installation showing only GPU keeps access through a CPU replacement.
    static func mergingGPUIntoCPU(
        components: [MetricID: Set<MenuBarComponent>],
        grouped: Set<MetricID>,
        order: [String]
    ) -> (components: [MetricID: Set<MenuBarComponent>], grouped: Set<MetricID>, order: [String]) {
        var components = components
        var grouped = grouped
        let cpuWasVisible = !(components[.cpu] ?? []).isEmpty || grouped.contains(.cpu)
        let gpuComponents = components.removeValue(forKey: .gpu) ?? []
        let hadGPUCard = grouped.remove(.gpu) != nil
        if !cpuWasVisible {
            if !gpuComponents.isEmpty { components[.cpu] = [.valueGraph] }
            if hadGPUCard { grouped.insert(.cpu) }
        }
        let gpuKey = MetricID.gpu.rawValue
        let cpuKey = MetricID.cpu.rawValue
        let hadCPUOrder = order.contains(cpuKey)
        var seen = Set<String>()
        let migratedOrder = order.compactMap { identifier -> String? in
            if identifier == gpuKey, hadCPUOrder { return nil }
            let migrated = identifier == gpuKey ? cpuKey : identifier
            return seen.insert(migrated).inserted ? migrated : nil
        }
        return (components, grouped, migratedOrder)
    }

    /// What a clean install puts in the Dashboard: the two readings everyone wants and
    /// nothing else. They start as cards rather than as items because the menu bar is
    /// the scarce surface — a first run leaves exactly one icon there, and a module
    /// earns its own item by being asked for one.
    static let defaultGroupedModules: [MetricID] = [.cpu, .memory]

    /// Where a module currently is, derived from the two sets that actually decide it.
    ///
    /// The sets stay the source of truth rather than a stored placement per module,
    /// because a module's components and its card are what the menu bar is built from;
    /// a third stored value could disagree with them. That is also why a module in the
    /// Dashboard alone holds no components: with them kept "for later", `.grouped` and
    /// `.both` would look identical here and the pair could not be told apart.
    static func placement(
        of id: MetricID,
        enabledComponents: [MetricID: Set<MenuBarComponent>],
        groupedModules: Set<MetricID>
    ) -> MenuBarPlacement {
        let hasItems = !(enabledComponents[id] ?? []).isEmpty
        switch (groupedModules.contains(id), hasItems) {
        case (true, true): return .both
        case (true, false): return .grouped
        case (false, true): return .ownItems
        case (false, false): return .off
        }
    }

    /// Whether a module in this placement draws status items of its own.
    var showsOwnItems: Bool { self == .ownItems || self == .both }

    /// Modules the app watches — samples, publishes to widgets, and lists in summaries.
    /// A module earns this by being visible somewhere, its own item or a card.
    static func watchedModules(
        available: [MetricID],
        enabledComponents: [MetricID: Set<MenuBarComponent>],
        groupedModules: Set<MetricID>
    ) -> Set<MetricID> {
        Set(available.filter {
            placement(
                of: $0,
                enabledComponents: enabledComponents,
                groupedModules: groupedModules
            ) != .off
        })
    }

    /// Identity of every status item the menu bar shows, in display order, so a rebuild
    /// happens when the list changes and not when a value does.
    ///
    /// The Dashboard leads it when it is there, and it is **one entry however many cards
    /// it holds** — so grouping a module changes no status item unless it is the first
    /// card, which brings the item back, or the last, which can take it away.
    static func itemKeys(
        orderedItems: [(module: MetricID, component: MenuBarComponent)],
        showsDashboardItem: Bool
    ) -> [String] {
        (showsDashboardItem ? [dashboardItemKey] : [])
            + orderedItems.map { "\($0.module.rawValue)|\($0.component.rawValue)" }
    }

    // AppKit persists the status item's position under this key. Keep it stable.
    static let dashboardItemKey = "mectrics"

    /// The grouped modules as stored, falling back to `whenUnset`, and never a module
    /// this Mac cannot report. An empty stored list is a choice and stays empty.
    static func groupedModules(
        stored: [String]?,
        available: [MetricID],
        whenUnset: Set<MetricID>
    ) -> Set<MetricID> {
        guard let stored else { return whenUnset.intersection(available) }
        return Set(stored.compactMap(MetricID.init(rawValue:)).filter(available.contains))
    }

    /// What the Dashboard holds on a Mac that has never run Macnitor — and on one that
    /// has, which is nothing.
    ///
    /// **An upgrade must leave the menu bar exactly as it was.** Versions before this one
    /// had no Dashboard, so a Mac arriving from one has never been asked which readings
    /// belong in it, and moving its CPU and memory into cards would rearrange a menu bar
    /// its owner arranged. A first run has no menu bar to preserve, so it starts with the
    /// two readings everyone wants behind one icon.
    static func firstRunGroupedModules(
        hasExistingMenuBar: Bool,
        available: [MetricID]
    ) -> Set<MetricID> {
        guard !hasExistingMenuBar else { return [] }
        return Set(defaultGroupedModules.filter(available.contains))
    }

    /// Whether the Dashboard icon is in the menu bar before anyone has said either way.
    ///
    /// On an upgrade it stands exactly where the Compact Health item it replaces stood:
    /// that item is gone, and its slot is the one place a new icon can appear without
    /// being a menu bar change nobody asked for. Someone who never had it gets no new
    /// icon and hears about the Dashboard from What's New instead.
    static func firstRunDashboardItemEnabled(
        hasExistingMenuBar: Bool,
        hadCompactHealthItem: Bool
    ) -> Bool {
        hasExistingMenuBar ? hadCompactHealthItem : true
    }

    /// Whether the Dashboard icon may be hidden, given what the menu bar would keep.
    ///
    /// It may not be hidden while any alert rule routes to health — the icon is the one
    /// place a rule alerts — or while nothing else would remain to click. Hiding is a
    /// choice a person makes; an empty menu bar with no way back is not a choice it is
    /// fair to offer.
    static func canHideDashboardIcon(
        healthRoutedMetricIDs: Set<MetricID>,
        orderedOwnItems: [(module: MetricID, component: MenuBarComponent)]
    ) -> Bool {
        healthRoutedMetricIDs.isEmpty && !orderedOwnItems.isEmpty
    }

    /// Whether the Dashboard icon is in the menu bar, from the three things that decide
    /// it: the master visibility switch, the kept-when-empty flag, and whether anything
    /// is grouped into it. With the master switch on (its default) this is exactly the
    /// behavior Macnitor had before the icon could be hidden.
    static func showsDashboardItem(
        grouped: Set<MetricID>,
        keptWhenEmpty: Bool,
        iconVisible: Bool
    ) -> Bool {
        iconVisible && (keptWhenEmpty || !grouped.isEmpty)
    }
}
