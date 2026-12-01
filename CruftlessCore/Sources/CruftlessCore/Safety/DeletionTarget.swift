import Foundation

/// A condition the executor re-checks immediately before deleting a path.
public enum DeletionPrecondition: Sendable, Hashable {
    /// The simulator that owns this path must still be shut down.
    case simulatorShutdown(devicePlist: URL, deviceName: String)
    /// The Derived Data folder must still record this workspace, and it must still be missing.
    case derivedDataProjectMissing(folder: URL, workspacePath: String, name: String)
    /// No Android Studio process may be running.
    case androidStudioClosed
    /// No Gradle daemon of `version`, and no process running from or naming `entryPath`, may be running.
    case gradleIdle(entryPath: String, version: String?)
    /// The folder at `path` must still be build output of a Gradle or Flutter project.
    case projectBuildOutput(path: String)
}

/// Represents a distinct target to be deleted or mutated.
public enum DeletionTarget: Sendable, Hashable, Identifiable {
    case path(
        id: String,
        name: String,
        validatedPath: ValidatedPath,
        fingerprint: Fingerprint,
        tier: Tier,
        consequence: String,
        reclaimableBytes: Int64,
        precondition: DeletionPrecondition? = nil
    )
    case simulatorErase(
        udid: String,
        name: String,
        isBooted: Bool,
        consequence: String,
        reclaimableBytes: Int64
    )
    case simulatorDelete(
        udid: String,
        name: String,
        isBooted: Bool,
        consequence: String,
        reclaimableBytes: Int64
    )
    case xctestSimulatorDelete(
        deviceSet: SimulatorDeviceSet,
        udid: String,
        deviceDirectory: URL,
        deviceFingerprint: Fingerprint,
        plistFingerprint: Fingerprint,
        name: String,
        consequence: String,
        reclaimableBytes: Int64
    )
    case androidAVDDelete(AndroidAVDRemovalRequest)
    case androidSDKPackageDelete(AndroidSDKPackageRemovalRequest)
    case runtimeDelete(
        identifier: String,
        name: String,
        consequence: String,
        reclaimableBytes: Int64,
        installation: SimRuntimeInstallation? = nil
    )

    public var id: String {
        switch self {
        case let .path(id, _, _, _, _, _, _, _):
            id
        case let .simulatorErase(udid, _, _, _, _):
            "sim-erase-\(udid)"
        case let .simulatorDelete(udid, _, _, _, _):
            "sim-delete-\(udid)"
        case let .xctestSimulatorDelete(set, udid, _, _, _, _, _, _): "sim-delete-\(set.id)-\(udid)"
        case let .androidAVDDelete(request): "androidAVDs-" + request.identity.name
        case let .androidSDKPackageDelete(request):
            LocationCatalog.androidSDK.id + "-" + ProtectedPaths.normalize(request.identity.directory)
        case let .runtimeDelete(identifier, _, _, _, _):
            "runtime-\(identifier)"
        }
    }

    public var name: String {
        switch self {
        case let .androidAVDDelete(request): request.displayName
        case let .androidSDKPackageDelete(request): request.displayName
        case let .path(_, name, _, _, _, _, _, _):
            name
        case let .simulatorErase(_, name, _, _, _),
             let .simulatorDelete(_, name, _, _, _),
             let .xctestSimulatorDelete(_, _, _, _, _, name, _, _),
             let .runtimeDelete(_, name, _, _, _):
            name
        }
    }

    public var tier: Tier {
        switch self {
        case let .path(_, _, _, _, tier, _, _, _):
            tier
        case .simulatorErase, .simulatorDelete, .xctestSimulatorDelete, .runtimeDelete, .androidAVDDelete,
             .androidSDKPackageDelete:
            .judgment
        }
    }

    public var consequence: String {
        switch self {
        case .androidAVDDelete:
            "Permanently deletes this device, its apps, settings, local data and snapshots. Do not start it during removal."
        case let .androidSDKPackageDelete(request):
            request.identity.consequence
        case let .path(_, _, _, _, _, consequence, _, _):
            consequence
        case let .simulatorErase(_, _, _, consequence, _),
             let .simulatorDelete(_, _, _, consequence, _),
             let .xctestSimulatorDelete(_, _, _, _, _, _, consequence, _),
             let .runtimeDelete(_, _, consequence, _, _):
            consequence
        }
    }

    public var reclaimableBytes: Int64 {
        switch self {
        case let .androidAVDDelete(request): request.estimatedBytes
        case let .androidSDKPackageDelete(request): request.estimatedBytes
        case let .path(_, _, _, _, _, _, bytes, _),
             let .simulatorErase(_, _, _, _, bytes),
             let .simulatorDelete(_, _, _, _, bytes),
             let .xctestSimulatorDelete(_, _, _, _, _, _, _, bytes),
             let .runtimeDelete(_, _, _, bytes, _):
            bytes
        }
    }

    /// The guard's receipt for a path target, or `nil` for a `simctl` target.
    public var validatedPath: ValidatedPath? {
        if case let .path(_, _, validatedPath, _, _, _, _, _) = self {
            return validatedPath
        }
        return nil
    }

    public var precondition: DeletionPrecondition? {
        if case let .path(_, _, _, _, _, _, _, precondition) = self {
            return precondition
        }
        return nil
    }

    public var isFlagged: Bool {
        tier.isFlagged
    }
}
