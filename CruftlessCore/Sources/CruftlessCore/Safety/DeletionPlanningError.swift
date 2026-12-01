import Foundation

public enum DeletionPlanningError: Error, Sendable, Equatable, LocalizedError {
    /// Reveal-only or root-owned tier.
    case notDeletable(title: String)
    /// The scan could not read the location.
    case unavailable(title: String, reason: String)
    /// A flagged (⚠) location is never cleared as a batch.
    case flaggedLocation(title: String)
    case flaggedItem(name: String)
    /// The location is mutated through `simctl` only; it has no path plan.
    case simulatorLocation(title: String)
    /// The location is visible for measurement but has no supported mutation route.
    case readOnlyLocation(title: String)
    /// A Gradle cache row does not match the supported direct-child cache layout.
    case unrecognizedGradleCacheEntry(name: String)
    /// The entry is not one Android Studio rebuilds, or not in a default Studio system directory.
    case unrecognizedAndroidStudioEntry(name: String)
    /// Android Studio is running and may be writing these entries.
    case androidStudioRunning
    /// The entry is not a recognized Gradle download.
    case unrecognizedGradleDownload(name: String)
    /// A running Gradle daemon or Java process is using the entry.
    case gradleInUse(name: String)
    /// The folder is not build output of a project inside a folder the user chose.
    case unrecognizedBuildOutput(name: String)
    /// `PathGuard` refused the target.
    case refused(name: String, error: PathGuardError)
    /// The target has gone missing since the scan that showed it.
    case missingOnDisk(name: String)
    /// Nothing survived planning: the roots list was empty, or every child was flagged.
    case nothingToPlan(title: String)
    /// Two entries in one batch resolved to the same path.
    case duplicateTarget(name: String)
    /// One entry in a batch contains another.
    case nestedTargets(outer: String, inner: String)
    case simulatorNotShutdown(name: String)
    /// The runtime ships inside Xcode, so `simctl runtime delete` will refuse it.
    case runtimeNotDeletable(name: String)
    /// CoreSimulator is already removing this runtime and has not finished.
    case runtimeBeingDeleted(name: String)
    case runtimeToolingUnavailable(name: String, reason: String)
    case protectedDescendantInSimulator(name: String, path: String)
    case simulatorToolchainMismatch
    /// A deletion is running, so no new plan may start.
    case deletionInProgress
    /// The platform selection or catalog changed while the plan was being prepared.
    case inventoryChanged(title: String)
    /// A Derived Data folder listed as orphaned has a project again, or its project can no longer be checked.
    case orphanedProjectChanged(name: String)
    /// Some or all of the location lies in a protected area Cruftless has not read, so nothing there can be planned.
    case needsAccess(title: String, need: LocationAccessNeed)

    public var errorDescription: String? {
        switch self {
        case let .notDeletable(title):
            "\(title) can't be deleted by Cruftless."
        case let .unavailable(title, reason):
            "\(title) couldn't be read by the last scan: \(reason)"
        case let .flaggedLocation(title):
            "\(title) holds irreversible items and can only be cleared one at a time."
        case let .flaggedItem(name):
            "\(name) is marked ⚠ and can't be included in a batch clear."
        case let .simulatorLocation(title):
            "\(title) is managed by CoreSimulator. Open it and erase or delete entries individually."
        case let .readOnlyLocation(title):
            "\(title) is read-only in Cruftless."
        case let .unrecognizedGradleCacheEntry(name):
            "\(name) is not a recognized Gradle cache directory and remains read-only."
        case let .unrecognizedAndroidStudioEntry(name):
            "\(name) is not a folder Android Studio rebuilds, so it stays read-only."
        case .androidStudioRunning:
            "Android Studio is open. Quit it to clear its caches."
        case let .unrecognizedGradleDownload(name):
            "\(name) is not a recognized Gradle download, so it stays read-only."
        case let .unrecognizedBuildOutput(name):
            "\(name) is not build output of a Gradle or Flutter project in your project folders, so it stays put."
        case let .gradleInUse(name):
            "\(name) is in use by a running Gradle process. Stop the daemon with ./gradlew --stop, then try again."
        case let .refused(name, error):
            "\(name) can't be deleted: \(Self.describe(error))"
        case let .missingOnDisk(name):
            "\(name) is no longer where the scan found it. Rescan and try again."
        case let .nothingToPlan(title):
            "Nothing in \(title) can be cleared right now."
        case let .duplicateTarget(name):
            "\(name) is listed twice in this clear. Rescan and try again."
        case let .nestedTargets(outer, inner):
            "\(outer) already contains \(inner), so they can't be cleared in the same step."
        case let .simulatorNotShutdown(name):
            "\(name) must be shut down before its caches can be cleared."
        case let .runtimeNotDeletable(name):
            "\(name) can't be deleted: it is bundled with Xcode."
        case let .runtimeBeingDeleted(name):
            "\(name) is already being removed. It leaves this list when CoreSimulator finishes."
        case let .runtimeToolingUnavailable(name, reason):
            "\(name) can't be changed yet: \(reason)"
        case let .protectedDescendantInSimulator(name, path):
            "\(name) can't be changed: \(path) contains a path you marked as protected."
        case .simulatorToolchainMismatch:
            "The simulator toolchain changed while these items were selected. Refresh and review them again."
        case .deletionInProgress:
            "A cleanup is already running. Wait for it to finish before starting another."
        case let .inventoryChanged(title):
            "\(title) changed while it was being prepared. Try again."
        case let .orphanedProjectChanged(name):
            "\(name)'s project is no longer confirmed missing. Rescan Derived Data and try again."
        case let .needsAccess(title, need):
            need.isNotAllowed
                ? "\(title) can't be cleared: \(need.summary). Allow Cruftless in System Settings > Privacy & Security, then rescan."
                : "\(title) can't be cleared until Cruftless has access to \(need.areaNames). Nothing there has been read."
        }
    }

    private static func describe(_ error: PathGuardError) -> String {
        switch error {
        case .outsideAllowlistedRoots:
            "it is outside the folders Cruftless is allowed to clear."
        case .matchesRootItself, .notAnAllowlistedRoot:
            "it is not a folder Cruftless is allowed to clear."
        case .protectedPath:
            "it is protected."
        case .emptyOrRelativePath:
            "its path is not valid."
        case .rootHasProtectedDescendant, .containsProtectedDescendant:
            "it contains a path you marked as protected."
        case .symlinkTarget:
            "it is a symbolic link, and Cruftless only deletes real folders."
        }
    }
}
