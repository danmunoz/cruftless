import Darwin
import Foundation

/// Resolves child entries lazily when the user navigates into a drill-down detail view.
public enum DrillDownProvider: Sendable {
    public static func sizeRecordingDepth(for location: TrackedLocation) -> Int {
        if location.id == archivesLocationId { return 2 }
        if location.id == "androidSDK" { return 6 }
        return 1
    }

    private static let archivesLocationId = "archives"

    /// Lists the children of `roots`, or of the location's own roots, keeping only what the access gate clears.
    public static func loadChildren(
        for location: TrackedLocation,
        roots: [URL]? = nil,
        knownSizes: [String: [String: SizeResult]] = [:],
        accessGate: AccessGate = .shared
    ) -> [ChildEntry] {
        let roots = accessGate.partition(roots ?? location.resolveRoots(), for: location).clear
        if location.id == "androidSDK" {
            return androidSDKPackages(in: roots).children
        }
        if location.id == "androidAVDs" {
            return androidAVDs(in: roots, accessGate: accessGate)
        }
        let inodeSet = InodeSet()
        var children: [ChildEntry] = []

        for root in roots {
            // A root that is itself a bundle is the leaf: the Xcode installs screen lists the installs, not the innards of Xcode.app.
            // Each project build folder is a root of its own and a leaf too.
            if AtomicBundles.isAtomicBundle(root) || location.id == LocationCatalog.projectBuildFolders.id {
                children.append(
                    bundleRootEntry(
                        root: root,
                        location: location,
                        inodeSet: inodeSet,
                        knownSizes: knownSizes[ProtectedPaths.normalize(root)] ?? [:]
                    )
                )
                continue
            }

            children.append(
                contentsOf: entries(
                    in: root,
                    location: location,
                    inodeSet: inodeSet,
                    knownSizes: knownSizes[ProtectedPaths.normalize(root)] ?? [:]
                )
            )
        }

        return children.sorted { $0.reclaimableBytes > $1.reclaimableBytes }
    }

    /// Lists one root's immediate children, resolving each one's size.
    private static func entries(
        in root: URL,
        location: TrackedLocation,
        inodeSet: InodeSet,
        knownSizes sizesForRoot: [String: SizeResult]
    ) -> [ChildEntry] {
        let path = ProtectedPaths.normalize(root)
        guard let dir = FileAccessAudit.openDirectory(path) else { return [] }
        defer { closedir(dir) }

        var children: [ChildEntry] = []
        while let entry = readdir(dir) {
            guard let name = Dirent.name(of: entry) else { continue }

            // Only "." and ".." are skipped; dotfiles are listed.
            if name == "." || name == ".." {
                continue
            }

            if location.id == LocationCatalog.gradleDownloads.id, Self.isGradleBookkeeping(name) {
                continue
            }

            let childURL = root.appendingPathComponent(name)
            let childPath = (path as NSString).appendingPathComponent(name)

            var statBuf = stat()
            guard lstat(childPath, &statBuf) == 0 else { continue }

            // A symlink is never a row.
            guard (statBuf.st_mode & S_IFMT) != S_IFLNK else { continue }

            // For archives, look inside date folders if needed.
            if location.id == archivesLocationId, (statBuf.st_mode & S_IFMT) == S_IFDIR, !name.hasSuffix(".xcarchive") {
                let subArchives = loadArchives(
                    inDateFolder: childURL,
                    dateFolderPath: childPath,
                    locationID: location.id,
                    inodeSet: inodeSet,
                    knownSizes: sizesForRoot
                )
                children.append(contentsOf: subArchives)
                continue
            }

            let sizeResult = sizesForRoot[childPath] ?? DirectoryWalker.walk(url: childURL, inodeSet: inodeSet)
            let staleness = calculateStaleness(url: childURL, source: location.stalenessSource, statMtime: statBuf.st_mtimespec)

            let workspace = location.id == LocationCatalog.derivedData.id && (statBuf.st_mode & S_IFMT) == S_IFDIR
                ? DerivedDataWorkspaceReader.classify(folder: childURL)
                : nil
            let consequence = workspace.flatMap(orphanedConsequence(for:)) ?? defaultConsequence(for: location, name: name)

            children.append(
                ChildEntry(
                    // Keyed by resolved path, not by name.
                    id: "\(location.id)-\(ProtectedPaths.normalize(childURL))",
                    name: name,
                    url: childURL,
                    reclaimableBytes: sizeResult.allocatedBytes,
                    staleness: staleness,
                    tier: location.tier,
                    consequence: consequence,
                    workspace: workspace,
                    freeableBytes: sizeResult.exclusiveBytes
                )
            )
        }

        return children
    }

