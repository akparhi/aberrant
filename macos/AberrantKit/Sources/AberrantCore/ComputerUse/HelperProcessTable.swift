import Foundation

/// Reads `ps -axww -o pid=,command=` output for the helper's processes on one socket.
public struct HelperProcessTable: Sendable {
    private let rows: [(pid: Int32, command: Substring)]

    public init(_ psOutput: String) {
        rows = psOutput.split(separator: "\n").compactMap { line in
            let trimmed = line.drop { $0 == " " }
            guard let space = trimmed.firstIndex(of: " "), let pid = Int32(trimmed[..<space]) else { return nil }
            return (pid, trimmed[trimmed.index(after: space)...])
        }
    }

    /// Daemons serving `socket`, whoever started them and with whatever options.
    public func servers(socket: URL) -> [Int32] {
        let marker = "/cua-driver serve --socket \(socket.path)"
        return rows.filter { row in
            guard let range = row.command.range(of: marker) else { return false }
            return range.upperBound == row.command.endIndex || row.command[range.upperBound] == " "
        }.map(\.pid)
    }

    /// `aberrant cua mcp` execs into `<helper> mcp --socket <socket>`, so each attached proxy is one such row.
    public func proxies(socket: URL) -> Int {
        let suffix = "/cua-driver mcp --socket \(socket.path)"
        return rows.count { $0.command.hasSuffix(suffix) }
    }
}
