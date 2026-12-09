import CruftlessAgentProtocol
import Darwin
import Foundation

/// Reads the process table through libproc and app names from `Info.plist`, never inside a privacy-protected area.
public struct LiveProcessTable: AgentProcessTableReading {
    static let maxInfoPlistBytes = 1_048_576

    private let protectedPrefixes: [String]

    public init(home: String? = AgentSocketPath.accountHome()) {
        let homeAreas = ["Desktop", "Documents", "Downloads", "Library/Mobile Documents", "Library/CloudStorage"]
        let homes = Set([home, home.flatMap(Self.resolvedPath)].compactMap(\.self))
        protectedPrefixes = homes.flatMap { home in homeAreas.map { "\(home)/\($0)/" } } + ["/Volumes/"]
    }

    public func parentPID(of pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return pid_t(bitPattern: info.pbi_ppid)
    }

    public func executablePath(of pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(bytes: buffer[0 ..< Int(length)], encoding: .utf8)
    }

    public func bundleName(atPath bundlePath: String) -> String? {
        guard !isProtected(bundlePath), let data = Self.readRegularFile(bundlePath + "/Contents/Info.plist"),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return Self.nonEmpty(plist["CFBundleDisplayName"]) ?? Self.nonEmpty(plist["CFBundleName"])
    }

    func isProtected(_ path: String) -> Bool {
        protectedPrefixes.contains { path.hasPrefix($0) }
    }

    /// Reads a regular file of at most `maxInfoPlistBytes` without following a final symlink or blocking on a FIFO.
    static func readRegularFile(_ path: String) -> Data? {
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size >= 0, info.st_size <= maxInfoPlistBytes else { return nil }
        var data = Data(count: Int(info.st_size))
        var offset = 0
        while offset < data.count {
            let count = data.withUnsafeMutableBytes { read(descriptor, $0.baseAddress! + offset, $0.count - offset) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { break }
            offset += count
        }
        return offset == data.count ? data : nil
    }

    private static func resolvedPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(validatingCString: resolved)
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        return text
    }
}
