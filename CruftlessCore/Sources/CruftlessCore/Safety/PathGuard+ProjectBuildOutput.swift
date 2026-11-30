import Foundation

extension PathGuard {
    /// Validates one recognized Gradle or Flutter build output folder inside a folder the user chose.
    package func validateProjectBuildOutput(
        _ target: URL,
        folders: [URL] = ProjectFoldersStore.shared.folders()
    ) throws -> ValidatedPath {
        let rawPath = target.path(percentEncoded: false)
        guard target.isFileURL, rawPath.hasPrefix("/"), !rawPath.contains("\0"),
              !target.pathComponents.contains("..")
        else { throw PathGuardError.emptyOrRelativePath(rawPath) }

        let lexicalPath = ProtectedPaths.standardize(target)
        if PathNormalizer.finalComponentIsSymlink(lexicalPath) {
            throw PathGuardError.symlinkTarget(lexicalPath)
        }

        let resolvedPath = ProtectedPaths.normalize(target)
        let usable = folders.filter { protectedPaths.isUsableRoot($0) }
        guard let folder = ProjectBuildOutput.containingFolder(of: resolvedPath, in: usable),
              ProjectBuildOutput.isRecognized(target, folders: usable)
        else { throw PathGuardError.outsideAllowlistedRoots(resolvedPath) }

        guard !protectedPaths.isProtected(target) else { throw PathGuardError.protectedPath(resolvedPath) }
        guard !protectedPaths.containsProtectedDescendant(in: target) else {
            throw PathGuardError.containsProtectedDescendant(resolvedPath)
        }
        return ValidatedPath(
            validatedURL: URL(fileURLWithPath: resolvedPath, isDirectory: true),
            path: resolvedPath,
            allowlistedRootPaths: [folder]
        )
    }
}
