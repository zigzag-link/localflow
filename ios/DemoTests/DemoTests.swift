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

    /// Not for the recording: a whole folder through the real file picker, a file through the real share sheet, and another
    /// language. The workflow puts the files into LocalFlow's own folder, and looks at what is on the computer.
    func testFiles() throws {
        let app = try pair()
        let words = { (app: XCUIApplication, text: String) in app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch }
        press(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Files'")).firstMatch, after: 3)
        Thread.sleep(forTimeInterval: 5)
        keep(app, "picker")
        openOwnFolder(app)
        keep(app, "picker-folder")
        press(app.buttons["Open"].firstMatch)
        let isSent = app.buttons["Done"].waitForExistence(timeout: 300) // some runners are slow
        keep(app, "files-sent")
        XCTAssert(isSent, app.debugDescription) // and nobody taps Done

        let files = XCUIApplication(bundleIdentifier: "com.apple.DocumentsApp")
        files.launch()
        Thread.sleep(forTimeInterval: 5)
        keep(files, "files-app")
        func share(_ name: String, ready: String, done: String) {
            let file = words(files, name)
            if !file.waitForExistence(timeout: 5) { openOwnFolder(files) }
            XCTAssert(file.waitForExistence(timeout: 20), files.debugDescription)
            file.press(forDuration: 1.5)
            let menu = files.buttons["Share"].firstMatch, own = files.cells["LocalFlow"].firstMatch
            press(menu, after: 2)
            if !own.waitForExistence(timeout: 15), menu.isHittable { menu.tap() } // the menu was still opening, and did not take the tap
            Thread.sleep(forTimeInterval: 5)
            keep(files, "share-sheet-\(name)")
            XCTAssert(own.waitForExistence(timeout: 20), files.debugDescription)
            own.tap()
            let isReady = words(files, ready).waitForExistence(timeout: 30)
            keep(files, "shared-\(name)")
            XCTAssert(isReady, files.debugDescription)
            press(files.buttons[done].firstMatch)
        }
        share("report", ready: "1 file is ready", done: "Done")
        app.activate() // it is sent by itself, and the page of the folder gives way
        let isThere = words(app, "The file is on the computer").waitForExistence(timeout: 90)
        keep(app, "shared-sent")
        XCTAssert(isThere, app.debugDescription)

        app.terminate()
        app.launchArguments = []
        app.launch()
        press(app.tabBars.buttons["Settings"], after: 4)
        let language = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Language of this iPhone' OR value CONTAINS 'Language of this iPhone'")).firstMatch
        for _ in 0..<5 where !language.isHittable { app.swipeUp() }
        press(language)
        press(app.buttons["العربية"].firstMatch)
        XCTAssert(words(app, "To see the new language").waitForExistence(timeout: 10), app.debugDescription)
        keep(app, "language-chosen")
        app.terminate()
        app.launch()
        XCTAssert(app.tabBars.buttons["الإعدادات"].waitForExistence(timeout: 20), app.debugDescription)
        Thread.sleep(forTimeInterval: 4)
        keep(app, "language")

        // the share sheet follows, a kind of file nobody knows goes too, and so it does after a relaunch
        files.activate()
        share("notes", ready: "ملف واحد جاهز", done: "تم")
        app.activate()
        Thread.sleep(forTimeInterval: 15) // the page says the same for both files: whether it came is checked on the computer
        keep(app, "shared-sent-ar")
    }

    private func openOwnFolder(_ app: XCUIApplication) {
        let own = app.cells.matching(NSPredicate(format: "label BEGINSWITH 'LocalFlow'")).firstMatch
        for name in ["Browse", "On My iPhone"] where !own.exists {
            let place = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ AND (elementType == %d OR elementType == %d)", name, XCUIElement.ElementType.button.rawValue, XCUIElement.ElementType.cell.rawValue)).firstMatch
            if place.waitForExistence(timeout: 5) { place.tap(); Thread.sleep(forTimeInterval: 3) }
        }
        XCTAssert(own.waitForExistence(timeout: 10), app.debugDescription)
        own.tap()
        Thread.sleep(forTimeInterval: 3)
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
