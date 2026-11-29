import Foundation
import AberrantCore
import Testing

@Suite("ComputerUse.HelperProcessTable") struct ComputerUse_HelperProcessTable {
    static let socket = URL(fileURLWithPath: "/tmp/aberrant-cua-501/cua.sock")
    static let driver = "/Applications/Aberrant Computer Use.app/Contents/MacOS/cua-driver"
    static let table = HelperProcessTable("""
      311 \(driver) serve --socket /tmp/aberrant-cua-501/cua.sock --cursor-theme dev.aberrant.cursor.aberrant --no-permissions-gate
      312 \(driver) serve --socket /tmp/aberrant-cua-501/cua.sock
      313 \(driver) serve --socket /tmp/aberrant-cua-501/cua.sock.other
     4401 \(driver) mcp --socket /tmp/aberrant-cua-501/cua.sock
     4402 /opt/bun /tmp/stub/cua-driver mcp --socket /tmp/aberrant-cua-501/cua.sock
     4403 \(driver) mcp --socket /tmp/aberrant-cua-502/cua.sock
     4404 grep serve --socket /tmp/aberrant-cua-501/cua.sock
    """)

    @Test func findsEveryDaemonServingTheSocketWhoeverStartedIt() {
        #expect(Self.table.servers(socket: Self.socket) == [311, 312])
    }

    @Test func countsTheProxiesAttachedToTheSocket() {
        #expect(Self.table.proxies(socket: Self.socket) == 2)
    }
}
