import Foundation

/// Decides which items of a location's listing may be selected for cleanup, and why the others may not.
public enum CleanupEligibility {
    /// The listing entry a row plans against.
    public enum Action: Sendable, Hashable {
        case child(ChildEntry)
        case device(SimDevice)
        case runtime(SimRuntime)
    }

    /// What clearing an item does to it.
    public enum Verb: String, Sendable, Hashable {
        case delete
        case erase
    }

    /// One listing entry with its selection identity, eligibility and planning target.
    public struct Row: Sendable, Hashable, Identifiable {
        public let item: CleanupSelectionItem
        public let action: Action
        public let verb: Verb
        /// The name the listing shows for this item, which refusal copy uses in place of the id.
        public let name: String
        /// True for a recognized Gradle cache entry that no user-protected path intersects.
        public let isEligibleGradleCacheEntry: Bool

        public var id: String {
            item.id
        }

        package init(
            item: CleanupSelectionItem,
            action: Action,
            verb: Verb,
            name: String,
            isEligibleGradleCacheEntry: Bool = false
        ) {
            self.item = item
            self.action = action
            self.verb = verb
            self.name = name
            self.isEligibleGradleCacheEntry = isEligibleGradleCacheEntry
        }
    }

    /// The rows a selection over `contents` offers, in listing order.
    public static func rows(
        for location: TrackedLocation,
        contents: DrillDownContent,
        protectedPaths: ProtectedPaths
    ) -> [Row] {
        if let children = contents.children { return childRows(children, location: location, protectedPaths: protectedPaths) }
        if let listing = contents.devices { return deviceRows(listing, protectedPaths: protectedPaths) }
        if let runtimes = contents.runtimes { return runtimeRows(runtimes, protectedPaths: protectedPaths) }
        return []
    }

    /// What clearing `device` does: XCTest devices and devices whose runtime is confirmed missing are deleted, the rest erased.
    public static func verb(for device: SimDevice) -> Verb {
        device.deviceSet.kind == .xctest || device.runtimeAvailability.isConfirmedMissing ? .delete : .erase
    }

    private static func childRows(
        _ children: [ChildEntry],
        location: TrackedLocation,
        protectedPaths: ProtectedPaths
    ) -> [Row] {
        let isGradleCaches = location.id == LocationCatalog.gradleCaches.id
        let cacheRoots = isGradleCaches ? location.resolveRoots() : []
        return children.map { child in
            let recognizedGradle = isGradleCaches && GradleCacheEntryPolicy.isEligible(child, cacheRoots: cacheRoots)
            let eligibleGradle = recognizedGradle && !protectedPaths.intersectsCustomProtection(child.url)
            let reason = childDisabledReason(
                child,
                location: location,
                protectedPaths: protectedPaths,
                recognizedGradle: recognizedGradle,
                eligibleGradle: eligibleGradle
            )
            return Row(
                item: CleanupSelectionItem(
                    id: child.id,
                    reclaimableBytes: child.reclaimableBytes,
                    freeableBytes: child.freeableBytes,
                    groupID: location.id,
                    isSelectable: reason == nil,
                    disabledReason: reason,
                    sharingKey: CloneSharing.key(for: child.url)
                ),
                action: .child(child),
                verb: .delete,
                name: displayName(child, location: location),
                isEligibleGradleCacheEntry: eligibleGradle
            )
        }
    }

    private static func childDisabledReason(
        _ child: ChildEntry,
        location: TrackedLocation,
        protectedPaths: ProtectedPaths,
        recognizedGradle: Bool,
        eligibleGradle: Bool
    ) -> String? {
        if child.isFlagged { return "Flagged items can only be reviewed individually." }
        if recognizedGradle && !eligibleGradle { return "This entry intersects a path you marked as protected." }
        if !eligibleGradle && (protectedPaths.isProtected(child.url)
            || protectedPaths.containsProtectedDescendant(in: child.url)) {
            return "This item or a path inside it is protected."
        }
        if eligibleGradle { return nil }
        if location.mutationPolicy.isReadOnly { return "This location is read-only in Cruftless." }
        if !location.tier.isDeletable || !child.tier.isDeletable {
            return "This item can only be revealed or inspected."
        }
        return nil
    }

    private static func deviceRows(
        _ listing: (devices: [SimDevice], sizes: [String: ItemSize]),
        protectedPaths: ProtectedPaths
    ) -> [Row] {
        listing.devices.map { device in
            let unavailable = device.runtimeAvailability.isConfirmedMissing
            let groupID = "\(device.deviceSet.id):\(unavailable ? "runtime-removed" : device.runtime)"
            let protected = protectedPaths.intersectsCustomProtection(device.deviceDirectory)
                || protectedPaths.containsCustomProtectedPath(in: device.deviceDirectory)
            let protectionReason: String? = protected ? "This simulator contains a protected path." : nil
            let availabilityReason: String? = if case let .unknown(reason) = device.runtimeAvailability { reason } else { nil }
            let reason = device.mutationIssue ?? protectionReason ?? availabilityReason
            return Row(
                item: CleanupSelectionItem(
                    id: device.id,
                    reclaimableBytes: listing.sizes[device.udid]?.allocatedBytes ?? 0,
                    freeableBytes: listing.sizes[device.udid]?.freeableBytes,
                    groupID: groupID,
                    isSelectable: reason == nil,
                    disabledReason: reason,
                    sharingKey: CloneSharing.key(for: device.deviceDirectory)
                ),
                action: .device(device),
                verb: verb(for: device),
                name: device.name
            )
        }
    }

    private static func runtimeRows(_ runtimes: [SimRuntime], protectedPaths: ProtectedPaths) -> [Row] {
        runtimes.map { runtime in
            let reason = runtimeDisabledReason(runtime, protectedPaths: protectedPaths)
            return Row(
                item: CleanupSelectionItem(
                    id: runtime.id,
                    reclaimableBytes: runtime.sizeBytes,
                    isSelectable: reason == nil,
                    disabledReason: reason
                ),
                action: .runtime(runtime),
                verb: .delete,
                name: runtime.name
            )
        }
    }

    private static func runtimeDisabledReason(_ runtime: SimRuntime, protectedPaths: ProtectedPaths) -> String? {
        if case let .unavailable(reason) = runtime.mutationCapability { return reason }
        let store = URL(fileURLWithPath: "/Library/Developer/CoreSimulator", isDirectory: true)
        if protectedPaths.intersectsCustomProtection(store) {
            return "A protected path intersects the simulator runtime store."
        }
        if runtime.state.isBeingDeleted { return "CoreSimulator is already removing this runtime." }
        if !runtime.sizeIsKnown { return "The runtime footprint could not be measured." }
        if !runtime.isDeletable { return "This runtime is bundled with Xcode." }
        return nil
    }

    private static func displayName(_ child: ChildEntry, location: TrackedLocation) -> String {
        switch location.id {
        case LocationCatalog.deviceSupport.id: Naming.deviceSupportFolder(child.name)
        case LocationCatalog.derivedData.id: Naming.derivedDataFolder(child.name)
        default: child.name
        }
    }
}
