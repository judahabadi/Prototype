import XCTest

/// Screenshots every host-app screen so layouts can be checked across device
/// sizes, landscape, and large text. Run by .github/workflows/screen-sizes.yml.
final class ScreenSizeUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        sleep(1)
    }

    @MainActor func testPortrait() { captureAll(prefix: "portrait", extraArgs: []) }

    @MainActor func testLandscape() {
        XCUIDevice.shared.orientation = .landscapeLeft
        captureAll(prefix: "landscape", extraArgs: [])
        XCUIDevice.shared.orientation = .portrait
    }

    @MainActor func testLargeText() {
        captureAll(prefix: "largetext",
                   extraArgs: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
    }

    // MARK: - Flow

    @MainActor
    private func captureAll(prefix: String, extraArgs: [String]) {
        // Onboarding
        var app = launch(["-hasCompletedOnboarding", "NO"] + extraArgs)
        snap(app, prefix, "1-welcome")
        app.buttons["Get Started"].tap()
        _ = app.buttons["Continue without an account"].waitForExistence(timeout: 5)
        snap(app, prefix, "2-account")
        app.buttons["Continue without an account"].tap()
        _ = app.staticTexts["Your languages"].waitForExistence(timeout: 5)
        snap(app, prefix, "3-languages")
        app.buttons["Continue"].firstMatch.tap()
        _ = app.staticTexts["Enable the keyboard"].waitForExistence(timeout: 5)
        snap(app, prefix, "4-setup")
        app.terminate()

        // Home
        app = launch(["-hasCompletedOnboarding", "YES"] + extraArgs)
        sleep(1)
        snap(app, prefix, "5-home-top")
        app.swipeUp()
        snap(app, prefix, "6-home-scrolled")

        let upgrade = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Upgrade to Premium'")).firstMatch
        var tries = 0
        while !(upgrade.exists && upgrade.isHittable) && tries < 6 { app.swipeUp(); tries += 1 }
        if upgrade.exists {
            upgrade.tap()
            sleep(2)
            snap(app, prefix, "7-paywall")
            app.buttons["Close"].firstMatch.tap()
            sleep(1)
        }

        app.buttons["Try It"].firstMatch.tap()
        sleep(1)
        snap(app, prefix, "8-try-it")
        app.terminate()
    }

    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ prefix: String, _ name: String) {
        let device = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "device"
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "\(device)__\(prefix)__\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
