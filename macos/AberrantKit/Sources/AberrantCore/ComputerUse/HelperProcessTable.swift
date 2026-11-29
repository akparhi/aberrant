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

    /// Now, in the units of `started`.
    static func clock() -> UInt64 {
        var now = timeval()
        gettimeofday(&now, nil)
        return UInt64(now.tv_sec) * 1_000_000 + UInt64(now.tv_usec)
    }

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

    /// The lowest file-backed region is the main executable's text. `proc_pidpath` cannot tell an old build from a
    /// new one, because it still reports the path after a new file is renamed over it.
    fileprivate static func image(of pid: pid_t) -> FileID? {
        var address: UInt64 = 0
        for _ in 0..<64 {
            var region = proc_regionwithpathinfo()
            let size = Int32(MemoryLayout<proc_regionwithpathinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDREGIONPATHINFO, address, &region, size) == size else { return nil }
            if region.prp_vip.vip_path.0 != 0 {
                return FileID(device: UInt64(region.prp_vip.vip_vi.vi_stat.vst_dev), inode: region.prp_vip.vip_vi.vi_stat.vst_ino)
            }
            address = region.prp_prinfo.pri_address + region.prp_prinfo.pri_size
        }
        return nil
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
    /// Processes running the file installed at the executable path when the table was read.
    private let currentBuild: Set<pid_t>

    /// Throws when the process list cannot be read, which says nothing about how many helpers run.
    public static func read(executable: URL) throws -> HelperProcessTable {
        guard let target = resolve(executable) else { return HelperProcessTable(processes: [], currentBuild: []) }
        var info = stat()
        let installed = stat(target, &info) == 0 ? FileID(device: UInt64(info.st_dev), inode: info.st_ino) : nil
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
        let processes = candidates.compactMap(HelperProcess.read).filter { $0.executable == target }
        let current = processes.filter { installed != nil && HelperProcess.image(of: $0.pid) == installed }
        return HelperProcessTable(processes: processes, currentBuild: Set(current.map(\.pid)))
    }

    /// `pid` as a process of `executable` that started no earlier than `since`, nil for anything else.
    static func process(_ pid: pid_t, of executable: URL, startedSince since: UInt64) -> HelperProcess? {
        guard let process = HelperProcess.read(pid), process.executable == resolve(executable), process.started >= since
        else { return nil }
        return process
    }

    private static func resolve(_ executable: URL) -> String? {
        guard let resolved = realpath(executable.path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// False for a process still running a build that was replaced after it started.
    public func runsInstalledBuild(_ process: HelperProcess) -> Bool {
        currentBuild.contains(process.pid)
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

/// A file's identity, which stays with the file when another is renamed over its path.
struct FileID: Equatable, Sendable {
    let device: UInt64
    let inode: UInt64
}
