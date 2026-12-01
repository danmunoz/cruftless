import Darwin
import Foundation

/// The running Gradle daemons and Java processes, read through libproc and sysctl without spawning anything.
public struct GradleProcessSnapshot: Sendable, Equatable {
    /// Versions of the Gradle daemons that are running.
    public let daemonVersions: Set<String>
    /// Executable paths of every inspectable process.
    public let executablePaths: [String]
    /// Every argument of every running Java process.
    public let javaArguments: [String]

    public init(daemonVersions: Set<String>, executablePaths: [String], javaArguments: [String]) {
        self.daemonVersions = daemonVersions
        self.executablePaths = executablePaths
        self.javaArguments = javaArguments
    }

    public static let idle = GradleProcessSnapshot(daemonVersions: [], executablePaths: [], javaArguments: [])

    /// Reads the live process table.
    public static func current() -> GradleProcessSnapshot {
        let executables = AndroidStudioProcess.runningExecutablePathsByPID()
        var versions: Set<String> = []
        var arguments: [String] = []
        for (pid, path) in executables where (path as NSString).lastPathComponent == "java" {
            guard let argv = GradleProcesses.arguments(of: pid) else { continue }
            arguments.append(contentsOf: argv)
            if let version = GradleProcesses.daemonVersion(in: argv) {
                versions.insert(version)
            }
        }
        return GradleProcessSnapshot(daemonVersions: versions, executablePaths: executables.map(\.path), javaArguments: arguments)
    }

    /// True when a daemon of the entry's version runs, a process runs from inside the entry, or a Java process names it.
    public func isUsing(entryPath: String, version: String?) -> Bool {
        if let version, daemonVersions.contains(version) { return true }
        let prefix = entryPath + "/"
        return executablePaths.contains { $0 == entryPath || $0.hasPrefix(prefix) }
            || javaArguments.contains { $0 == entryPath || $0.contains(prefix) }
    }
}

enum GradleProcesses {
    static let daemonMainClass = "org.gradle.launcher.daemon.bootstrap.GradleDaemon"

    /// The version argument that follows the daemon's main class.
    static func daemonVersion(in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: daemonMainClass), index + 1 < arguments.count else { return nil }
        let version = arguments[index + 1]
        return GradleCacheEntryPolicy.isGradleVersionDirectory(version) ? version : nil
    }

    /// The argument vector of a process this user owns, or `nil` when it cannot be read.
    static func arguments(of pid: pid_t) -> [String]? {
        var argumentMax: Int32 = 0
        var size = MemoryLayout<Int32>.size
        var maxMIB: [Int32] = [CTL_KERN, KERN_ARGMAX]
        guard sysctl(&maxMIB, 2, &argumentMax, &size, nil, 0) == 0, argumentMax > 0 else { return nil }

        var buffer = [UInt8](repeating: 0, count: Int(argumentMax))
        var length = buffer.count
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        guard sysctl(&mib, 3, &buffer, &length, nil, 0) == 0 else { return nil }
        return parseProcessArguments(Array(buffer.prefix(length)))
    }

    /// Parses a `KERN_PROCARGS2` buffer: a 32-bit argc, the executable path, padding, then argc strings.
    static func parseProcessArguments(_ bytes: [UInt8]) -> [String]? {
        guard bytes.count >= 4 else { return nil }
        let count = bytes[0 ..< 4].enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
        var index = 4
        while index < bytes.count, bytes[index] != 0 { index += 1 }
        while index < bytes.count, bytes[index] == 0 { index += 1 }

        var arguments: [String] = []
        while arguments.count < count, index < bytes.count {
            let start = index
            while index < bytes.count, bytes[index] != 0 { index += 1 }
            arguments.append(String(bytes: bytes[start ..< index], encoding: .utf8) ?? "")
            index += 1
        }
        return arguments
    }
}