    /// Lock files and cache tags Gradle keeps beside its downloads: a few bytes each, never a row.
    private static func isGradleBookkeeping(_ name: String) -> Bool {
        name == "CACHEDIR.TAG" || name.hasSuffix(".lock") || name.hasSuffix(".lck")
    }

    /// A root that is a bundle becomes a single entry naming the bundle itself.
    private static func bundleRootEntry(
        root: URL,
        location: TrackedLocation,
        inodeSet: InodeSet,
        knownSizes sizesForRoot: [String: SizeResult] = [:]
    ) -> ChildEntry {
        let size = sizesForRoot[ProtectedPaths.normalize(root)]
            ?? DirectoryWalker.walk(url: root, inodeSet: inodeSet)
        var statBuf = stat()
        let mtime = lstat(root.path(percentEncoded: false), &statBuf) == 0
            ? statBuf.st_mtimespec
            : timespec()

        return ChildEntry(
            id: "\(location.id)-\(ProtectedPaths.normalize(root))",
            name: root.lastPathComponent,
            url: root,
            reclaimableBytes: size.allocatedBytes,
            staleness: calculateStaleness(url: root, source: location.stalenessSource, statMtime: mtime),
            tier: location.tier,
            consequence: defaultConsequence(for: location, name: root.lastPathComponent),
            freeableBytes: size.exclusiveBytes
        )
    }

    private static func loadArchives(
        inDateFolder dateURL: URL,
        dateFolderPath: String,
        locationID: String,
        inodeSet: InodeSet,
        knownSizes sizesForRoot: [String: SizeResult]
    ) -> [ChildEntry] {
        let path = dateFolderPath
        guard let dir = FileAccessAudit.openDirectory(path) else { return [] }
        defer { closedir(dir) }

        var results: [ChildEntry] = []
        while let entry = readdir(dir) {
            guard let name = Dirent.name(of: entry) else { continue }

            if name.hasSuffix(".xcarchive") {
                let archiveURL = dateURL.appendingPathComponent(name)

                // Skips symlink entries.
                var statBuf = stat()
                let archivePath = (path as NSString).appendingPathComponent(name)
                guard lstat(archivePath, &statBuf) == 0, (statBuf.st_mode & S_IFMT) != S_IFLNK else { continue }

                let sizeResult = sizesForRoot[archivePath]
                    ?? DirectoryWalker.walk(url: archiveURL, inodeSet: inodeSet)
                let staleness = readArchiveCreationDate(at: archiveURL)

                results.append(
                    ChildEntry(
                        id: "\(locationID)-\(ProtectedPaths.normalize(archiveURL))",
                        name: name,
                        url: archiveURL,
                        reclaimableBytes: sizeResult.allocatedBytes,
                        staleness: staleness,
                        tier: .irreversible,
                        consequence: "Deletes the dSYMs for this build. Crash reports from it can never be symbolicated again.",
                        freeableBytes: sizeResult.exclusiveBytes
                    )
                )
            }
        }
        return results
    }

    public static func calculateStaleness(
        url: URL,
        source: StalenessSource,
        statMtime: timespec
    ) -> StalenessInfo {
        Staleness.resolve(
            source: source,
            archiveCreationDate: readArchiveCreationDate(at: url).lastUsedDate,
            simulatorLastUsedAt: simulatorLastUsedAt(deviceDirectory: url, fallbackMtime: statMtime),
            newestChildMtime: newestChildMtime(at: url) ?? date(from: statMtime),
            topLevelMtime: date(from: statMtime)
        )
    }

