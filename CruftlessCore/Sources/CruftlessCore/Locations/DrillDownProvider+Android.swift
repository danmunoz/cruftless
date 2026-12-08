import Darwin
import Foundation

struct AndroidSDKPackageScan: Sendable {
    let children: [ChildEntry]
    let issue: String?
    let diagnostics: [AndroidSDKDiagnostic]
    let diagnosticCount: Int
    let diagnosticsTruncated: Bool
}

extension DrillDownProvider {
    static func androidSDKPackages(
        in roots: [URL],
        rootSizes: [RootSize] = [],
        knownSizes: [String: [String: SizeResult]] = [:]
    ) -> AndroidSDKPackageScan {
        var discovery = SDKPackageDiscovery(knownSizes: knownSizes)
        discovery.scan(roots)
        let packages = discovery.packages.values.sorted { $0.reclaimableBytes > $1.reclaimableBytes }
        var children = packages
        children.append(unclassifiedEntry(
            id: "androidSDK-unclassified",
            name: "Unclassified SDK contents",
            size: remainder(of: rootSizes, after: children),
            root: roots.first,
            consequence: "Read-only Android SDK data that is not classified as a package."
        ))
        return AndroidSDKPackageScan(
            children: children.filter { $0.reclaimableBytes > 0 }.sorted { $0.reclaimableBytes > $1.reclaimableBytes },
            issue: discovery.issue,
            diagnostics: discovery.diagnostics,
            diagnosticCount: discovery.diagnosticCount,
            diagnosticsTruncated: discovery.diagnosticsTruncated
        )
    }

    static func androidAVDs(
        in roots: [URL],
        rootSizes: [RootSize] = [],
        knownSizes: [String: [String: SizeResult]] = [:],
        accessGate: AccessGate = .shared
    ) -> [ChildEntry] {
        let devices = RootResolver.androidAVDInventory(roots: roots, gate: accessGate)
        let inodeSet = InodeSet()
        var measuredDirectories: Set<String> = []
        var children = devices.map { device in
            var statBuf = stat()
            let path = ProtectedPaths.normalize(device.directory)
            let mtime = lstat(path, &statBuf) == 0 ? statBuf.st_mtimespec : timespec()
            let image = device.systemImage.map { " · \($0)" } ?? ""
            let measured = knownSizes.values.compactMap { $0[path].map(ItemSize.init) }.first
                ?? rootSizes.first(where: { ProtectedPaths.normalize($0.url) == path })
                .map { ItemSize(allocatedBytes: $0.allocatedBytes, freeableBytes: $0.freeableBytes) }
                ?? ItemSize(DirectoryWalker.walk(url: device.directory, inodeSet: inodeSet))
            let size = measuredDirectories.insert(path).inserted ? measured : .zero
            return ChildEntry(
                id: "androidAVDs-\(device.registryPath)",
                name: "\(device.displayName) · \(device.registryName)\(image)",
                url: device.directory,
                reclaimableBytes: size.allocatedBytes,
                staleness: calculateStaleness(url: device.directory, source: .newestChildMtime, statMtime: mtime),
                tier: .info,
                consequence: "Android Virtual Device. Its apps, settings, snapshots and disk images are user data.",
                freeableBytes: size.freeableBytes
            )
        }.sorted { $0.reclaimableBytes > $1.reclaimableBytes }
        let rest = remainder(of: rootSizes, after: children)
        if rest.allocatedBytes > 0 {
            children.append(unclassifiedEntry(
                id: "androidAVDs-unclassified",
                name: "Unclassified AVD contents",
                size: rest,
                root: roots.first,
                consequence: "Read-only AVD registry and unclassified contents."
            ))
        }
        return children
    }

