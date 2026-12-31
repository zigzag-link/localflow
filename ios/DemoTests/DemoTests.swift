import XCTest

/// Goes through the app the way a person does, against the real computer app (ios/demo/pc.js), while the screens are
/// recorded for App Review. Not one of the tests: .github/workflows/ios-demo.yml runs it.
@MainActor
final class DemoTests: XCTestCase {
    private struct Computer: Decodable { let address, code: String }

    func testPairAndSend() throws {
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
        press(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All photos and videos'")).firstMatch, after: 3)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow Full Access"]
        if allow.waitForExistence(timeout: 10) { press(allow, after: 2) }
        press(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Send ' AND label ENDSWITH 'photos and videos'")).firstMatch, after: 3)
        XCTAssert(app.buttons["Done"].waitForExistence(timeout: 240))
        Thread.sleep(forTimeInterval: 10)
    }

    private func press(_ element: XCUIElement, after seconds: TimeInterval = 1) {
        XCTAssert(element.waitForExistence(timeout: 90), "\(element)")
        Thread.sleep(forTimeInterval: seconds)
        element.tap()
    }
}
