import Darwin
import Foundation

/// Finds and recognizes Gradle and Flutter build output inside folders the user chose.
public enum ProjectBuildOutput {
    static let gradleMarkers = ["settings.gradle", "settings.gradle.kts", "build.gradle", "build.gradle.kts"]
    static let moduleMarkers = ["build.gradle", "build.gradle.kts"]
    static let flutterMarker = "pubspec.yaml"
    /// How many folders below a chosen folder a project root may sit.
    static let maximumDepth = 4
    static let maximumOutputs = 512
    /// Directories never descended into while looking for projects.
    static let skippedDirectoryNames: Set<String> = ["node_modules", "Pods", "DerivedData", "build", "Carthage"]

    /// Output folder names a project root of this kind owns.
    static func outputNames(gradle: Bool, flutter: Bool) -> [String] {
        var names: [String] = []
        if gradle || flutter { names.append("build") }
        if gradle { names += [".gradle", ".kotlin"] }
        if flutter { names.append(".dart_tool") }
        return names
    }

    /// Every recognized output under `folders`, which must already be cleared by the access gate.
    public static func discover(in folders: [URL]) -> [URL] {
        var outputs: [URL] = []
        for folder in folders {
            let folderPath = ProtectedPaths.normalize(folder)
            guard let device = directoryDevice(folderPath) else { continue }
            var queue: [(path: String, depth: Int)] = [(folderPath, 0)]
            while !queue.isEmpty, outputs.count < maximumOutputs {
                let (path, depth) = queue.removeFirst()
                guard let names = FileAccessAudit.contentsOfDirectory(atPath: path) else { continue }
                let kind = projectKind(in: path, names: Set(names))
                if kind.gradle || kind.flutter {
                    outputs += outputsOfProject(at: path, names: names, kind: kind, device: device)
                    continue
                }
                guard depth < maximumDepth else { continue }
                for name in names.sorted() where !name.hasPrefix(".") && !skippedDirectoryNames.contains(name) {
                    let child = (path as NSString).appendingPathComponent(name)
                    if directoryDevice(child) == device {
                        queue.append((child, depth + 1))
                    }
                }
            }
        }
        return Array(outputs.prefix(maximumOutputs))
    }

    /// The project root that owns `output`, or `nil` when the folder is not recognized build output.
    public static func projectRoot(ofOutput output: URL) -> URL? {
        let path = ProtectedPaths.normalize(output)
        guard !PathNormalizer.finalComponentIsSymlink(ProtectedPaths.standardize(output)),
              let device = directoryDevice(path)
        else { return nil }
        let name = (path as NSString).lastPathComponent
        let parent = (path as NSString).deletingLastPathComponent
        let grandparent = (parent as NSString).deletingLastPathComponent
        // A module's build folder belongs to the project above it, even though the module has a build file of its own.
        if name == "build",
           !(parent as NSString).lastPathComponent.hasPrefix("."),
           moduleMarkers.contains(where: { isRegularFile((parent as NSString).appendingPathComponent($0)) }),
           projectKind(in: grandparent, names: nil).gradle,
           directoryDevice(parent) == device, directoryDevice(grandparent) == device {
            return URL(fileURLWithPath: grandparent, isDirectory: true)
        }
        let parentKind = projectKind(in: parent, names: nil)
        guard outputNames(gradle: parentKind.gradle, flutter: parentKind.flutter).contains(name),
              directoryDevice(parent) == device
        else { return nil }
        return URL(fileURLWithPath: parent, isDirectory: true)
    }

    /// True when `output` is recognized build output inside one of `folders`, reached through no hidden folder.
    public static func isRecognized(_ output: URL, folders: [URL]) -> Bool {
        let path = ProtectedPaths.normalize(output)
        guard let folder = containingFolder(of: path, in: folders),
              let root = projectRoot(ofOutput: output),
              directoryDevice(folder) == directoryDevice(path)
        else { return false }
        let rootPath = ProtectedPaths.normalize(root)
        guard rootPath == folder || rootPath.hasPrefix(folder + "/") else { return false }
        let between = path.dropFirst(folder.count).split(separator: "/").dropLast()
        return !between.contains { $0.hasPrefix(".") }
    }

    /// The chosen folder `path` lies strictly inside, normalized.
    static func containingFolder(of path: String, in folders: [URL]) -> String? {
        folders.map(ProtectedPaths.normalize).first { path.hasPrefix($0 + "/") }
    }

    /// "app/build" for a module's output, ".gradle" for one at the project root.
    public static func title(for output: URL) -> String {
        guard let root = projectRoot(ofOutput: output) else { return output.lastPathComponent }
        let rootPath = ProtectedPaths.normalize(root)
        return String(ProtectedPaths.normalize(output).dropFirst(rootPath.count + 1))
    }

    /// The project folder's name.
    public static func projectName(for output: URL) -> String? {
        projectRoot(ofOutput: output)?.lastPathComponent
    }

    private static func outputsOfProject(at path: String, names: [String], kind: (gradle: Bool, flutter: Bool), device: UInt64) -> [URL] {
        var outputs: [URL] = []
        for name in outputNames(gradle: kind.gradle, flutter: kind.flutter) where names.contains(name) {
            let output = (path as NSString).appendingPathComponent(name)
            if directoryDevice(output) == device {
                outputs.append(URL(fileURLWithPath: output, isDirectory: true))
            }
        }
        guard kind.gradle else { return outputs }
        for module in names.sorted() where !module.hasPrefix(".") && !skippedDirectoryNames.contains(module) {
            let modulePath = (path as NSString).appendingPathComponent(module)
            let build = (modulePath as NSString).appendingPathComponent("build")
            guard directoryDevice(modulePath) == device,
                  moduleMarkers.contains(where: { isRegularFile((modulePath as NSString).appendingPathComponent($0)) }),
                  directoryDevice(build) == device
            else { continue }
            outputs.append(URL(fileURLWithPath: build, isDirectory: true))
        }
        return outputs
    }

    /// Which markers sit directly in `path`, as regular files.
    private static func projectKind(in path: String, names: Set<String>?) -> (gradle: Bool, flutter: Bool) {
        func has(_ name: String) -> Bool {
            if let names, !names.contains(name) { return false }
            return isRegularFile((path as NSString).appendingPathComponent(name))
        }
        return (gradleMarkers.contains(where: has), has(flutterMarker))
    }

    private static func isRegularFile(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }

    /// The device of a real directory, never following a symlink.
    private static func directoryDevice(_ path: String) -> UInt64? {
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else { return nil }
        return UInt64(info.st_dev)
    }
}