    fileprivate static func packageEntry(
        _ package: AndroidSDKPackage,
        at url: URL,
        inodeSet: InodeSet,
        knownSizes: [String: SizeResult]
    ) -> ChildEntry {
        let path = ProtectedPaths.normalize(url)
        var statBuf = stat()
        let mtime = lstat(path, &statBuf) == 0 ? statBuf.st_mtimespec : timespec()
        let revision = package.revision.map { " · \($0)" } ?? ""
        let identity = package.packagePath.map { " (\($0))" } ?? ""
        let size = knownSizes[path] ?? DirectoryWalker.walk(url: url, inodeSet: inodeSet)
        return ChildEntry(
            id: "androidSDK-\(path)",
            name: "\(package.displayName)\(revision)\(identity)",
            url: url,
            reclaimableBytes: size.allocatedBytes,
            staleness: calculateStaleness(url: url, source: .newestChildMtime, statMtime: mtime),
            tier: .info,
            consequence: "Installed Android SDK package. Removed one at a time through Android tools.",
            freeableBytes: size.exclusiveBytes
        )
    }

    /// The measured roots minus the classified rows; its freeable part is at most what the rows leave of the roots' freeable.
    static func remainder(of rootSizes: [RootSize], after children: [ChildEntry]) -> ItemSize {
        let allocated = rootSizes.reduce(Int64(0)) { $0 + $1.allocatedBytes } - children.reduce(Int64(0)) { $0 + $1.reclaimableBytes }
        let freeable = rootSizes.reduce(Int64(0)) { $0 + $1.freeableBytes } - children.reduce(Int64(0)) { $0 + $1.freeableBytes }
        return ItemSize(allocatedBytes: max(0, allocated), freeableBytes: max(0, freeable))
    }

    private static func unclassifiedEntry(id: String, name: String, size: ItemSize, root: URL?, consequence: String) -> ChildEntry {
        ChildEntry(
            id: id,
            name: name,
            url: root ?? URL(fileURLWithPath: "/"),
            reclaimableBytes: size.allocatedBytes,
            staleness: StalenessInfo(lastUsedDate: nil),
            tier: .info,
            consequence: consequence,
            freeableBytes: size.freeableBytes
        )
    }
}

private struct SDKPackageDiscovery {
    private let knownSizes: [String: [String: SizeResult]]
    private let inodeSet = InodeSet()
    private var visited = 0
    private var discovered = 0
    private var examinedEntries = 0
    private(set) var diagnosticCount = 0
    private(set) var packages: [String: ChildEntry] = [:]
    private(set) var issue: String?
    private(set) var diagnostics: [AndroidSDKDiagnostic] = []
    private(set) var diagnosticsTruncated = false

    init(knownSizes: [String: [String: SizeResult]]) {
        self.knownSizes = knownSizes
    }

    mutating func scan(_ roots: [URL]) {
        for root in roots.sorted(by: { $0.path < $1.path }) {
            scan(root)
        }
        if issue?.contains("limit") == true,
           !diagnostics.contains(where: { $0.reason == .discoveryLimitReached }),
           let root = roots.first {
            addDiagnostic(for: root, in: root, category: .unknown, reason: .discoveryLimitReached)
        }
        diagnostics.sort { $0.id < $1.id }
    }

    private mutating func scan(_ root: URL) {
        var rootStat = stat()
        guard lstat(ProtectedPaths.normalize(root), &rootStat) == 0 else { return }
        if hasUnsupportedTopLevelEntries(in: root) {
            addDiagnostic(for: root, in: root, category: .unknown, reason: .unsupportedLayout)
            issue = "Some SDK contents are outside the supported package layouts. Inventory is incomplete."
        }
        let candidates = packageDirectories(in: root, rootDevice: UInt64(rootStat.st_dev))
        for candidate in candidates {
            visited += 1
            guard visited <= 4096 else {
                addDiagnostic(for: root, in: root, category: .unknown, reason: .discoveryLimitReached)
                issue = "SDK package discovery reached its bounded directory or entry limit. Inventory is incomplete."
                return
            }
            let result = AndroidSDKMetadataReader.read(directory: candidate, root: root)
            if let diagnostic = result.diagnostic {
                record(diagnostic)
                if issue == nil {
                    issue = "Some SDK package metadata could not be verified. Unclassified space remains included in the total."
                }
            }
            guard let package = result.package else { continue }
            let path = ProtectedPaths.normalize(candidate)
            packages[path] = DrillDownProvider.packageEntry(
                package,
                at: candidate,
                inodeSet: inodeSet,
                knownSizes: knownSizes[ProtectedPaths.normalize(root)] ?? [:]
            )
        }
    }

