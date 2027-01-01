import XCTest

/// Goes through the app the way a person does, against the real computer app (ios/demo/pc.js), while the screens are
/// recorded for App Review. Not one of the tests: .github/workflows/ios-demo.yml runs it.
@MainActor
final class DemoTests: XCTestCase {
    private struct Computer: Decodable { let address, code: String }

    private func pair() throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        press(app.buttons["Enter the address"], after: 4)

        let computer = try JSONDecoder().decode(Computer.self, from: Data(contentsOf: URL(filePath: "/tmp/lf-demo/pc.json")))
        let address = app.textFields.firstMatch
        press(address)
        address.typeText(computer.address)
        press(app.buttons["Next"])
        XCTAssert(app.staticTexts["The 6 digits LocalFlow shows on the computer."].waitForExistence(timeout: 10))
        let code = app.textFields.firstMatch
        press(code)
        code.typeText(computer.code)
        press(app.buttons["Connect"].firstMatch)

        press(app.buttons["Continue"], after: 3) // the computer approved
        return app
    }

    func testPairAndSend() throws {
        let app = try pair()
        press(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All photos and videos'")).firstMatch, after: 3)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow Full Access"]
        if allow.waitForExistence(timeout: 10) { press(allow, after: 2) }
        press(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Send ' AND label ENDSWITH 'photos and videos'")).firstMatch, after: 3)
        XCTAssert(app.buttons["Done"].waitForExistence(timeout: 240))
        Thread.sleep(forTimeInterval: 10)
    }

    /// Not for the recording: files from the real computer app, through the real Photos. The workflow looks at where they are.
    func testReceive() throws {
        let app = try pair()
        press(app.tabBars.buttons["Receive"])
        try Data().write(to: URL(filePath: "/tmp/lf-demo/go"))
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.alerts.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Allow' OR label == 'OK'")).firstMatch
        press(allow)
        let words = { (text: String) in app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)) }
        let isThere = words("because Photos could not take it").firstMatch.waitForExistence(timeout: 60)
        keep(app, "arrived")
        XCTAssert(isThere, app.debugDescription)
        press(app.buttons["Play"].firstMatch)
        XCTAssert(app.buttons["Pause"].firstMatch.waitForExistence(timeout: 20))
        XCTAssert(app.sliders.firstMatch.waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 3)
        keep(app, "received")
        press(app.buttons["Close"].firstMatch)
        press(words("letter.pdf").firstMatch)
        Thread.sleep(forTimeInterval: 4)
        keep(app, "opened")
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        try? app.screenshot().pngRepresentation.write(to: URL(filePath: "/tmp/lf-demo/\(name).png"))
    }

    private func press(_ element: XCUIElement, after seconds: TimeInterval = 1) {
        XCTAssert(element.waitForExistence(timeout: 90), "\(element)")
        Thread.sleep(forTimeInterval: seconds)
        element.tap()
    }
}
