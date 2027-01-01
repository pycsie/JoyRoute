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

    /// Starting a test ends the app. Leaving it first is what a person does; without that it counts as a crash.
    override func tearDown() {
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
    }

    private func shoot(_ name: String, after seconds: TimeInterval = 2) {
        Thread.sleep(forTimeInterval: seconds)
        try! XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/screens/\(name).png"))
    }

    /// iOS asks about notifications and the local network at the first start.
    private func allowSystemQuestions() {
        for _ in 0..<3 {
            let allow = self.springboard.buttons.matching(NSPredicate(format: "label IN {'Allow', '允許'}")).firstMatch
            guard allow.waitForExistence(timeout: 2) else { return }
            allow.tap()
        }
    }

    private func text(_ part: String) -> XCUIElement { self.app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch }
    private func button(_ part: String) -> XCUIElement { self.app.buttons.matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch }

    /// A missing button is noted, and the rest is still checked.
    private func press(_ element: XCUIElement, _ name: String, _ line: UInt = #line) {
        guard element.waitForExistence(timeout: 6) else { return XCTFail("nothing to tap: \(name)", line: line) }
        element.tap()
    }
    private func tab(_ name: String, _ line: UInt = #line) { self.press(self.app.tabBars.buttons[name], name, line) }
    private func expect(_ part: String, _ line: UInt = #line) { XCTAssertTrue(self.text(part).waitForExistence(timeout: 8), "missing: \(part)", line: line) }
    private func close(_ line: UInt = #line) {
        self.press(self.app.buttons.matching(NSPredicate(format: "label IN {'Done', '完成'}")).firstMatch, "完成", line)
        Thread.sleep(forTimeInterval: 1)
    }

    /// Face ID passes by itself; the first time iOS asks whether the app may use it.
    private func passLock() {
        let ok = self.springboard.buttons.matching(NSPredicate(format: "label IN {'OK', 'Allow', '好', '允許'}")).firstMatch
        if ok.waitForExistence(timeout: 3) {
            self.shoot("00-face-id-question", after: 0)
            ok.tap()
        }
        let code = self.springboard.secureTextFields.firstMatch
        if code.waitForExistence(timeout: 2) { code.typeText("1\n") }
    }

    private func start() {
        self.app.launch()
        self.allowSystemQuestions()
        XCTAssertTrue(self.app.tabBars.buttons["首頁"].waitForExistence(timeout: 60))
    }

    private func reveal() {
        self.press(self.text("點一下顯示金額"), "點一下顯示金額")
        self.passLock()
        if !self.text("1,234,560").waitForExistence(timeout: 6) {
            self.shoot("00-not-revealed", after: 0)
            self.press(self.text("點一下顯示金額"), "點一下顯示金額")
            self.passLock()
        }
        self.expect("1,234,560")
    }

    func test1Home() {
        self.start()
        XCTAssertEqual(self.app.tabBars.buttons.count, 5)
        self.expect("點一下顯示金額")
        XCTAssertFalse(self.text("1,234,560").exists, "the amount shows before it is unlocked")
        self.expect("已買 70%")
        self.shoot("01-home-covered", after: 3)
        self.reveal()
        self.expect("8,400／12,000 元")
        self.shoot("02-home")
        self.app.swipeUp()
        self.shoot("03-home-end")
        self.press(self.text("最新通知"), "最新通知")
        self.expect("到價提醒")
        self.shoot("04-home-to-notices")
        self.tab("首頁")
        self.app.swipeDown()
        self.press(self.text("今天定投有成交"), "今天定投有成交")
        self.expect("成長組占市值")
        self.shoot("04-home-to-auto")
    }

    func test2Stocks() {
        self.start()
        self.tab("資產")
        self.passLock()
        self.expect("持股 9 檔")
        self.shoot("05-assets")
        self.press(self.text("示範金控"), "示範金控")
        self.expect("要留意")
        self.shoot("06-holding")
        self.close()
        self.press(self.text("總市值"), "總市值")
        self.expect("資產走勢")
        self.shoot("07-trend")
        self.close()
        self.app.swipeUp()
        self.shoot("08-assets-end")
        self.tab("KD")
        self.expect("下一步")
        self.shoot("09-kd")
        self.app.swipeUp(velocity: .slow)
        self.shoot("09-kd-tiles")
        for (index, tile) in ["今年已實現", "要準備", "KD 健檢", "快低檔金叉"].enumerated() {
            self.press(self.button(tile), tile)
            self.shoot("09-kd-tile\(index + 1)")
            self.close()
        }
        self.tab("首頁")
        self.expect("1,234,560")
    }

    func test3More() {
        self.start()
        self.tab("更多")
        self.expect("大盤風向")
        self.shoot("10-more")
        for (index, page) in ["大盤風向", "定期定額", "通知與到價提醒", "主機狀態", "台股設定", "功能開關"].enumerated() {
            if index > 2 { self.app.swipeUp() }
            self.press(self.button(page), page)
            if index == 0 { self.passLock() }
            self.shoot("1\(index + 1)-more-page")
            self.press(self.app.navigationBars.buttons.firstMatch, "back from \(page)")
            Thread.sleep(forTimeInterval: 1)
        }
        self.app.swipeUp()
        self.press(self.button("SideStore 頁面"), "SideStore 頁面")
        for (index, page) in ["My Apps", "SideStore 設定", "Sources"].enumerated() {
            self.press(self.button(page), page)
            self.shoot("2\(index)-sidestore", after: 3)
            self.close()
        }
    }

    func test7Houses() {
        self.start()
        self.tab("更多")
        self.app.swipeUp()
        self.press(self.button("找房"), "找房")
        self.expect("先選至少一個區")
        self.press(self.app.buttons["南屯區"], "南屯區")
        self.press(self.app.buttons["西屯區"], "西屯區")
        self.shoot("50-houses")
        self.press(self.button("查詢五家"), "查詢五家")
        XCTAssertTrue(self.app.webViews.firstMatch.waitForExistence(timeout: 10), "no page opened")
        self.shoot("51-houses-rakuya", after: 45)
        self.press(self.app.buttons["住商"], "住商")
        self.shoot("52-houses-hbhousing", after: 20)
        XCTAssertFalse(self.springboard.alerts.firstMatch.exists, "a site asks for the location")
        self.press(self.app.buttons["樂屋"], "樂屋")
        self.shoot("52-houses-rakuya-again", after: 20)
        self.press(self.app.buttons["住商"], "住商")
        self.press(self.button("更多動作"), "更多動作")
        self.shoot("53-houses-menu", after: 1)
        self.press(self.button("設成起始頁"), "設成起始頁")
        self.expect("下次會直接打開這一頁")
        self.app.alerts.buttons.firstMatch.tap()
        // The conditions are still there after going back, and after starting again.
        self.press(self.app.navigationBars.buttons.firstMatch, "back")
        XCTAssertTrue(self.app.buttons["南屯區"].waitForExistence(timeout: 4) && self.app.buttons["南屯區"].isSelected, "the district was not kept")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        self.start()
        self.tab("更多")
        self.app.swipeUp()
        self.press(self.button("找房"), "找房")
        XCTAssertTrue(self.app.buttons["南屯區"].waitForExistence(timeout: 4) && self.app.buttons["南屯區"].isSelected, "the conditions were not saved")
    }

    func test4Map() {
        self.start()
        self.tab("定位")
        self.shoot("30-map", after: 6)
        self.app.alerts.buttons.firstMatch.tap()
        self.app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.35)).tap()
        self.press(self.button("儲存這個地點"), "儲存這個地點")
        let name = self.app.textFields["名稱"]
        if name.waitForExistence(timeout: 4) { name.typeText("示範公園") }
        self.press(self.app.buttons["儲存"], "儲存")
        self.expect("示範公園")
        self.shoot("31-map")
        self.tab("首頁")
        self.expect("總市值")
    }

    func test5Background() {
        self.start()
        self.reveal()
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        self.app.activate()
        self.expect("點一下顯示金額")
        XCTAssertFalse(self.text("1,234,560").exists, "the amount shows again after the app was in the background")
        self.tab("資產"); self.passLock(); self.expect("持股 9 檔")
        // Coming back to a stock page asks once more.
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        self.app.activate()
        self.passLock(); self.expect("持股 9 檔")
        // Pages that are not on screen must leave the host alone.
        self.tab("更多"); self.expect("大盤風向")
        Thread.sleep(forTimeInterval: 3)
        try? "quiet".write(toFile: "/tmp/screens/quiet", atomically: true, encoding: .utf8)
        Thread.sleep(forTimeInterval: 40)
        try? FileManager.default.removeItem(atPath: "/tmp/screens/quiet")
    }

    func test6Crash() {
        self.start()
        self.expect("點一下顯示金額")
        // Ended while 首頁 was on screen: the same as a crash there.
        self.app.terminate()
        self.start()
        self.expect("首頁已停用")
        self.shoot("40-home-off")
        self.tab("資產"); self.passLock(); self.expect("持股 9 檔")
        self.tab("首頁")
        self.press(self.button("重新開啟"), "重新開啟")
        self.expect("總市值")
        self.tab("更多")
        Thread.sleep(forTimeInterval: 1)
        self.app.terminate()
        self.start()
        self.expect("總市值")
    }
}