    private mutating func addDiagnostic(
        for directory: URL,
        in root: URL,
        category: DiagnosticSDKCategory,
        reason: AndroidSDKDiagnosticReason
    ) {
        let rootPath = ProtectedPaths.normalize(root).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let directoryPath = ProtectedPaths.normalize(directory)
        let prefix = "/" + rootPath + "/"
        let relative = directoryPath.hasPrefix(prefix) ? String(directoryPath.dropFirst(prefix.count)) : "."
        record(AndroidSDKDiagnostic(
            relativePath: String(relative.prefix(160)),
            category: category,
            reason: reason,
            sourcePropertiesStatus: .missing,
            packageXMLStatus: .missing,
            identityMatchesLayout: false
        ))
    }

    private mutating func record(_ diagnostic: AndroidSDKDiagnostic) {
        diagnosticCount += 1
        guard diagnostics.count < 128 else {
            diagnosticsTruncated = true
            return
        }
        diagnostics.append(diagnostic)
    }

    private mutating func hasUnsupportedTopLevelEntries(in root: URL) -> Bool {
        let knownEntries: Set<String> = [
            "platform-tools", "emulator", "platforms", "build-tools", "sources", "system-images",
            "ndk", "cmake", "cmdline-tools", "extras", "licenses", "skins", "fonts",
            ".downloadIntermediates", ".knownPackages", ".temp", ".sdk", "tools", "add-ons", "patcher"
        ]
        guard let directory = FileAccessAudit.openDirectory(ProtectedPaths.normalize(root)) else { return false }
        defer { closedir(directory) }
        var entries = 0
        while let entry = readdir(directory) {
            entries += 1
            guard entries <= 16384 else {
                issue = "SDK package discovery reached its bounded directory or entry limit. Inventory is incomplete."
                return false
            }
            guard let name = Dirent.name(of: entry), name != ".", name != ".." else { continue }
            if !knownEntries.contains(name) { return true }
        }
        return false
    }

    private mutating func packageDirectories(in root: URL, rootDevice: UInt64) -> [URL] {
        let topLevel = childDirectories(of: root, rootDevice: rootDevice)
        var result: [URL] = []
        for directory in topLevel {
            let name = directory.lastPathComponent
            if name == "platform-tools" || name == "emulator" {
                result.append(directory)
            } else if ["platforms", "build-tools", "sources", "ndk", "cmake", "cmdline-tools"].contains(name) {
                result.append(contentsOf: childDirectories(of: directory, rootDevice: rootDevice))
            } else if name == "system-images" {
                for api in childDirectories(of: directory, rootDevice: rootDevice) {
                    for tag in childDirectories(of: api, rootDevice: rootDevice) {
                        result.append(contentsOf: childDirectories(of: tag, rootDevice: rootDevice))
                    }
                }
            } else if name == "extras" {
                for vendor in childDirectories(of: directory, rootDevice: rootDevice) {
                    result.append(contentsOf: childDirectories(of: vendor, rootDevice: rootDevice))
                }
            }
        }
        return result.filter { RootResolver.sdkPackagePath(for: $0, sdkRoot: root) != nil }.sorted { $0.path < $1.path }
    }

    private mutating func childDirectories(of parent: URL, rootDevice: UInt64) -> [URL] {
        guard let directory = FileAccessAudit.openDirectory(ProtectedPaths.normalize(parent)) else { return [] }
        defer { closedir(directory) }
        var result: [URL] = []
        while let entry = readdir(directory) {
            guard examinedEntries < 16384 else {
                issue = "SDK package discovery reached its bounded directory or entry limit. Inventory is incomplete."
                return result
            }
            examinedEntries += 1
            guard let name = Dirent.name(of: entry), name != ".", name != ".." else { continue }
            let child = parent.appendingPathComponent(name, isDirectory: true)
            var childStat = stat()
            guard lstat(ProtectedPaths.normalize(child), &childStat) == 0,
                  (childStat.st_mode & S_IFMT) == S_IFDIR,
                  UInt64(childStat.st_dev) == rootDevice
            else { continue }
            discovered += 1
            guard discovered <= 4096 else {
                issue = "SDK package discovery reached its bounded directory or entry limit. Inventory is incomplete."
                return result
            }
            result.append(child)
        }
        return result.sorted { $0.path < $1.path }
    }
}
