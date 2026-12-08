#if DEBUG
    import CruftlessCore
    import Foundation

    public extension PreviewFixtures {
        private static let sharingDerivedData = "/tmp/deriveddata-sharing"

        private static func sharingFolder(_ name: String, allocated: Int64, freeable: Int64, daysAgo: Int) -> ChildEntry {
            let url = URL(fileURLWithPath: "\(sharingDerivedData)/\(name)", isDirectory: true)
            return ChildEntry(
                id: "\(LocationCatalog.derivedData.id)-\(url.path)",
                name: name,
                url: url,
                reclaimableBytes: allocated,
                staleness: StalenessInfo(lastUsedDate: Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date())),
                tier: .regen,
                consequence: "Xcode recreates this on the next build.",
                freeableBytes: freeable
            )
        }

        /// Derived Data folders where one shares most of its blocks with clones, one shares nothing, and one shares too little to caption.
        static let itemSharingChildren: [ChildEntry] = [
            sharingFolder("SuperApp-eszycidpyopumzgdpamntyyawoix", allocated: 8_000_000_000, freeable: 1_500_000_000, daysAgo: 1),
            sharingFolder("Widgets-bxkqfwmzjrdhfqcnpaxlwuvtsgem", allocated: 2_000_000_000, freeable: 2_000_000_000, daysAgo: 9),
            sharingFolder("OldClient-hgcrfmtqzwnbyodlsvkaeipuxj", allocated: 1_400_000_000, freeable: 900_000_000, daysAgo: 40)
        ]

        private static func itemSharingEntry(freeable: Int64) -> InventoryEntry {
            let allocated = itemSharingChildren.reduce(Int64(0)) { $0 + $1.reclaimableBytes }
            return .sized(
                location: LocationCatalog.derivedData,
                reclaimableBytes: allocated,
                staleness: StalenessInfo(lastUsedDate: Date()),
                roots: [RootSize(url: URL(fileURLWithPath: sharingDerivedData), allocatedBytes: allocated, freeableBytes: freeable)],
                freeableBytes: freeable
            )
        }

        /// The row for `itemSharingChildren` when clones shared between the folders free 3.1 GB more than the folders alone.
        static let itemSharingEntry = itemSharingEntry(
            freeable: itemSharingChildren.reduce(Int64(0)) { $0 + $1.freeableBytes } + 3_100_000_000
        )

        /// Clone families split between `itemSharingChildren`: 2 GB of the row's 3.1 GB extra, so 1.1 GB is in no folder.
        static let itemSharingCloneSharing: CloneSharing = {
            let keys = itemSharingChildren.map { CloneSharing.key(for: $0.url) }
            return CloneSharing(
                families: [(items: keys, sharedBytes: 1_500_000_000), (items: Array(keys.prefix(2)), sharedBytes: 500_000_000)],
                freeableBytesByItem: Dictionary(uniqueKeysWithValues: zip(keys, itemSharingChildren.map(\.freeableBytes)))
            )
        }()

        /// The row for `itemSharingChildren` when nothing is shared between the folders.
        static let itemSharingEntryWithoutSharedSpace = itemSharingEntry(
            freeable: itemSharingChildren.reduce(Int64(0)) { $0 + $1.freeableBytes }
        )

        /// A Previews cache whose folder is mostly clones of files kept elsewhere, so its allocated size gets a caption.
        static let clonedPreviewsCacheEntry = InventoryEntry.sized(
            location: LocationCatalog.previewsCache,
            reclaimableBytes: 12_000_000_000,
            staleness: StalenessInfo(lastUsedDate: Date()),
            roots: [RootSize(url: URL(fileURLWithPath: "/tmp/previews"), allocatedBytes: 12_000_000_000, freeableBytes: 3_000_000_000)],
            freeableBytes: 3_000_000_000
        )

        /// One retained test simulator cloned from a template: 23 GB on disk, 2 GB of it its own.
        static let clonedTestDeviceSize = ItemSize(allocatedBytes: 23_000_000_000, freeableBytes: 2_000_000_000)

        /// The XCTest devices row for `count` cloned devices, whose shared template frees 16 GB once all are gone.
        static func clonedTestDevicesEntry(count: Int) -> InventoryEntry {
            let allocated = Int64(count) * clonedTestDeviceSize.allocatedBytes
            let freeable = Int64(count) * clonedTestDeviceSize.freeableBytes + 16_000_000_000
            return .sized(
                location: LocationCatalog.xctestDevices,
                reclaimableBytes: allocated,
                staleness: StalenessInfo(lastUsedDate: Date()),
                roots: [RootSize(url: URL(fileURLWithPath: "/tmp/XCTestDevices"), allocatedBytes: allocated, freeableBytes: freeable)],
                freeableBytes: freeable
            )
        }
    }
#endif
