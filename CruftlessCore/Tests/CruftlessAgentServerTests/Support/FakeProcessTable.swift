import CruftlessAgentServer
import Darwin
import Synchronization

/// A process chain from the peer up; the last entry's parent is launchd.
final class FakeProcessTable: AgentProcessTableReading {
    private let paths: [pid_t: String]
    private let parents: [pid_t: pid_t]
    private let apps: [String: String]
    private let lookups = Mutex(0)
    private let bundleReads = Mutex<[String]>([])

    var lookupCount: Int {
        lookups.withLock { $0 }
    }

    var bundlesRead: [String] {
        bundleReads.withLock { $0 }
    }

    init(chain: [(pid: pid_t, path: String)], apps: [String: String], parents: [pid_t: pid_t] = [:]) {
        var pathByPID: [pid_t: String] = [1: "/sbin/launchd"]
        var parentByPID: [pid_t: pid_t] = [1: 0]
        for (index, entry) in chain.enumerated() {
            pathByPID[entry.pid] = entry.path
            parentByPID[entry.pid] = index + 1 < chain.count ? chain[index + 1].pid : 1
        }
        paths = pathByPID
        self.parents = parentByPID.merging(parents) { _, override in override }
        self.apps = apps
    }

    func parentPID(of pid: pid_t) -> pid_t? {
        lookups.withLock { $0 += 1 }
        return parents[pid]
    }

    func executablePath(of pid: pid_t) -> String? {
        lookups.withLock { $0 += 1 }
        return paths[pid]
    }

    func bundleName(atPath bundlePath: String) -> String? {
        bundleReads.withLock { $0.append(bundlePath) }
        return apps[bundlePath]
    }
}