    private static func date(from mtimespec: timespec) -> Date {
        Date(timeIntervalSince1970: TimeInterval(mtimespec.tv_sec) + TimeInterval(mtimespec.tv_nsec) / 1_000_000_000.0)
    }

    private static func simulatorLastUsedAt(deviceDirectory: URL, fallbackMtime: timespec) -> Date? {
        let plistURL = deviceDirectory.appendingPathComponent("device.plist")
        if let device = DeviceStore.parseDevicePlist(at: plistURL, deviceDirectory: deviceDirectory),
           let lastUsedAt = device.lastUsedAt {
            return lastUsedAt
        }
        return date(from: fallbackMtime)
    }

    public static func readArchiveCreationDate(at archiveURL: URL) -> StalenessInfo {
        let infoPlistURL = archiveURL.appendingPathComponent("Info.plist")
        if let data = FileAccessAudit.data(contentsOf: infoPlistURL),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
           let creationDate = plist["CreationDate"] as? Date {
            return StalenessInfo(lastUsedDate: creationDate)
        }

        var statBuf = stat()
        if lstat(archiveURL.path(percentEncoded: false), &statBuf) == 0 {
            return StalenessInfo(lastUsedDate: date(from: statBuf.st_mtimespec))
        }

        return StalenessInfo(lastUsedDate: nil)
    }

    private static func newestChildMtime(at url: URL) -> Date? {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        guard let dir = FileAccessAudit.openDirectory(path) else { return nil }
        defer { closedir(dir) }

        var maxMtime: Date?
        while let entry = readdir(dir) {
            guard let name = Dirent.name(of: entry) else { continue }
            if name == "." || name == ".." { continue }

            let childPath = (path as NSString).appendingPathComponent(name)
            var statBuf = stat()
            if lstat(childPath, &statBuf) == 0 {
                let mtime = date(from: statBuf.st_mtimespec)
                if let current = maxMtime {
                    if mtime > current { maxMtime = mtime }
                } else {
                    maxMtime = mtime
                }
            }
        }
        return maxMtime
    }

    /// Review copy for a Derived Data folder whose project is gone.
    public static func orphanedConsequence(for workspace: DerivedDataWorkspace) -> String? {
        guard case let .orphaned(path) = workspace else { return nil }
        return "Its project, \(Naming.abbreviatingHome(in: path)), no longer exists. "
            + "Xcode recreates this folder only if that project is built again."
    }

    private static func defaultConsequence(for location: TrackedLocation, name _: String) -> String {
        if location.mutationPolicy == .readOnly { return location.consequence }
        return switch location.tier {
        case .regen:
            "Xcode recreates this on the next build."
        case .judgment:
            "Deleting this requires re-downloading or reinstalling if needed again."
        case .irreversible:
            "Deletes the dSYMs for this build. Crash reports from it can never be symbolicated again."
        case .reveal:
            "Reveal in Finder."
        case .info:
            "Root-owned. Run sudo command in Terminal to delete."
        }
    }
}

extension DrillDownProvider {
    /// A root measured by the scan, listed as one row with the size the scan recorded.
    static func leafEntry(root: URL, size: ItemSize, location: TrackedLocation) -> ChildEntry {
        var statBuf = stat()
        let mtime = lstat(ProtectedPaths.normalize(root), &statBuf) == 0 ? statBuf.st_mtimespec : timespec()
        return ChildEntry(
            id: "\(location.id)-\(ProtectedPaths.normalize(root))",
            name: root.lastPathComponent,
            url: root,
            reclaimableBytes: size.allocatedBytes,
            staleness: calculateStaleness(url: root, source: location.stalenessSource, statMtime: mtime),
            tier: location.tier,
            consequence: location.consequence,
            freeableBytes: size.freeableBytes
        )
    }
}
