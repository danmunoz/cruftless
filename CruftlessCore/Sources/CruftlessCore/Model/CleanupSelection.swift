import Foundation

/// A stable row identity and current eligibility snapshot for cleanup selection.
public struct CleanupSelectionItem: Sendable, Hashable, Identifiable {
    public let id: String
    /// Allocated bytes, which planning hands to the executor.
    public let reclaimableBytes: Int64
    /// What deleting this item alone frees: the size a row shows and a selection sums.
    public let freeableBytes: Int64
    public let groupID: String?
    public let isSelectable: Bool
    public let disabledReason: String?
    /// The path the scan recorded this item under, which its location's `CloneSharing` is keyed by.
    public let sharingKey: String?

    public init(
        id: String,
        reclaimableBytes: Int64,
        freeableBytes: Int64? = nil,
        groupID: String? = nil,
        isSelectable: Bool,
        disabledReason: String? = nil,
        sharingKey: String? = nil
    ) {
        self.id = id
        self.reclaimableBytes = max(0, reclaimableBytes)
        self.freeableBytes = ItemSize(allocatedBytes: reclaimableBytes, freeableBytes: freeableBytes).freeableBytes
        self.groupID = groupID
        self.isSelectable = isSelectable
        self.disabledReason = disabledReason
        self.sharingKey = sharingKey
    }

    public var size: ItemSize {
        ItemSize(allocatedBytes: reclaimableBytes, freeableBytes: freeableBytes)
    }
}

/// Selection state keeps identities that disappear during refresh so a reviewed set never shrinks silently.
public struct CleanupSelection: Sendable, Equatable {
    public private(set) var selectedIDs: Set<String> = []

    public init(selectedIDs: Set<String> = []) {
        self.selectedIDs = selectedIDs
    }

    public var count: Int { selectedIDs.count }
    public var isEmpty: Bool { selectedIDs.isEmpty }

    public mutating func toggle(_ id: String, among items: [CleanupSelectionItem], allowsMultiple: Bool = true) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
            return
        }
        guard items.first(where: { $0.id == id })?.isSelectable == true else { return }
        if allowsMultiple {
            selectedIDs.insert(id)
        } else {
            selectedIDs = [id]
        }
    }

    public mutating func selectEligible(in items: [CleanupSelectionItem], groupID: String? = nil) {
        let eligible = items.filter { item in
            item.isSelectable && (groupID == nil || item.groupID == groupID)
        }
        selectedIDs.formUnion(eligible.map(\.id))
    }

    public mutating func selectOnly(_ id: String, among items: [CleanupSelectionItem]) {
        guard items.first(where: { $0.id == id })?.isSelectable == true else { return }
        selectedIDs = [id]
    }

    /// Replaces the selection with the selectable rows among `ids`, as a suggestion does.
    public mutating func replace(with ids: Set<String>, among items: [CleanupSelectionItem]) {
        selectedIDs = Set(items.filter { $0.isSelectable && ids.contains($0.id) }.map(\.id))
    }

    public mutating func clear() {
        selectedIDs.removeAll()
    }

    /// The selection's count, what it frees together, and any selected ids that no longer resolve.
    ///
    /// - Parameter sharing: The location's clone table; with it, clones shared among the selected items count once.
    public func resolution(in items: [CleanupSelectionItem], sharing: CloneSharing? = nil) -> CleanupSelectionResolution {
        let grouped = Dictionary(grouping: items, by: \.id)
        var selected: [CleanupSelectionItem] = []
        var invalid: Set<String> = []
        for id in selectedIDs {
            guard let matches = grouped[id], matches.count == 1,
                  let item = matches.first, item.isSelectable
            else {
                invalid.insert(id)
                continue
            }
            selected.append(item)
        }
        return CleanupSelectionResolution(
            selectedCount: selectedIDs.count,
            freeable: Self.freeableTotal(of: selected, sharing: sharing),
            invalidIDs: invalid
        )
    }

    private static func freeableTotal(of items: [CleanupSelectionItem], sharing: CloneSharing?) -> FreeableTotal {
        let keyed = items.compactMap { item in
            item.sharingKey.map { CloneSharing.Item(key: $0, freeableBytes: item.freeableBytes) }
        }
        guard let sharing, keyed.count == items.count else { return .sum(items.map(\.freeableBytes)) }
        // Sorted so the same selection asks the table the same question whatever order the set yields.
        return sharing.freeableBytes(of: keyed.sorted { $0.key < $1.key })
    }
}

public struct CleanupSelectionResolution: Sendable, Equatable {
    public let selectedCount: Int
    /// What the selected items free together, exact when the location's clone table could count it.
    public let freeable: FreeableTotal
    public let invalidIDs: Set<String>

    public init(selectedCount: Int, freeable: FreeableTotal, invalidIDs: Set<String>) {
        self.selectedCount = selectedCount
        self.freeable = freeable
        self.invalidIDs = invalidIDs
    }

    public var freeableBytes: Int64 {
        freeable.bytes
    }

    public var isValid: Bool { selectedCount > 0 && invalidIDs.isEmpty }
}
