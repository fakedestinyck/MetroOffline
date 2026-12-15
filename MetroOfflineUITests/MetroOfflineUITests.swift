import XCTest

nonisolated final class MetroOfflineUITests: XCTestCase {
    @MainActor private var app: XCUIApplication!

    @MainActor private func start(posture: String? = nil) {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["METRO_TEST_POSTURE"] = posture
        app.launch()
        XCTAssertTrue(app.buttons["origin"].waitForExistence(timeout: 10))
    }

    @MainActor @discardableResult private func button(_ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let element = app.buttons[id].firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 5), "缺少按钮 \(id)", file: file, line: line)
        return element
    }

    @MainActor private func choose(_ field: String, _ initials: String, _ station: String) {
        button(field).tap()
        let input = app.textFields["stationQuery"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText(initials)
        let result = button("station.cn-shanghai-" + station)
        result.tap()
        XCTAssertTrue(input.waitForNonExistence(timeout: 5))
    }

    @MainActor private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.screens.last!.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        RunLoop.current.run(until: Date.now.addingTimeInterval(1.4))
    }

    @MainActor private func weekday() {
        button("calendar").tap()
        button("工作日").tap()
    }

    @MainActor private func railway() {
        weekday()
        choose("origin", "shhcz", "shanghai-railway-station")
        choose("destination", "shcjdx", "shanghai-university-of-finance-and-economics")
        XCTAssertTrue(app.otherElements["entry"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.otherElements["entry"].label.contains("22:20"))
    }

    @MainActor func testRailway() {
        start()
        capture("05-lines")
        railway()
        capture("railway-latest")
        let choices = app.scrollViews["routeChoices"]
        XCTAssertTrue(choices.waitForExistence(timeout: 5))
        let via = choices.buttons.matching(NSPredicate(format: "label CONTAINS '大连路' AND label CONTAINS '22:18'")).firstMatch
        for _ in 0..<5 where !via.isHittable { choices.swipeLeft() }
        XCTAssertTrue(via.isHittable)
        via.tap()
        capture("02-cutoff")
        XCTAssertTrue(app.otherElements["entry"].label.contains("22:18"))
        button("transfer.0").tap()
        capture("transfer-focus")
    }

    @MainActor func testMeetup() {
        start()
        weekday()
        button("mode.双人约见").tap()
        choose("field.A 工位", "zkl", "zhongke-road")
        choose("field.A 住家", "shcjdx", "shanghai-university-of-finance-and-economics")
        choose("field.B 工位", "jas", "jing-an-temple")
        choose("field.B 住家", "jsl", "jiangsu-road")
        XCTAssertTrue(button("meet.cn-shanghai-west-nanjing-road").isSelected)
        if app.buttons["participant.A"].exists {
            let a = button("participant.A").label, b = button("participant.B").label
            XCTAssertTrue(a.contains("中科路") && a.contains("上海财经大学"))
            XCTAssertTrue(b.contains("静安寺") && b.contains("江苏路"))
        }
        capture("03-balanced")
        button("allCandidates").tap()
        let filter = app.textFields["filterCandidates"]
        XCTAssertTrue(filter.waitForExistence(timeout: 4))
        filter.tap()
        filter.typeText("cyl")
        let option = button("candidate.cn-shanghai-changyi-road")
        XCTAssertTrue(option.label.contains("昌邑路"))
        XCTAssertTrue(option.label.contains("22:46"))
        option.tap()
        XCTAssertTrue(button("meet.cn-shanghai-changyi-road").isSelected)
        capture("03-meetup")
    }

    @MainActor func testStation() {
        start()
        choose("lookup", "dftyzx", "oriental-sports-center")
        let edge = "walk.11.6.cross_platform"
        XCTAssertTrue(button(edge).label.contains("1分"))
        capture("04-station")
        button(edge).tap()
        button("walkPlus").tap()
        XCTAssertTrue(button(edge).label.contains("1.5分"))
        button("restoreWalk").tap()
        XCTAssertTrue(button(edge).label.contains("1分"))
    }
}
