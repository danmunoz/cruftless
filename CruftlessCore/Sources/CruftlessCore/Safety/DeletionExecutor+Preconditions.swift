import Foundation

extension DeletionExecutor {
    /// Re-checks a plan-time precondition at execute time.
    package static func check(_ precondition: DeletionPrecondition) -> String? {
        switch precondition {
        case let .simulatorShutdown(devicePlist, deviceName):
            let deviceDirectory = devicePlist.deletingLastPathComponent()
            guard let device = DeviceStore.parseDevicePlist(at: devicePlist, deviceDirectory: deviceDirectory) else {
                return "\(deviceName)'s device.plist can't be read, so its state is unknown"
            }
            guard device.state.isShutdown else {
                return "\(deviceName) is no longer shut down"
            }
            return nil
        case let .derivedDataProjectMissing(folder, workspacePath, name):
            guard DerivedDataWorkspaceReader.isStillOrphaned(folder: folder, workspacePath: workspacePath) else {
                return "\(name)'s project is no longer confirmed missing"
            }
            return nil
        case .androidStudioClosed:
            return AndroidStudioProcess.isRunning() ? "Android Studio is open" : nil
        case let .gradleIdle(entryPath, version):
            return GradleProcessSnapshot.current().isUsing(entryPath: entryPath, version: version)
                ? "a running Gradle process is using it"
                : nil
        case let .projectBuildOutput(path):
            return ProjectBuildOutput.projectRoot(ofOutput: URL(fileURLWithPath: path, isDirectory: true)) == nil
                ? "it is no longer build output of a Gradle or Flutter project"
                : nil
        }
    }
}
