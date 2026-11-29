import Foundation

struct AberrantPaths {
    let config: URL
    let state: URL
    let data: URL
    /// Where the computer-use helper is installed. An isolated instance gets its own, so it never runs the user's helper.
    let applications: URL

    var socket: URL { state.appendingPathComponent("control.sock") }

    init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        if let home = environment["ABERRANT_HOME"], home.hasPrefix("/") {
            let root = URL(fileURLWithPath: home, isDirectory: true)
            config = root.appendingPathComponent("config", isDirectory: true)
            state = root.appendingPathComponent("state", isDirectory: true)
            data = root.appendingPathComponent("data", isDirectory: true)
            applications = root.appendingPathComponent("Applications", isDirectory: true)
        } else {
            let home = FileManager.default.homeDirectoryForCurrentUser
            func directory(_ key: String, fallback: String) -> URL {
                let base: URL
                if let path = environment[key], path.hasPrefix("/") {
                    base = URL(fileURLWithPath: path, isDirectory: true)
                } else {
                    base = home.appendingPathComponent(fallback, isDirectory: true)
                }
                return base.appendingPathComponent("aberrant", isDirectory: true)
            }
            config = directory("XDG_CONFIG_HOME", fallback: ".config")
            state = directory("XDG_STATE_HOME", fallback: ".local/state")
            data = directory("XDG_DATA_HOME", fallback: ".local/share")
            applications = URL(fileURLWithPath: "/Applications", isDirectory: true)
        }
    }
}
