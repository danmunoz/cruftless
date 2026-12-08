import CruftlessCore
import Foundation
import Observation

enum CleanupSelectionStage: Equatable {
    case selection
    case gradleRisk(ChildEntry)
    case review
    case executing
    case result
}

typealias CleanupSelectionAction = CleanupEligibility.Action

struct CleanupSelectionRow: Identifiable, Hashable {
    /// The Core row this display row shows, which planning takes as is.
    let eligibility: CleanupEligibility.Row
    let title: String
    let subtitle: String?
    let actionLabel: String?
    let groupTitle: String?
    var titleTag: RowTitleTag?

    var selectionItem: CleanupSelectionItem {
        eligibility.item
    }

    var action: CleanupSelectionAction {
        eligibility.action
    }

    var id: String {
        selectionItem.id
    }

    var disabledReason: String? {
        selectionItem.disabledReason
    }

    var accessibilityTitle: String {
        titleTag.map { "\(title), \($0.text)" } ?? title
    }
}

struct CleanupSelectionGroup: Identifiable, Hashable {
    let id: String
    let title: String
    let rows: [CleanupSelectionRow]
}

@MainActor
@Observable
final class CleanupSelectionSession {
    let location: TrackedLocation
    var policyGeneration: UInt64
    var rows: [CleanupSelectionRow] = []
    var groups: [CleanupSelectionGroup] = []
    var notes: [String] = []
    var selection = CleanupSelection()
    var stage: CleanupSelectionStage = .selection
    var notice: String?
    var isReady = false
    var isRefreshing = false
    var reviewPlan: DeletionPlan?
    var reviewFreeSpaceBytes: Int64?
    var result: DeletionResult?
    var freeSpaceDelta: FreeSpaceDelta?
    /// Clone families split between this listing's items, from the walk that produced the rows.
    var cloneSharing: CloneSharing?
    /// The command-line request this selection was opened for, while it is open.
    var agentRequestID: UUID?

    @ObservationIgnored var executionTask: Task<Void, Never>?

    init(location: TrackedLocation, policyGeneration: UInt64 = 0) {
        self.location = location
        self.policyGeneration = policyGeneration
    }

    var resolution: CleanupSelectionResolution {
        selection.resolution(in: rows.map(\.selectionItem), sharing: cloneSharing)
    }

    var canReview: Bool {
        isReady && !isRefreshing && resolution.isValid && reviewPlan == nil
    }

    var selectedRows: [CleanupSelectionRow]? {
        let ids = selection.selectedIDs
        let matches = rows.filter { ids.contains($0.id) }
        guard matches.count == ids.count,
              Set(matches.map(\.id)).count == ids.count,
              matches.allSatisfy(\.selectionItem.isSelectable)
        else { return nil }
        return matches
    }

    func update(
        contents: DrillDownContent,
        cloneSharing: CloneSharing?,
        isScanned: Bool,
        failure: String?,
        protectedPaths: ProtectedPaths
    ) {
        let previousRows = rows
        let previousNotes = notes
        rows = Self.rows(for: location, contents: contents, protectedPaths: protectedPaths)
        self.cloneSharing = cloneSharing
        let grouped = Dictionary(grouping: rows) { $0.selectionItem.groupID ?? location.id }
        groups = grouped.keys.sorted { lhs, rhs in
            let leftTitle = grouped[lhs]?.first?.groupTitle ?? location.title
            let rightTitle = grouped[rhs]?.first?.groupTitle ?? location.title
            if leftTitle == "Runtime removed" { return true }
            if rightTitle == "Runtime removed" { return false }
            return leftTitle.localizedStandardCompare(rightTitle) == .orderedAscending
        }.map { id in
            CleanupSelectionGroup(
                id: id,
                title: grouped[id]?.first?.groupTitle ?? location.title,
                rows: grouped[id] ?? []
            )
        }
        notes = Self.notes(for: contents)
        isReady = isScanned && failure == nil && !contents.isUnavailable
        isRefreshing = false
        if stage == .executing || stage == .result {
            // The selected rows leave the inventory as they are deleted; that is progress, not a stale selection.
        } else if let failure {
            notice = failure
        } else if !isReady {
            notice = "Cruftless needs a completed scan of this location before it can review a selection."
        } else if !resolution.invalidIDs.isEmpty {
            notice = "Some selected items changed or disappeared. Clear Selection to resolve them before review."
        } else {
            notice = nil
        }
        let hasPendingReview = switch stage {
        case .review, .gradleRisk: true
        default: false
        }
        if hasPendingReview, previousRows != rows || previousNotes != notes || !isReady {
            reviewPlan = nil
            stage = .selection
            if failure == nil {
                notice = "The inventory changed. Review the current selection again."
            }
        }
    }

