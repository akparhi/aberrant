import Foundation

/// A desktop editor aberrant can hand a file or folder to, in the order the menu lists them.
public enum ExternalEditor: String, CaseIterable, Sendable {
    case cursor = "com.todesktop.230313mzl4w4u92"
    case vsCode = "com.microsoft.VSCode"
    case vsCodeInsiders = "com.microsoft.VSCodeInsiders"
    case vsCodium = "com.vscodium"
    case windsurf = "com.exafunction.windsurf"
    case zed = "dev.zed.Zed"
    case xcode = "com.apple.dt.Xcode"

    public var bundleID: String { rawValue }

    public var name: String {
        switch self {
        case .cursor: "Cursor"
        case .vsCode: "VS Code"
        case .vsCodeInsiders: "VS Code Insiders"
        case .vsCodium: "VSCodium"
        case .windsurf: "Windsurf"
        case .zed: "Zed"
        case .xcode: "Xcode"
        }
    }

    /// The last picked editor while it is still installed, else the first installed one in menu order.
    public static func preferred(stored: String?, installed: [ExternalEditor]) -> ExternalEditor? {
        if let stored = stored.flatMap(ExternalEditor.init(rawValue:)), installed.contains(stored) { return stored }
        return allCases.first(where: installed.contains)
    }

    /// The command that opens `file` at `line` in the editor installed at `app`.
    public func gotoCommand(app: URL, file: URL, line: Int) -> (executable: URL, arguments: [String]) {
        let vsCodeCLI = app.appendingPathComponent("Contents/Resources/app/bin")
        switch self {
        case .cursor:
            return (vsCodeCLI.appendingPathComponent("cursor"), ["--classic", "--goto", "\(file.path):\(line)"])
        case .vsCode, .vsCodeInsiders, .vsCodium, .windsurf:
            let tool = switch self {
            case .vsCodeInsiders: "code-insiders"
            case .vsCodium: "codium"
            case .windsurf: "windsurf"
            default: "code"
            }
            return (vsCodeCLI.appendingPathComponent(tool), ["--goto", "\(file.path):\(line)"])
        case .zed:
            return (app.appendingPathComponent("Contents/MacOS/cli"), ["\(file.path):\(line)"])
        case .xcode:
            return (URL(fileURLWithPath: "/usr/bin/xed"), ["-l", "\(line)", file.path])
        }
    }
}
