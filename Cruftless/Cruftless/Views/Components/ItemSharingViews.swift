import CruftlessCore
#if DEBUG
    import CruftlessFixtures

    #Preview("Remainder line without a clone table") {
        DetailRemainderRow(kind: .sharedOrUnlisted, bytes: 3_100_000_000)
            .padding(6)
            .frame(width: PopoverMetrics.width)
    }
#endif
import SwiftUI

/// Why a selection's or a plan's total reads "about", or why it does not: the help text beside it.
enum EstimateCopy {
    static let selectionHelp = "Each item's own freeable size, added up. Clones shared only among the selected items "
        + "free more than this, and compressed clones count in full, so the space freed can differ either way."

    static let cappedHelp = "This location shares too many clones between items to count a selection exactly, so this "
        + "adds up each item's own freeable size. Clones shared among the selected items free more than this."

    static let exactHelp = "What deleting these items frees, with clones shared among them counted once. "
        + "Space shared with clones elsewhere stays on disk, and compressed clones count in full."

    static let wholeLocationHelp = "What clearing the whole location frees, with clones inside it counted once. "
        + "Compressed clones count in full and clones shared with another location are left out."

    static func help(for plan: DeletionPlan) -> String {
        switch plan.freeableBasis {
        case .exact: exactHelp
        case .itemSum: selectionHelp
        case .cappedItemSum: cappedHelp
        case .locationFloor: wholeLocationHelp
        }
    }

    static func help(for total: FreeableTotal) -> String {
        if total.isExact { return exactHelp }
        return total.isCapped ? cappedHelp : selectionHelp
    }

    /// "12 GB" for an exact figure, "about 12 GB" for an estimate.
    static func amount(_ bytes: Int64, isExact: Bool) -> String {
        isExact ? ByteFormatter.format(bytes) : "about \(ByteFormatter.format(bytes))"
    }
}

/// A Detail line for space the row holds that no listed item frees alone, so the items add up to the row's size.
struct DetailRemainderRow: View {
    enum Kind {
        case shared
        case unlisted
        case sharedOrUnlisted
    }

    let kind: Kind
    let bytes: Int64

    private var title: String {
        switch kind {
        case .shared: "Shared between items"
        case .unlisted: "Not in any item"
        case .sharedOrUnlisted: "Shared or not listed"
        }
    }

    private var caption: String {
        switch kind {
        case .shared: "Freed only when every item sharing it is deleted."
        case .unlisted: "Loose files and anything this screen doesn't list."
        case .sharedOrUnlisted: "Clones shared between items, plus files no listed item holds."
        }
    }

    private var identifier: String {
        switch kind {
        case .shared: "detail.shared-between-items"
        case .unlisted: "detail.unlisted"
        case .sharedOrUnlisted: "detail.shared-or-unlisted"
        }
    }

    var body: some View {
        PopoverRow(
            icon: nil,
            title: title,
            titleColor: .secondary,
            sizeBytes: bytes,
            allowsTallCaption: true
        ) {
            Text(caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityIdentifier(identifier)
    }
}

/// Every remainder line a breakdown calls for, after the item rows.
struct DetailRemainderRows: View {
    let breakdown: DetailSizeBreakdown

    var body: some View {
        if breakdown.showsSharedLine {
            DetailRemainderRow(kind: .shared, bytes: breakdown.sharedBetweenItemsBytes)
        }
        if breakdown.showsUnlistedLine {
            DetailRemainderRow(kind: .unlisted, bytes: breakdown.unlistedBytes)
        }
        if breakdown.showsSharedOrUnlistedLine {
            DetailRemainderRow(kind: .sharedOrUnlisted, bytes: breakdown.sharedOrUnlistedBytes)
        }
    }
}

/// An item's allocated size, under its row, when clones make it much larger than what deleting the item frees.
struct AllocatedSizeCaptionText: View {
    let size: ItemSize

    var body: some View {
        if let text = AllocatedSizeCaption.text(for: size) {
            Text(text)
                .foregroundStyle(.secondary)
                .help("Deleting this alone frees \(ByteFormatter.format(size.freeableBytes)). The rest is shared with clones.")
        }
    }
}

#if DEBUG
    #Preview("Remainder lines and allocated captions") {
        VStack(spacing: 2) {
            ForEach(PreviewFixtures.itemSharingChildren) { child in
                PopoverRow(
                    icon: nil,
                    title: child.name,
                    sizeBytes: child.freeableBytes,
                    allowsTallCaption: true
                ) {
                    AllocatedSizeCaptionText(size: child.size)
                }
            }
            DetailRemainderRow(kind: .shared, bytes: 2_000_000_000)
            DetailRemainderRow(kind: .unlisted, bytes: 1_100_000_000)
        }
        .padding(6)
        .frame(width: PopoverMetrics.width)
    }

    #Preview("Remainder line without a clone table") {
        DetailRemainderRow(kind: .sharedOrUnlisted, bytes: 3_100_000_000)
            .padding(6)
            .frame(width: PopoverMetrics.width)
    }
#endif