    func invalidate(
        message: String,
        policyChanged: Bool = false,
        invalidateReview: Bool = false,
        isRefreshing: Bool = true
    ) {
        if case .executing = stage { return }
        if case .result = stage { return }
        isReady = false
        self.isRefreshing = isRefreshing
        notice = message
        if policyChanged || invalidateReview {
            switch stage {
            case .review, .gradleRisk:
                reviewPlan = nil
                stage = .selection
            case .selection, .executing, .result:
                break
            }
        }
    }
}

extension CleanupSelectionSession {
    private static func rows(
        for location: TrackedLocation,
        contents: DrillDownContent,
        protectedPaths: ProtectedPaths
    ) -> [CleanupSelectionRow] {
        CleanupEligibility.rows(for: location, contents: contents, protectedPaths: protectedPaths).map { row in
            switch row.action {
            case let .child(child): childRow(row, child: child)
            case let .device(device): deviceRow(row, device: device)
            case let .runtime(runtime): runtimeRow(row, runtime: runtime)
            }
        }
    }

    private static func childRow(_ row: CleanupEligibility.Row, child: ChildEntry) -> CleanupSelectionRow {
        let path = child.url.path(percentEncoded: false)
        let subtitle = row.isEligibleGradleCacheEntry
            ? "Recognized cache · one entry per attempt · \(path)"
            : child.workspace?.selectionSubtitle ?? path
        return CleanupSelectionRow(
            eligibility: row,
            title: row.name,
            subtitle: subtitle,
            actionLabel: DesignTokens.actionLabel(for: child.tier),
            groupTitle: nil,
            titleTag: child.isOrphanedProject ? .orphaned : nil
        )
    }

    private static func deviceRow(_ row: CleanupEligibility.Row, device: SimDevice) -> CleanupSelectionRow {
        let unavailable = device.runtimeAvailability.isConfirmedMissing
        let action = device.deviceSet.kind == .xctest
            ? (device.state.isShutdown ? "Delete Test Simulator" : nil)
            : deviceAction(for: device, verb: row.verb)
        let stateLabel = unavailable ? "Can't boot" : (device.state.isBooted ? "Booted" : nil)
        let availabilityLabel: String? = switch device.runtimeAvailability {
        case .available: nil
        case let .installedUnavailable(reason): "Runtime installed but unavailable · \(reason)"
        case .missing: "Runtime removed"
        case let .unknown(reason): "Runtime status unknown · \(reason)"
        }
        let captionParts: [String?] = [Naming.runtime(identifier: device.runtime), stateLabel, availabilityLabel,
                                       device.deviceSet.kind == .xctest ? "…\(device.udid.suffix(6))" : nil]
        let caption = captionParts.compactMap(\.self).joined(separator: " · ")
        return CleanupSelectionRow(
            eligibility: row,
            title: row.name,
            subtitle: row.item.disabledReason ?? caption,
            actionLabel: action,
            groupTitle: unavailable ? "Runtime removed" :
                (device.deviceSet.kind == .xctest ? "Xcode test simulators" : Naming.runtime(identifier: device.runtime))
        )
    }

    private static func runtimeRow(_ row: CleanupEligibility.Row, runtime: SimRuntime) -> CleanupSelectionRow {
        let state = runtime.state.isBeingDeleted ? "Removing…" : nil
        let subtitle = [runtime.build, state].compactMap(\.self).joined(separator: " · ")
        return CleanupSelectionRow(
            eligibility: row,
            title: row.name,
            subtitle: subtitle,
            actionLabel: "Delete",
            groupTitle: nil
        )
    }

    private static func deviceAction(for device: SimDevice, verb: CleanupEligibility.Verb) -> String {
        switch verb {
        case .delete: device.state.isBooted ? "Shut Down and Delete" : "Delete"
        case .erase: device.state.isBooted ? "Shut Down and Erase" : "Erase"
        }
    }

    private static func notes(for contents: DrillDownContent) -> [String] {
        var notes: [String] = []
        if let issue = contents.inventoryIssue { notes.append(issue) }
        for diagnostic in contents.androidSDKDiagnostics {
            notes.append("\(diagnostic.category.rawValue): \(diagnostic.reason.message) · \(diagnostic.relativePath)")
        }
        if contents.androidSDKDiagnosticsTruncated {
            notes.append("Some Android SDK inventory diagnostics are omitted because the list is incomplete.")
        }
        return notes
    }
}
