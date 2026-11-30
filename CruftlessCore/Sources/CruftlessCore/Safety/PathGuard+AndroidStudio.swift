import Foundation

extension PathGuard {
    /// Validates one rebuildable entry inside a default Android Studio system directory, which is otherwise protected.
    package func validateAndroidStudioCacheEntry(
        _ target: URL,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws -> ValidatedPath {
        let rawPath = target.path(percentEncoded: false)
        guard target.isFileURL, rawPath.hasPrefix("/"), !rawPath.contains("\0"),
              !target.pathComponents.contains("..")
        else { throw PathGuardError.emptyOrRelativePath(rawPath) }

        let lexicalPath = ProtectedPaths.standardize(target)
        if PathNormalizer.finalComponentIsSymlink(lexicalPath) {
            throw PathGuardError.symlinkTarget(lexicalPath)
        }

        guard let canonical = AndroidStudioIndexPath.validateCacheEntry(target, home: home, protectedPaths: protectedPaths)
        else { throw PathGuardError.outsideAllowlistedRoots(ProtectedPaths.normalize(target)) }

        let resolvedPath = ProtectedPaths.normalize(canonical)
        guard !protectedPaths.intersectsCustomProtection(canonical) else {
            throw PathGuardError.protectedPath(resolvedPath)
        }
        return ValidatedPath(
            validatedURL: URL(fileURLWithPath: resolvedPath, isDirectory: true),
            path: resolvedPath,
            allowlistedRootPaths: [ProtectedPaths.normalize(canonical.deletingLastPathComponent())]
        )
    }
}
