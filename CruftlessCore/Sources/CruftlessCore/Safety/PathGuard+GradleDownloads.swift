import Darwin
import Foundation

extension PathGuard {
    /// Validates one recognized entry in a Gradle download folder without making Gradle User Home writable.
    package func validateGradleDownloadEntry(
        _ target: URL,
        roots: [URL] = RootResolver.gradleDownloadRoots()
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
        guard target.lastPathComponent == (resolvedPath as NSString).lastPathComponent,
              let root = roots.first(where: {
                  ProtectedPaths.normalize(target.deletingLastPathComponent()) == ProtectedPaths.normalize($0)
              }),
              GradleDownloads.rootRole(root) != nil,
              let kind = GradleDownloads.kind(of: target, roots: [root])
        else { throw PathGuardError.outsideAllowlistedRoots(resolvedPath) }

        guard protectedPaths.allowsGradleCacheEntry(target, under: root),
              !protectedPaths.containsProtectedDescendant(in: target)
        else { throw PathGuardError.protectedPath(resolvedPath) }

        return ValidatedPath(
            validatedURL: URL(fileURLWithPath: resolvedPath, isDirectory: kind != .jdkArchive),
            path: resolvedPath,
            allowlistedRootPaths: [ProtectedPaths.normalize(root)]
        )
    }
}
