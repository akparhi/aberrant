import Darwin
import Foundation
import AberrantCore

struct AgentAncestry {
    enum Agent: String {
        case claude, codex
    }

    let key: AgentKey
    let version: String?

    /// The closest ancestor process that is one of `agents`, keyed by its pid and start time.
    static func nearest(_ agents: Agent...) -> Self? {
        guard var child = ProcessIdentity(getpid()) else { return nil }
        var seen: Set<pid_t> = [child.pid]
        while child.parent > 1, seen.insert(child.parent).inserted,
              let parent = ProcessIdentity(child.parent), parent.started <= child.started {
            if let path = executablePath(parent.pid),
               let match = agents.lazy.compactMap({ Self.match($0, path: path) }).first,
               let current = ProcessIdentity(parent.pid), current.started == parent.started {
                let (seconds, microseconds) = parent.started
                return Self(key: AgentKey(rawValue: "\(parent.pid):\(seconds):\(microseconds)"), version: match.version)
            }
            child = parent
        }
        return nil
    }

    private static func executablePath(_ pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(bytes: buffer.prefix { $0 != 0 }, encoding: .utf8)
    }

    private struct Executable {
        let version: String?
    }

    private static func match(_ agent: Agent, path: String) -> Executable? {
        let components = path.split(separator: "/")
        guard let name = components.last else { return nil }
        if name == agent.rawValue { return Executable(version: nil) }
        // Claude's native installer names the executable after the installed version.
        if agent == .claude, components.dropLast().suffix(2).elementsEqual(["claude", "versions"]),
           name.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+(?:[-+][A-Za-z0-9.-]+)?/) != nil {
            return Executable(version: String(name))
        }
        return nil
    }

    private struct ProcessIdentity {
        let pid: pid_t
        let parent: pid_t
        let started: (UInt64, UInt64)

        init?(_ pid: pid_t) {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout.size(ofValue: info))
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
                  let parent = pid_t(exactly: info.pbi_ppid) else { return nil }
            self.pid = pid
            self.parent = parent
            started = (info.pbi_start_tvsec, info.pbi_start_tvusec)
        }
    }
}
