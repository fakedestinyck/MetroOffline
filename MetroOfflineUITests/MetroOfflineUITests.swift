import XCTest

nonisolated final class MetroOfflineUITests: XCTestCase {
    @MainActor private var app: XCUIApplication!
    private var pose: String? { ProcessInfo.processInfo.environment["METRO_DUO_POSE"] }

    @MainActor private func turn(_ target: String) {
        print("METRO_POSE " + target)
        RunLoop.current.run(until: Date.now.addingTimeInterval(7))
    }

    @MainActor private func start(posture: String? = nil) {
        continueAfterFailure = false
        print("Host pose", pose ?? "automatic")
        if pose == nil { XCUIDevice.shared.orientation = .portrait }
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["METRO_TEST_POSTURE"] = posture
        app.launchEnvironment["METRO_OFFLINE_AUDIT"] = ProcessInfo.processInfo.environment["METRO_OFFLINE_AUDIT"]
        app.launch()
        XCTAssertTrue(app.buttons["origin"].waitForExistence(timeout: 10))
    }

    @MainActor @discardableResult private func button(_ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let element = app.buttons[id].firstMatch
        XCTAssertTrue(element.exists || element.waitForExistence(timeout: 5), "缺少按钮 \(id)", file: file, line: line)
        return element
    }

    @MainActor private func choose(_ field: String, _ initials: String, _ station: String) {
        button(field).tap()
        let input = app.textFields["stationQuery"]
        XCTAssertTrue(input.exists || input.waitForExistence(timeout: 5))
        input.typeText(initials)
        let result = button("station.cn-shanghai-" + station)
        result.tap()
        XCTAssertTrue(!input.exists || input.waitForNonExistence(timeout: 5))
        // On iPad the separate system keyboard can still be dismissing after the field is gone.
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        }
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
        if !choices.isHittable { app.scrollViews["planner"].swipeUp(velocity: .slow) }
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
        if app.buttons["participant.A"].exists {
            XCTAssertTrue(button("guide.A").label.contains("18号线"))
            XCTAssertTrue(button("guide.B").label.contains("陆家嘴"))
            button("guide.B").tap()
            app.scrollViews["planner"].swipeUp(velocity: .slow)
            capture("meetup-return")
            app.scrollViews["planner"].swipeDown(velocity: .slow)
        }
        button("goal.双方最公平").tap()
        XCTAssertTrue(button("goal.双方最公平").isSelected)
        XCTAssertTrue(button("meet.cn-shanghai-west-nanjing-road").isSelected)
    }

    @MainActor func testConfidence() {
        start()
        capture("05-badges")
        weekday()
        choose("origin", "zkl", "zhongke-road")
        choose("destination", "shcjdx", "shanghai-university-of-finance-and-economics")
        let entry = app.otherElements["entry"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertTrue(entry.label.contains("22:30"))
        XCTAssertTrue(app.staticTexts["精确时刻"].firstMatch.exists)
        capture("05-exact")
        choose("origin", "huizhenlu", "huizhen-road")
        XCTAssertTrue(app.staticTexts["数据不足 · 无法确认"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertFalse(entry.exists)
        capture("05-insufficient")
    }

    @MainActor func testReadableText() throws {
        start()
        capture("accessible-start")
        let checks: XCUIAccessibilityAuditType = [.textClipped, .sufficientElementDescription, .trait]
        try app.performAccessibilityAudit(for: checks)
        railway()
        capture("accessible-entry")
        let panel = app.scrollViews["planner"]
        let deadline = app.otherElements["entry"].frame
        XCTAssertLessThanOrEqual(deadline.maxY, panel.frame.maxY)
        let alternative = app.buttons["compare"].exists ? "compare" : "route.0"
        for id in ["origin", "destination", "settings", alternative] {
            let frame = button(id).frame
            XCTAssertGreaterThanOrEqual(frame.minX, app.frame.minX, id)
            XCTAssertLessThanOrEqual(frame.maxX, app.frame.maxX, id)
        }
        try app.performAccessibilityAudit(for: checks)
        for (id, name) in [(alternative, "comparison"), ("transfer.0", "transfer")] {
            reveal(button(id), in: panel)
            capture("accessible-" + name)
            try app.performAccessibilityAudit(for: checks)
            let routes = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "比较 ")).firstMatch
            if id == alternative && !app.scrollViews["routeChoices"].exists {
                XCTAssertTrue(routes.exists)
                reveal(routes, in: panel)
                routes.tap()
                reveal(button("route.0"), in: panel)
                capture("accessible-choices")
                try app.performAccessibilityAudit(for: checks)
                reveal(routes, in: panel)
                XCTAssertTrue(button("route.0").isHittable)
                routes.tap()
                capture("list-collapsed")
                XCTAssertTrue(app.buttons["route.0"].waitForNonExistence(timeout: 3))
            }
        }
    }

    @MainActor private func reveal(_ target: XCUIElement, in panel: XCUIElement) {
        let area = panel.frame
        let bottom = panel.coordinate(withNormalizedOffset: CGVector(dx: 0.42, dy: 0.76))
        for _ in 0..<10 {
            let distance = target.frame.midY - area.midY
            if distance < area.height*0.23 { break }
            let offset = min(distance+10, area.height*0.61)
            bottom.press(forDuration: 0.12, thenDragTo: bottom.withOffset(CGVector(dx: 0, dy: -offset)),
                         withVelocity: .slow, thenHoldForDuration: 0.55)
        }
        XCTAssertTrue(target.isHittable, target.identifier)
    }

    @MainActor func testRotateStation() {
        start()
        let previous = XCUIDevice.shared.orientation
        defer {
            if pose == nil && previous != .unknown { XCUIDevice.shared.orientation = previous }
        }
        choose("lookup", "dftyzx", "oriental-sports-center")
        let walk = "walk.11.6.cross_platform"
        XCTAssertTrue(button(walk).label.contains("1分"))
        capture("station-before-turn")
        let map = app.otherElements["transitMap"]
        let initial = map.frame
        if pose != nil { turn("tabletop") }
        else { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(button(walk).label.contains("1分"))
        capture("station-portrait")
        let vertical = map.frame
        if pose != nil { turn("book") }
        else { XCUIDevice.shared.orientation = .landscapeLeft }
        XCTAssertTrue(button(walk).label.contains("1分"))
        capture("station-landscape")
        let horizontal = map.frame
        print("Posture frames \(initial) / \(vertical) / \(horizontal)")
        XCTAssertNotEqual(vertical.size, horizontal.size)
        if pose != nil {
            XCTAssertGreaterThan(vertical.width, vertical.height)
            XCTAssertLessThan(horizontal.width, horizontal.height)
            XCTAssertGreaterThan(app.scrollViews["inspector"].frame.minX-horizontal.maxX, 27)
        }
    }

    @MainActor func testOuter() {
        start()
        railway()
        capture("outer-latest")
        let comparison = app.buttons["compare"].exists ? button("compare") : button("route.3")
        print("Outer comparison \(comparison.label), \(comparison.frame)")
        XCTAssertTrue(comparison.isHittable)
        comparison.tap()
        capture("01-outer")
        XCTAssertTrue(app.otherElements["entry"].label.contains("21:47"))
    }

    @MainActor func testPortraitStation() {
        start(posture: pose == nil ? "tabletop" : nil)
        capture("portrait-home")
        choose("lookup", "dftyzx", "oriental-sports-center")
        let map = app.otherElements["transitMap"]
        let panel = app.scrollViews["inspector"]
        capture("04-tabletop")
        print("Native portrait frames \(map.frame) / \(panel.frame)")
        XCTAssertLessThan(map.frame.maxY, panel.frame.minY)
    }

    @MainActor func testSheetAndZoom() {
        start(posture: pose == nil ? "compact" : nil)
        let map = app.otherElements["transitMap"]
        let handle = app.otherElements["sheetGrip"]
        let initial = map.frame.height
        // XCTest can report idle while the 0.36 s settling spring is still moving.
        handle.swipeDown(velocity: .fast)
        RunLoop.current.run(until: .now.addingTimeInterval(0.6))
        let collapsed = map.frame.height
        XCTAssertGreaterThan(collapsed, initial)
        let before = map.value as? String
        map.pinch(withScale: 2.1, velocity: 2)
        let pinch = map.value as? String
        XCTAssertNotEqual(pinch, before)
        map.doubleTap()
        XCTAssertNotEqual(map.value as? String, pinch)
        map.swipeLeft(velocity: .slow)
        capture("zoom-pan")
        button("fitMap").tap()
        XCTAssertEqual(map.value as? String, before)
        let grip = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let upper = map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08))
        grip.press(forDuration: 0.1, thenDragTo: upper, withVelocity: .fast, thenHoldForDuration: 0.3)
        RunLoop.current.run(until: .now.addingTimeInterval(0.6))
        capture("sheet-expanded")
        print("Map height (mid / low / high) \(initial) / \(collapsed) / \(map.frame.height)")
        XCTAssertLessThan(map.frame.height, initial)
    }

    @MainActor func testMapStationAndLine() {
        start()
        railway()
        button("transfer.0").tap()
        let map = app.otherElements["transitMap"]
        XCTAssertEqual((map.value as? String)?.filter(\.isNumber), "5200")
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.otherElements["detail.hzl"].waitForExistence(timeout: 5))
        button("favorite").tap()
        XCTAssertEqual(button("favorite").label, "取消收藏")
        button("favorite").tap()
        button("line.12").tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'lineStop.'")).firstMatch
            .waitForExistence(timeout: 4))
        capture("line-detail")
        button("back").tap()
        button("setOrigin").tap()
        XCTAssertTrue(button("origin").label.contains("汉中路"))
    }

    @MainActor func testOrdinaryRoute() {
        start()
        weekday()
        button("mode.普通路线").tap()
        button("指定出发").tap()
        button("hour.出发").tap()
        button("12 时").tap()
        choose("origin", "jingansi", "jing-an-temple")
        choose("destination", "jsl", "jiangsu-road")
        let entry = app.otherElements["entry"]
        XCTAssertTrue(entry.waitForExistence(timeout: 4))
        XCTAssertTrue(entry.label.contains("12:"))
        button("routeGoal").tap()
        button("最少换乘").tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 4))
        capture("ordinary-departure")
        button("指定到达").tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 4))
        capture("ordinary-arrival")
    }

    @MainActor func testNearby() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["METRO_LOCATION_CONTROL"] == "1",
                          "Use the isolated simulator's location fixture.")
        start()
        button("lookup").tap()
        button("nearby").tap()
        let nearest = button("station.cn-shanghai-oriental-sports-center")
        XCTAssertTrue(nearest.label.contains("米"))
        capture("offline-nearby")
        nearest.tap()
        XCTAssertTrue(button("walk.11.6.cross_platform").exists)
    }

    @MainActor func testHomeward() {
        start()
        button("settings").tap()
        choose("set.我的工位", "jas", "jing-an-temple")
        choose("set.我的住家", "jsl", "jiangsu-road")
        button("back").tap()
        start()
        weekday()
        button("homeward").tap()
        let entry = app.otherElements["entry"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertTrue(entry.label.contains("23:29"))
        capture("homeward")
        for (initials, station, action) in [("jas", "jing-an-temple", "移除工位"), ("jsl", "jiangsu-road", "移除住家")] {
            choose("explore", initials, station)
            button("roleMenu").tap()
            button(action).tap()
            button("back").tap()
        }
    }

    @MainActor func testScrollRestoration() throws {
        try XCTSkipUnless(pose == "outer", "Requires an iPhone Duo with the hinge driver.")
        start()
        railway()
        let panel = app.scrollViews["planner"]
        let entry = app.otherElements["entry"]
        let initial = entry.frame.minY
        let start = panel.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.55))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -84)),
                    withVelocity: .slow, thenHoldForDuration: 0.6)
        let scrolled = entry.frame.minY
        XCTAssertLessThan(scrolled, initial - 35)
        capture("scroll-start")
        turn("expanded")
        XCTAssertTrue(entry.label.contains("22:20"))
        turn("outer")
        capture("scroll-return")
        print("Scroll position \(initial) → \(scrolled) → \(entry.frame.minY)")
        XCTAssertEqual(entry.frame.minY, scrolled, accuracy: 2)
    }

    @MainActor func testResizeWindow() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Use a windowed iPad simulator.")
        start()
        railway()
        let map = app.otherElements["transitMap"]
        map.doubleTap()
        let zoom = map.value as? String
        let window = app.windows.firstMatch
        let full = window.frame
        capture("pad-wide")
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.993))
        let target = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.74))
        corner.press(forDuration: 0.2, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.3)
        capture("pad-narrow")
        let small = window.frame
        print("iPad window \(full) → \(small)")
        XCTAssertLessThan(small.width, full.width * 0.8)
        XCTAssertTrue(app.otherElements["entry"].label.contains("22:20"))
        XCTAssertEqual(map.value as? String, zoom)
        let grip = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
            .withOffset(CGVector(dx: -7, dy: -7))
        let restore = grip.withOffset(CGVector(dx: full.maxX-small.maxX, dy: full.maxY-small.maxY))
        grip.press(forDuration: 0.2, thenDragTo: restore, withVelocity: .slow, thenHoldForDuration: 0.3)
        capture("pad-restored")
        XCTAssertGreaterThan(window.frame.width, small.width)
        XCTAssertEqual(map.value as? String, zoom)
        XCTAssertTrue(app.otherElements["entry"].label.contains("22:20"))
    }

    @MainActor func testFoldContinuity() {
        start()
        railway()
        let map = app.otherElements["transitMap"]
        if app.buttons["compare"].exists { button("compare").tap() }
        else { button("route.3").tap() }
        XCTAssertTrue(app.otherElements["entry"].label.contains("21:47"))
        map.doubleTap()
        let zoom = map.value as? String
        let before = map.frame
        capture("continuity-start")
        if pose != nil {
            turn("expanded")
            let opened = map.frame
            XCTAssertNotEqual(opened.size, before.size)
            XCTAssertEqual(map.value as? String, zoom)
            XCTAssertTrue(app.otherElements["entry"].label.contains("21:47"))
            capture("continuity-open")
            turn("book")
            XCTAssertLessThan(map.frame.width, opened.width)
            XCTAssertEqual(map.value as? String, zoom)
            XCTAssertTrue(app.otherElements["entry"].label.contains("21:47"))
            capture("continuity-book")
        }
        button("destination").tap()
        let input = app.textFields["stationQuery"]
        XCTAssertTrue(input.waitForExistence(timeout: 4))
        input.typeText("shang")
        if pose != nil { turn("outer") }
        XCTAssertEqual(input.value as? String, "shang")
        capture("continuity-draft")
        button("cancelSearch").tap()
        XCTAssertEqual(map.value as? String, zoom)
        XCTAssertTrue(app.otherElements["entry"].label.contains("21:47"))
        capture("continuity-restored")
    }

    @MainActor func testStation() {
        start()
        choose("lookup", "dftyzx", "oriental-sports-center")
        let edge = "walk.11.6.cross_platform"
        XCTAssertTrue(button(edge).label.contains("1分"))
        capture("04-station")
        let panel = app.scrollViews["inspector"]
        reveal(button(edge), in: panel)
        button(edge).tap()
        let plus = button("walkPlus")
        reveal(plus, in: panel)
        capture("walk-editor")
        plus.tap()
        capture("walk-modified")
        let revised = button(edge).label
        XCTAssertTrue(revised.contains("1.5分"), revised)
        button("restoreWalk").tap()
        XCTAssertTrue(button(edge).label.contains("1分"))
    }

    @MainActor func testUpdateOffline() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["METRO_UPDATE_CONTROL"] == "1",
                          "Run separately with simulator_checks.py in Debug.")
        start()
        button("settings").tap()
        let mirror = app.textFields["mirrorURL"]
        mirror.tap()
        let address = "https://metro.invalid"
        mirror.typeText(address + "\n")
        button("checkUpdate").tap()
        let status = app.staticTexts["updateStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 4))
        XCTAssertTrue(status.label.contains("当前离线"))
        XCTAssertTrue(status.isHittable)
        XCTAssertTrue(app.scrollViews["inspector"].frame.contains(status.frame))
        XCTAssertTrue(button("checkUpdate").isHittable && button("importPack").isHittable)
        capture("offline-update")
        mirror.tap()
        mirror.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: address.count) + "\n")
        button("back").tap()
        railway()
    }
}
