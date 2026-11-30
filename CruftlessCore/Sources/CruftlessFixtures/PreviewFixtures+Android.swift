#if DEBUG
    import CruftlessCore
    import Foundation

    public extension PreviewFixtures {
        /// One Studio system directory: three rebuildable entries and two that stay.
        static let androidStudioChildren: [ChildEntry] = {
            let studio = "\(NSHomeDirectory())/Library/Caches/Google/AndroidStudio2026.1.4"
            func entry(_ name: String, bytes: Int64) -> ChildEntry {
                let path = "\(studio)/\(name)"
                return ChildEntry(
                    id: "\(LocationCatalog.androidStudioSystem.id)-\(path)",
                    name: name,
                    url: URL(fileURLWithPath: path, isDirectory: true),
                    reclaimableBytes: bytes,
                    staleness: StalenessInfo(lastUsedDate: nil),
                    tier: LocationCatalog.androidStudioSystem.tier,
                    consequence: LocationCatalog.androidStudioSystem.consequence
                )
            }
            return [
                entry("tmp", bytes: 866_000_000),
                entry("index", bytes: 490_000_000),
                entry("caches", bytes: 222_000_000),
                entry("LocalHistory", bytes: 38_000_000),
                entry("plugins", bytes: 4_300_000)
            ]
        }()
    }
#endif
