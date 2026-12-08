import Foundation

public extension ScanEngine {
    func cachedInventory() -> Inventory? {
        cachedCurrentInventory
    }

    /// Drops everything measured; with a generation, only when it is newer than the one already admitted.
    func invalidate(generation: UInt64? = nil) {
        guard let generation else {
            clearCaches()
            return
        }
        _ = adopt(generation)
    }

    /// Admits a request's generation, and reports whether it may run; a newer one discards what older ones measured.
    internal func adopt(_ generation: UInt64) -> Bool {
        guard generation >= currentGeneration else { return false }
        if generation > currentGeneration {
            currentGeneration = generation
            clearCaches()
        }
        return true
    }

    private func clearCaches() {
        cachedCurrentInventory = nil
        childSizeCache = [:]
        cachedGradleCacheCleanableBytes = 0
    }

    /// Sizes of a location's immediate children, keyed by name, flattened across its roots.
    func childSizes(for locationId: String) -> [String: Int64] {
        guard let byRoot = childSizeCache[locationId] else { return [:] }
        return Self.immediateChildSizes(in: byRoot)
    }

    /// What a plan's simulator targets can return, from this session's scan of the one location they belong to.
    func spaceSettleExpectation(for plan: DeletionPlan) -> SpaceSettleExpectation {
        let devices = plan.items.filter { $0.simulatorUDID != nil }
        guard !devices.isEmpty, plan.affectedLocationIds.count == 1, let locationId = plan.affectedLocationIds.first,
              let byRoot = childSizeCache[locationId] else { return .unmeasured }
        let exclusive = Self.immediateChildSizes(in: byRoot, measuring: \.exclusiveBytes)
        var byTarget: [String: Int64] = [:]
        for device in devices {
            if let udid = device.simulatorUDID, let bytes = exclusive[udid] {
                byTarget[device.id] = bytes
            }
        }
        let footprint = cachedCurrentInventory?.entries.first { $0.id == locationId }.map {
            SpaceSettleExpectation.LocationFootprint(allocatedBytes: $0.reclaimableBytes, freeableBytes: $0.freeableBytes)
        }
        return SpaceSettleExpectation(exclusiveBytesByTargetID: byTarget, location: footprint)
    }
}
