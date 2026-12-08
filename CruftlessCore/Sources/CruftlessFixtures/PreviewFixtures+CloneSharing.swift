#if DEBUG
    import CruftlessCore
    import Foundation

    public extension PreviewFixtures {
        /// Rows whose folders are mostly APFS clones: test simulators sharing one template, and Derived Data cloned from elsewhere.
        static let cloneSharingEntries: [InventoryEntry] = [
            .sized(
                location: LocationCatalog.xctestDevices,
                reclaimableBytes: 300_000_000_000,
                staleness: StalenessInfo(lastUsedDate: Calendar.current.date(byAdding: .day, value: -3, to: Date())),
                roots: [RootSize(
                    url: URL(fileURLWithPath: "/tmp/XCTestDevices"),
                    allocatedBytes: 300_000_000_000,
                    freeableBytes: 40_000_000_000
                )],
                freeableBytes: 40_000_000_000
            ),
            .sized(
                location: LocationCatalog.derivedData,
                reclaimableBytes: 12_000_000_000,
                staleness: StalenessInfo(lastUsedDate: Calendar.current.date(byAdding: .day, value: -1, to: Date())),
                roots: [RootSize(url: URL(fileURLWithPath: "/tmp/deriveddata"), allocatedBytes: 12_000_000_000, freeableBytes: 0)],
                freeableBytes: 0
            )
        ]

        /// A list where clone sharing changes the order: rows sort by what deleting them frees.
        static let cloneSharingInventory = Inventory(
            entries: cloneSharingEntries + sampleEntries.filter { $0.location.id != LocationCatalog.derivedData.id },
            capacity: sampleCapacity,
            scannedAt: Date()
        )

        /// A selection plan whose Review total is the items' own freeable sizes added up.
        static func selectionPlan(
            _ targets: [DeletionTarget],
            freeableBytesByTargetID: [String: Int64],
            isCapped: Bool = false
        ) -> DeletionPlan {
            .plannedBatch(
                targets,
                freeableBasis: isCapped ? .cappedItemSum : .itemSum,
                freeableBytesByTargetID: freeableBytesByTargetID
            )
        }

        /// A selection plan whose Review total counts the clones shared among its items once.
        static func exactSelectionPlan(
            _ targets: [DeletionTarget],
            freeableBytes: Int64,
            freeableBytesByTargetID: [String: Int64]
        ) -> DeletionPlan {
            .plannedBatch(
                targets,
                estimatedFreeableBytes: freeableBytes,
                freeableBasis: .exact,
                freeableBytesByTargetID: freeableBytesByTargetID
            )
        }

        /// A whole-location plan whose Review shows the clone-aware estimate beside allocated targets.
        static func wholeLocationPlan(
            _ targets: [DeletionTarget],
            estimatedFreeableBytes: Int64,
            freeableBytesByTargetID: [String: Int64] = [:]
        ) -> DeletionPlan {
            .plannedBatch(
                targets,
                estimatedFreeableBytes: estimatedFreeableBytes,
                freeableBytesByTargetID: freeableBytesByTargetID
            )
        }
    }
#endif
