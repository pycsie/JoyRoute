import XCTest

/// Opens every page of the installed app and keeps a picture of each.
final class Checks: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "com.SideStore.SideStore")
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() {
        self.continueAfterFailure = true
        self.app.launchArguments = ["-hasCompletedOnboarding", "YES"]
        self.app.launchEnvironment = ["STOCKS_ADDRESS": "https://127.0.0.1:8443/?token=demo"]
    }

    private func shoot(_ name: String, after seconds: TimeInterval = 2) {
        Thread.sleep(forTimeInterval: seconds)
        try! XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/screens/\(name).png"))
    }

    /// iOS asks about notifications and the local network at the first start.
    private func allowSystemQuestions() {
        for _ in 0..<3 {
            let allow = self.springboard.buttons.matching(NSPredicate(format: "label IN {'Allow', '允許'}")).firstMatch
            guard allow.waitForExistence(timeout: 3) else { return }
            allow.tap()
        }
    }

    private func tab(_ name: String) { self.app.tabBars.buttons[name].tap() }
    private func text(_ part: String) -> XCUIElement { self.app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch }
    private func expect(_ part: String, _ line: UInt = #line) { XCTAssertTrue(self.text(part).waitForExistence(timeout: 8), "missing: \(part)", line: line) }

    func test1Pages() {
        self.app.launch()
        self.allowSystemQuestions()
        XCTAssertTrue(self.app.tabBars.buttons["首頁"].waitForExistence(timeout: 60))
        XCTAssertEqual(self.app.tabBars.buttons.count, 5)
        self.expect("點一下顯示金額")
        XCTAssertFalse(self.text("1,234,560").exists, "the amount shows before it is unlocked")
        self.shoot("01-home-covered", after: 3)
        self.text("點一下顯示金額").tap()
        self.expect("1,234,560")
        self.shoot("02-home")
        self.app.swipeUp()
        self.shoot("03-home-end")

        self.tab("資產")
        self.expect("持股 9 檔")
        self.shoot("04-assets")
        self.app.swipeUp()
        self.shoot("05-assets-end")
        self.app.swipeDown(); self.app.swipeDown()
        self.text("示範金控").tap()
        self.expect("要留意")
        self.shoot("06-holding")
        self.app.buttons["完成"].firstMatch.tap()
        self.text("總市值").tap()
        self.expect("資產走勢")
        self.shoot("07-trend")
        self.app.buttons["完成"].firstMatch.tap()

        self.tab("KD")
        self.expect("已實現")
        self.shoot("08-kd")
        self.tab("更多")
        self.expect("大盤風向")
        self.shoot("09-more")
        for (index, page) in ["大盤風向", "定期定額", "通知與到價提醒", "主機狀態", "台股設定", "功能開關"].enumerated() {
            self.text(page).tap()
            self.shoot("1\(index)-more-page")
            self.app.navigationBars.buttons.firstMatch.tap()
            Thread.sleep(forTimeInterval: 1)
        }
        self.app.swipeUp()
        self.text("SideStore 頁面").tap()
        for (index, page) in ["My Apps", "SideStore 設定", "Sources"].enumerated() {
            self.text(page).tap()
            self.shoot("2\(index)-sidestore", after: 3)
            let done = self.app.navigationBars.buttons.matching(NSPredicate(format: "label IN {'Done', '完成'}")).firstMatch
            XCTAssertTrue(done.exists, "no way back from \(page)")
            if done.exists { done.tap() } else { self.app.swipeDown(velocity: .fast) }
            Thread.sleep(forTimeInterval: 1)
        }

        self.tab("定位")
        self.shoot("30-map", after: 6)
    }

    func test2Background() {
        self.app.launch()
        self.expect("點一下顯示金額")
        self.text("點一下顯示金額").tap()
        self.expect("1,234,560")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        self.app.activate()
        self.expect("點一下顯示金額")
        XCTAssertFalse(self.text("1,234,560").exists, "the amount shows again after the app was in the background")
        // Pages that are not on screen must leave the host alone.
        self.tab("資產"); self.expect("持股 9 檔")
        self.tab("更多"); self.expect("大盤風向")
        NSLog("QUIET FROM HERE"); try? "quiet".write(toFile: "/tmp/screens/quiet", atomically: true, encoding: .utf8)
        Thread.sleep(forTimeInterval: 40)
        try? FileManager.default.removeItem(atPath: "/tmp/screens/quiet")
    }

    func test3Crash() {
        self.app.launch()
        self.expect("點一下顯示金額")
        // Ended while 首頁 was on screen: the same as a crash there.
        self.app.terminate()
        self.app.launch()
        self.expect("首頁已停用")
        self.shoot("40-home-off")
        self.tab("資產"); self.expect("持股 9 檔")
        self.tab("首頁")
        self.app.buttons["重新開啟"].tap()
        self.expect("總市值")
        self.tab("更多")
        Thread.sleep(forTimeInterval: 1)
        self.app.terminate()
        self.app.launch()
        self.expect("總市值")
    }
}
