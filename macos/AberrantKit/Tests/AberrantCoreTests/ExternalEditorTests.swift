import AberrantCore
import Foundation
import Testing

struct ExternalEditorTests {
    @Test func preferredIsTheStoredEditorWhileInstalledElseTheFirstInstalled() {
        #expect(ExternalEditor.preferred(stored: "dev.zed.Zed", installed: [.vsCode, .zed]) == .zed)
        #expect(ExternalEditor.preferred(stored: "dev.zed.Zed", installed: [.xcode, .vsCode]) == .vsCode)
        #expect(ExternalEditor.preferred(stored: nil, installed: []) == nil)
    }

    @Test func gotoCommandUsesEachEditorsLineSyntax() {
        let file = URL(fileURLWithPath: "/p/a.swift")
        func command(_ editor: ExternalEditor) -> [String] {
            let command = editor.gotoCommand(app: URL(fileURLWithPath: "/A.app"), file: file, line: 7)
            return [command.executable.path] + command.arguments
        }
        #expect(command(.cursor) == ["/A.app/Contents/Resources/app/bin/cursor", "--classic", "--goto", "/p/a.swift:7"])
        #expect(command(.vsCodium) == ["/A.app/Contents/Resources/app/bin/codium", "--goto", "/p/a.swift:7"])
        #expect(command(.zed) == ["/A.app/Contents/MacOS/cli", "/p/a.swift:7"])
        #expect(command(.xcode) == ["/usr/bin/xed", "-l", "7", "/p/a.swift"])
    }
}
