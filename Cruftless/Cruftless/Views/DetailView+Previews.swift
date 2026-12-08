import CruftlessCore
import SwiftUI

#if DEBUG
    import CruftlessFixtures

    private extension ChildEntry {
        static let flaggedArchive = ChildEntry(
            id: "archive-1",
            name: "SuperApp 1.4 (12).xcarchive",
            url: URL(fileURLWithPath: "/Archives/SuperApp 1.4 (12).xcarchive"),
            reclaimableBytes: 1_100_000_000,
            staleness: StalenessInfo(lastUsedDate: Calendar.current.date(byAdding: .day, value: -200, to: Date())),
            tier: .irreversible,
            consequence: LocationCatalog.archives.consequence
        )
    }

    #Preview("Detail: Derived Data (populated)") {
        DetailView(
            location: LocationCatalog.derivedData,
            model: .previewDrillDown(
                .children(PreviewFixtures.sampleChildren),
                for: LocationCatalog.derivedData.id
            )
        )
        .frame(width: PopoverMetrics.width, height: PopoverMetrics.height)
    }

    #Preview("Detail: Derived Data (orphaned projects)") {
        DetailView(
            location: LocationCatalog.derivedData,
            model: .previewDrillDown(
                .children(PreviewFixtures.derivedDataChildren),
                for: LocationCatalog.derivedData.id
            )
        )
        .frame(width: PopoverMetrics.width, height: PopoverMetrics.height)
    }

    #Preview("Detail: Derived Data (no orphans)") {
        DetailView(
            location: LocationCatalog.derivedData,
            model: .previewDrillDown(
                .children(PreviewFixtures.derivedDataChildren.filter { !$0.isOrphanedProject }),
                for: LocationCatalog.derivedData.id
            )
        )
        .frame(width: PopoverMetrics.width, height: PopoverMetrics.height)
    }

    #Preview("Detail: single item") {
        DetailView(
            location: LocationCatalog.derivedData,
            model: .previewDrillDown(
                .children(Array(PreviewFixtures.sampleChildren.prefix(1))),
                for: LocationCatalog.derivedData.id
            )
        )
        .frame(width: PopoverMetrics.width, height: PopoverMetrics.height)
    }

    #Preview("Detail: Archives (flagged, batchable excluded)") {
        DetailView(
            location: LocationCatalog.archives,
            model: .previewDrillDown(
                .children([.flaggedArchive]),
                for: LocationCatalog.archives.id
            )
        )
        .frame(width: PopoverMetrics.width, height: PopoverMetrics.height)
    }

    #Preview("Detail: Xcode installs with a copy not measured") {
        DetailView(
            location: LocationCatalog.xcodeInstalls,
            model: .previewDrillDown(
                .children(PreviewFixtures.xcodeInstallChildren),
                for: LocationCatalog.xcodeInstalls.id,
                entries: PreviewFixtures.accessNeedEntries
            )
        )
        .frame(width: PopoverMetrics.width, height: PopoverMetrics.height)
    }

    #Preview("Detail: Android Studio caches") {
        DetailView(
            location: LocationCatalog.androidStudioSystem,
            model: .previewDrillDown(
                .children(PreviewFixtures.androidStudioChildren),
                for: LocationCatalog.androidStudioSystem.id
            )
        )
        .frame(width: PopoverMetrics.width, height: PopoverMetrics.height)
    }

    #Preview("Detail: Android Studio caches, Studio open") {
        let model = AppModel.previewDrillDown(
            .children(PreviewFixtures.androidStudioChildren),
            for: LocationCatalog.androidStudioSystem.id
        )
        model.runningApps = .previewAndroid
        return DetailView(location: LocationCatalog.androidStudioSystem, model: model)
            .frame(width: PopoverMetrics.width, height: PopoverMetrics.height)
    }

    #Preview("Detail: Gradle downloads, daemon running") {
        let model = AppModel.previewDrillDown(
            .children(PreviewFixtures.gradleDownloadChildren),
            for: LocationCatalog.gradleDownloads.id
        )
        model.runningApps = .previewAndroid
        return DetailView(location: LocationCatalog.gradleDownloads, model: model)
            .frame(width: PopoverMetrics.width, height: PopoverMetrics.height)
    }

    #Preview("Detail: project build folders") {
        DetailView(
            location: LocationCatalog.projectBuildFolders,
            model: .previewDrillDown(
                .children(PreviewFixtures.projectBuildChildren),
                for: LocationCatalog.projectBuildFolders.id
            )
        )
        .frame(width: PopoverMetrics.width, height: PopoverMetrics.height)
    }

    #Preview("Detail: Gradle downloads") {
        DetailView(
            location: LocationCatalog.gradleDownloads,
            model: .previewDrillDown(
                .children(PreviewFixtures.gradleDownloadChildren),
                for: LocationCatalog.gradleDownloads.id
            )
        )
        .frame(width: PopoverMetrics.width, height: PopoverMetrics.height)
    }

    #Preview("Detail: empty") {
        DetailView(
            location: LocationCatalog.derivedData,
            model: .previewDrillDown(.children([]), for: LocationCatalog.derivedData.id)
        )
        .frame(width: PopoverMetrics.width, height: PopoverMetrics.height)
    }

    #Preview("Detail: still reading") {
        DetailView(location: LocationCatalog.derivedData, model: .previewPopulated())
            .frame(width: PopoverMetrics.width, height: PopoverMetrics.height)
    }

    #Preview("Detail: unreadable") {
        DetailView(
            location: LocationCatalog.derivedData,
            model: .previewDrillDownFailure(
                "Permission denied reading ~/Library/Developer/Xcode/DerivedData",
                for: LocationCatalog.derivedData.id
            )
        )
        .frame(width: PopoverMetrics.width, height: PopoverMetrics.height)
    }

    #Preview("Detail: shared and unlisted space, split") {
        DetailView(
            location: LocationCatalog.derivedData,
            model: .previewDrillDown(
                .children(PreviewFixtures.itemSharingChildren),
                for: LocationCatalog.derivedData.id,
                entries: [PreviewFixtures.itemSharingEntry],
                cloneSharing: PreviewFixtures.itemSharingCloneSharing
            )
        )
        .frame(width: PopoverMetrics.width, height: PopoverMetrics.height)
    }

    #Preview("Detail: shared or unlisted, no clone table") {
        DetailView(
            location: LocationCatalog.derivedData,
            model: .previewDrillDown(
                .children(PreviewFixtures.itemSharingChildren),
                for: LocationCatalog.derivedData.id,
                entries: [PreviewFixtures.itemSharingEntry]
            )
        )
        .frame(width: PopoverMetrics.width, height: PopoverMetrics.height)
    }

    #Preview("Detail: nothing shared between items") {
        DetailView(
            location: LocationCatalog.derivedData,
            model: .previewDrillDown(
                .children(PreviewFixtures.itemSharingChildren),
                for: LocationCatalog.derivedData.id,
                entries: [PreviewFixtures.itemSharingEntryWithoutSharedSpace]
            )
        )
        .frame(width: PopoverMetrics.width, height: PopoverMetrics.height)
    }
#endif
