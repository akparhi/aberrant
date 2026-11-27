import XCTest

class AberrantUITestCase: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func launchAberrant() throws -> XCUIApplication {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let configHome = directory.appendingPathComponent("config")
        let config = configHome.appendingPathComponent("ghostty/config.ghostty")
        let app = XCUIApplication()
        let defaultsSuite = "AberrantUITests.\(directory.lastPathComponent)"
        try FileManager.default.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
        addTeardownBlock { @MainActor in
            if app.state != .notRunning { app.terminate() }
            UserDefaults.standard.removePersistentDomain(forName: defaultsSuite)
            try FileManager.default.removeItem(at: directory)
        }

        try """
        window-save-state = never
        confirm-close-surface = false
        quit-after-last-window-closed = true
        """.write(to: config, atomically: true, encoding: .utf8)
        app.launchArguments = ["--config-default-files=false", "--config-file=\(config.path)"]
        app.launchEnvironment["GHOSTTY_CONFIG_PATH"] = config.path
        app.launchEnvironment["GHOSTTY_USER_DEFAULTS_SUITE"] = defaultsSuite
        app.launchEnvironment["XDG_CONFIG_HOME"] = configHome.path
        app.launchEnvironment["ZDOTDIR"] = directory.path
        app.launchEnvironment["LLVM_PROFILE_FILE"] = directory.appendingPathComponent("%p.profraw").path
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 5), "A terminal window should open")
        return app
    }
}

final class SmokeTests: AberrantUITestCase {
    @MainActor
    func testTypedCommandProducesTerminalOutput() async throws {
        let app = try launchAberrant()
        let window = app.windows.firstMatch
        let terminal = window.textViews.firstMatch
        XCTAssertTrue(terminal.waitForExistence(timeout: 5), "The terminal should expose its text")

        let marker = "aberrant-smoke-\(UUID().uuidString.prefix(8))"
        // Split the marker so the echoed command cannot satisfy the assertion.
        app.typeText("printf '%s%s\\n' aberrant- \(marker.dropFirst("aberrant-".count))\r")
        let output = NSPredicate(format: "value CONTAINS %@", marker)
        let observed = XCTNSPredicateExpectation(predicate: output, object: terminal)
        XCTAssertEqual(XCTWaiter.wait(for: [observed], timeout: 5), .completed, "Terminal output should contain \(marker)")

        let screenshot = XCTAttachment(screenshot: window.screenshot())
        screenshot.name = "Aberrant Smoke"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
