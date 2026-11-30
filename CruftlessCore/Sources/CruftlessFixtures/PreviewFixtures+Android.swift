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

        /// Gradle User Home downloads: a JDK, its archive, a wrapper distribution and daemon logs.
        static let gradleDownloadChildren: [ChildEntry] = {
            let gradle = "\(NSHomeDirectory())/.gradle"
            func entry(_ relativePath: String, bytes: Int64) -> ChildEntry {
                let path = "\(gradle)/\(relativePath)"
                return ChildEntry(
                    id: "\(LocationCatalog.gradleDownloads.id)-\(path)",
                    name: (relativePath as NSString).lastPathComponent,
                    url: URL(fileURLWithPath: path),
                    reclaimableBytes: bytes,
                    staleness: StalenessInfo(lastUsedDate: nil),
                    tier: LocationCatalog.gradleDownloads.tier,
                    consequence: LocationCatalog.gradleDownloads.consequence
                )
            }
            return [
                entry("jdks/jetbrains_s_r_o_-25-aarch64-os_x.2", bytes: 657_000_000),
                entry("jdks/jbrsdk_jcef-25.0.4.1-osx-aarch64-b583.48.tar.gz", bytes: 380_000_000),
                entry("wrapper/dists/gradle-9.7.1-bin", bytes: 164_000_000),
                entry("daemon/9.7.1", bytes: 38_000_000)
            ]
        }()

        /// Build output of one Gradle project inside a chosen folder.
        static let projectBuildChildren: [ChildEntry] = {
            let project = "\(NSHomeDirectory())/Repos/fossil-vault-android"
            func entry(_ relativePath: String, bytes: Int64, daysAgo: Int) -> ChildEntry {
                let path = "\(project)/\(relativePath)"
                return ChildEntry(
                    id: "\(LocationCatalog.projectBuildFolders.id)-\(path)",
                    name: (relativePath as NSString).lastPathComponent,
                    url: URL(fileURLWithPath: path, isDirectory: true),
                    reclaimableBytes: bytes,
                    staleness: StalenessInfo(lastUsedDate: Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date())),
                    tier: LocationCatalog.projectBuildFolders.tier,
                    consequence: LocationCatalog.projectBuildFolders.consequence
                )
            }
            return [
                entry("app/build", bytes: 762_000_000, daysAgo: 8),
                entry(".gradle", bytes: 25_000_000, daysAgo: 8)
            ]
        }()
    }
#endif
