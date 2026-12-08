import CruftlessCore
#if DEBUG
    import CruftlessFixtures
#endif
import SwiftUI

/// Why a selection's or a plan's total is "about": the help text beside it.
enum EstimateCopy {
    static let selectionHelp = "Each item's own freeable size, added up. Clones shared only among the selected items "
        + "free more than this, and compressed clones count in full, so the space freed can differ either way."

    static let wholeLocationHelp = "What clearing the whole location frees, with clones inside it counted once. "
        + "Compressed clones count in full and clones shared with another location are left out."

    static func help(for plan: DeletionPlan) -> String {
        plan.estimatedFreeableBytes == nil ? selectionHelp : wholeLocationHelp
    }
}

/// The Detail line for space clones share between listed items, so the items add up to the row's size.
struct SharedBetweenItemsRow: View {
    let bytes: Int64

    var body: some View {
        PopoverRow(
            icon: nil,
            title: "Shared between items",
            titleColor: .secondary,
            sizeBytes: bytes,
            allowsTallCaption: true
        ) {
            Text("Freed only when every item sharing it is deleted.")
                .foregroundStyle(.secondary)
        }
        .accessibilityIdentifier("detail.shared-between-items")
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
    #Preview("Shared line and allocated captions") {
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
            SharedBetweenItemsRow(bytes: 3_100_000_000)
        }
        .padding(6)
        .frame(width: PopoverMetrics.width)
    }
#endif
