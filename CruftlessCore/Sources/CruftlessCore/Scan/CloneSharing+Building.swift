import Foundation

extension CloneSharing {
    /// Keeps the families a location completes but its items do not complete alone, once its roots are merged.
    ///
    /// - Parameters:
    ///   - openFamiliesByPath: Each recorded path's families with members outside that path.
    ///   - sizes: Every recorded path's size, across the location's roots.
    ///   - roots: Each walked root's path and total, so a root can be an item too.
    ///   - location: The location's merged tally, which still holds every family reaching outside it.
    static func build(
        openFamiliesByPath: [String: [CloneTally.OpenMember]],
        sizes: [String: SizeResult],
        roots: [(path: String, total: SizeResult)],
        location: SizeAccumulator,
        maximumMemberships: Int = CloneSharing.maximumMemberships
    ) -> CloneSharing {
        var families = ContiguousArray<Family>()
        var indexByKey: [CloneFamilyKey: UInt32] = [:]
        var memberships: [String: ContiguousArray<Membership>] = [:]
        var kept = 0

        for (path, open) in openFamiliesByPath {
            var itemMemberships = ContiguousArray<Membership>()
            for member in open where !location.hasOpenCloneFamily(member.key) {
                let index: UInt32
                if let known = indexByKey[member.key] {
                    index = known
                    families[Int(known)].sharedBytes = max(families[Int(known)].sharedBytes, member.sharedBytes)
                } else {
                    index = UInt32(families.count)
                    indexByKey[member.key] = index
                    families.append(Family(memberCount: member.memberCount, sharedBytes: member.sharedBytes))
                }
                itemMemberships.append(Membership(family: index, found: member.found))
            }
            kept += itemMemberships.count
            guard kept <= maximumMemberships else { return .capped }
            if !itemMemberships.isEmpty { memberships[path] = itemMemberships }
        }

        var freeable = sizes.mapValues { ItemSize($0).freeableBytes }
        for root in roots where sizes[root.path] == nil {
            freeable[root.path] = ItemSize(root.total).freeableBytes
            let rootMemberships = Self.rootMemberships(root.path, memberships: memberships, families: families)
            kept += rootMemberships.count
            guard kept <= maximumMemberships else { return .capped }
            if !rootMemberships.isEmpty { memberships[root.path] = rootMemberships }
        }
        return CloneSharing(families: families, membershipsByItem: memberships, freeableBytesByItem: freeable)
    }

    /// A root's families split with other roots: its immediate entries' memberships, less the families it completes.
    private static func rootMemberships(
        _ root: String,
        memberships: [String: ContiguousArray<Membership>],
        families: ContiguousArray<Family>
    ) -> ContiguousArray<Membership> {
        var found: [UInt32: UInt32] = [:]
        for (path, entries) in memberships where (path as NSString).deletingLastPathComponent == root {
            for entry in entries {
                found[entry.family, default: 0] += entry.found
            }
        }
        let open = found.filter { family, count in count < families[Int(family)].memberCount }
        return ContiguousArray(open.map { Membership(family: $0.key, found: $0.value) }.sorted { $0.family < $1.family })
    }
}
