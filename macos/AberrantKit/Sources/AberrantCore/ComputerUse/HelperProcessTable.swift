import Darwin
import Foundation

/// One running process of the helper, as the kernel reports it.
public struct HelperProcess: Equatable, Sendable {
    public let pid: pid_t
    /// With `pid`, names one process even after macOS reuses the pid.
    let started: UInt64
    let executable: String
    /// The real argv, `arguments[0]` included.
    let arguments: [String]

    /// Sends `signal` only while `pid` still names this process.
    @discardableResult public func signal(_ signal: Int32) -> Bool {
        guard isAlive else { return false }
        return kill(pid, signal) == 0
    }

    public var isAlive: Bool { Self.read(pid) == self }

    /// Nil when the process has exited or cannot be inspected.
    static func read(_ pid: pid_t) -> HelperProcess? {
        var info = proc_bsdinfo()
        let infoSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, infoSize) == infoSize else { return nil }
        guard let executable = executable(of: pid), let arguments = arguments(of: pid) else { return nil }
        let started = UInt64(info.pbi_start_tvsec) * 1_000_000 + UInt64(info.pbi_start_tvusec)
        return HelperProcess(pid: pid, started: started, executable: executable, arguments: arguments)
    }

    static func executable(of pid: pid_t) -> String? {
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return nil }
        return String(cString: path)
    }

    /// `KERN_PROCARGS2` is argc, the exec path, NUL padding, then argc NUL-terminated strings.
    private static func arguments(of pid: pid_t) -> [String]? {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = Int(ARG_MAX)
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        let argc = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }
        var arguments: [String] = []
        while arguments.count < argc, index < size {
            guard let end = buffer[index..<size].firstIndex(of: 0) else { return nil }
            guard let argument = String(bytes: buffer[index..<end], encoding: .utf8) else { return nil }
            arguments.append(argument)
            index = end + 1
        }
        return arguments.count == argc ? arguments : nil
    }
}

/// This user's processes running the helper's executable, matched on their real argv.
public struct HelperProcessTable: Sendable {
    public static let requestFlag = "--cua-internal-permission-probe-request"

    private let processes: [HelperProcess]

    /// Throws when the process list cannot be read, which says nothing about how many helpers run.
    public static func read(executable: URL) throws -> HelperProcessTable {
        guard let resolved = realpath(executable.path, nil) else { return HelperProcessTable(processes: []) }
        let target = String(cString: resolved)
        free(resolved)
        let uid = getuid()
        let needed = proc_listpids(UInt32(PROC_UID_ONLY), uid, nil, 0)
        guard needed > 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        // Room for processes that start between the two calls.
        var pids = [pid_t](repeating: 0, count: Int(needed) / MemoryLayout<pid_t>.size + 256)
        let filled = proc_listpids(UInt32(PROC_UID_ONLY), uid, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard filled > 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let candidates = pids.prefix(Int(filled) / MemoryLayout<pid_t>.size).filter {
            $0 > 0 && HelperProcess.executable(of: $0) == target
        }
        return HelperProcessTable(processes: candidates.compactMap(HelperProcess.read).filter { $0.executable == target })
    }

    /// Daemons serving `socket`, whoever started them and with whatever other options.
    public func servers(socket: URL) -> [HelperProcess] {
        processes.filter { $0.runs("serve", socket: socket) }
    }

    /// `aberrant cua mcp` execs into `<helper> mcp --socket <socket>`, so each attached proxy is one such process.
    public func proxies(socket: URL) -> [HelperProcess] {
        processes.filter { $0.runs("mcp", socket: socket) }
    }

    /// Instances asking macOS for the helper's next missing grant.
    public func requests() -> [HelperProcess] {
        processes.filter { $0.arguments.dropFirst() == [Self.requestFlag] }
    }
}

private extension HelperProcess {
    func runs(_ command: String, socket: URL) -> Bool {
        guard arguments.count > 1, arguments[1] == command else { return false }
        let options = arguments.dropFirst(2)
        return zip(options, options.dropFirst()).contains { $0 == "--socket" && $1 == socket.path }
    }
}
