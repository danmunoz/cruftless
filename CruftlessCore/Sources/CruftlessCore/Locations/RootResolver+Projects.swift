import Foundation

extension RootResolver {
    /// The build output found in the folders the user chose, plus each chosen folder the access gate holds back.
    public static func projectBuildRoots() -> [URL] {
        projectBuildRoots(folders: ProjectFoldersStore.shared.folders(), accessGate: .shared)
    }

    static func projectBuildRoots(folders: [URL], accessGate: AccessGate) -> [URL] {
        let usable = folders.filter { ProtectedPaths.default.isUsableRoot($0) }
        let gated = accessGate.partition(usable, for: LocationCatalog.projectBuildFolders)
        let blocked = gated.blocked.map { URL(fileURLWithPath: $0.path, isDirectory: true) }
        var seen: Set<String> = []
        return (ProjectBuildOutput.discover(in: gated.clear) + blocked).filter {
            seen.insert(ProtectedPaths.normalize($0)).inserted
        }
    }
}
