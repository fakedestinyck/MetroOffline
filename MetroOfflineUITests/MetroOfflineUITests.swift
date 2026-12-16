import XCTest

nonisolated final class MetroOfflineUITests: XCTestCase {
    @MainActor private var app: XCUIApplication!
    private var pose: String? { ProcessInfo.processInfo.environment["METRO_DUO_POSE"] }

    @MainActor private func turn(_ target: String) {
        print("METRO_POSE " + target)
        RunLoop.current.run(until: Date.now.addingTimeInterval(7))
    }

    @MainActor private func start(posture: String? = nil, date: String? = nil) {
        continueAfterFailure = false
        print("Host pose", pose ?? "automatic")
        if pose == nil { XCUIDevice.shared.orientation = .portrait }
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["METRO_TEST_POSTURE"] = posture
        app.launchEnvironment["METRO_TEST_DATE"] = date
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
        // Browsing focuses the query on entry. Re-tapping it opens the system edit menu.
        if field != "lookup" && field != "explore" { input.tap() }
        input.typeText(initials)
        let result = button("station.cn-shanghai-" + station)
        if !result.wait(for: \.isHittable, toEqual: true, timeout: 4) {
            capture("blocked-result")
            XCTFail("结果未进入可点区域 " + station)
        }
        if pose == "tabletop" && field == "lookup" {
            capture("tabletop-search")
            XCTAssertLessThanOrEqual(result.frame.maxY, app.keyboards.firstMatch.frame.minY)
        }
        result.tap()
        XCTAssertTrue(!input.exists || input.waitForNonExistence(timeout: 5))
        // On iPad the separate system keyboard can still be dismissing after the field is gone.
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        }
    }

    @MainActor private func findRow(_ id: String, in panel: String) -> XCUIElement {
        let list = app.scrollViews[panel]
        let row = app.buttons[id].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        let bounds = list.frame
        for _ in 0..<20 {
            let distance = row.exists ? row.frame.midY - bounds.midY : bounds.height
            if abs(distance) < bounds.height * 0.44 && row.isHittable { return row }
            let offset = min(abs(distance), bounds.height * 0.68)
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.42, dy: distance > 0 ? 0.84 : 0.16))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance > 0 ? -offset : offset)),
                        withVelocity: .fast, thenHoldForDuration: 0.35)
        }
        XCTFail("未找到可点按的 \(id)")
        return row
    }

    @MainActor private func tapSouthShaanxiRoad() {
        // The station is just below the center of the Shanghai overview, at any zoom.
        let map = app.otherElements["transitMap"]
        let zoom = Double((map.value as! String).filter(\.isNumber))!
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: -0.00119 * zoom, dy: 0.00621 * zoom)).tap()
    }

    @MainActor func testMeetupLinePicker() {
        start()
        button("mode.双人约见").tap()
        button("field.A 工位").tap()
        XCTAssertTrue(app.descendants(matching: .any)["pickerTarget"].label.contains("A 工位"))
        XCTAssertTrue(app.staticTexts["按线路选站"].exists)
        XCTAssertTrue(button("hub.cn-shanghai-longyang-road").isHittable)
        capture("picker-empty")
        findRow("searchLine.13", in: "searchResults").tap()
        XCTAssertTrue(app.descendants(matching: .any)["pickerTarget"].label.contains("A 工位"))
        capture("picker-line")
        let station = findRow("lineStop.zkl", in: "inspector")
        capture("picker-zhongke")
        station.tap()
        capture("picker-line-result")
        XCTAssertTrue(button("field.A 工位").label.contains("中科路"))
        XCTAssertTrue(button("mode.双人约见").isSelected)
        XCTAssertFalse(app.textFields["stationQuery"].exists)
    }

    @MainActor func testMeetupMapPicker() {
        start()
        button("mode.双人约见").tap()
        button("field.B 工位").tap()
        tapSouthShaanxiRoad()
        XCTAssertTrue(button("field.B 工位").label.contains("陕西南路"))
        XCTAssertTrue(button("mode.双人约见").isSelected)
        capture("picker-map-result")
    }

    @MainActor func testLineMapSelection() {
        start()
        button("origin").tap()
        button("searchLine.13").tap()
        button("lineStop.jyl").tap()
        XCTAssertTrue(button("origin").label.contains("金运路"))
        button("destination").tap()
        button("searchLine.13").tap()
        let map = app.otherElements["transitMap"]
        XCTAssertTrue(map.label.contains("13号线"))
        // Project Madang Road relative to the fitted line, allowing for the map controls.
        let zoom = Double((map.value as! String).filter(\.isNumber))!
        let inset = (map.frame.width - 0.5142 * zoom) / 2
        let shift = map.frame.height >= 206 ? min(16, max(0, 57 - inset)) : 0
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: -0.0096 * zoom - shift, dy: 12 + 0.0003 * zoom)).tap()
        XCTAssertTrue(button("destination").label.contains("马当路"))
        XCTAssertTrue(button("origin").label.contains("金运路"))
        XCTAssertFalse(app.scrollViews["inspector"].exists)
    }

    @MainActor func testWeekendCrossCity() {
        start()
        button("calendar").tap()
        button("节假日").tap()
        choose("origin", "hangzhonglu", "hangzhong-road")
        choose("destination", "dsh", "dishui-lake")
        let entry = app.otherElements["entry"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertTrue(entry.label.contains("20:58"))
        capture("weekend-hangzhong")
        button("calendar").tap()
        button("周六延时").tap()
        choose("origin", "xicen", "xicen")
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertTrue(entry.label.contains("20:09"))
        capture("saturday-xicen")
    }

    @MainActor func testMeetupStationAssignment() {
        start()
        button("mode.双人约见").tap()
        tapSouthShaanxiRoad()
        XCTAssertTrue(app.otherElements["detail.sxnl"].waitForExistence(timeout: 5))
        XCTAssertTrue(button("assign.A 工位").isHittable)
        XCTAssertFalse(app.buttons["setOrigin"].exists)
        capture("meetup-detail")
        button("meetupAssignment").tap()
        for field in ["A 工位", "A 住家", "B 工位", "B 住家"] {
            XCTAssertTrue(button("设为 " + field).exists)
        }
        button("设为 B 住家").tap()
        XCTAssertTrue(button("field.B 住家").label.contains("陕西南路"))
        XCTAssertTrue(button("mode.双人约见").isSelected)
        capture("meetup-assigned")
    }

    @MainActor func testNestedPickerDetails() {
        start()
        button("mode.双人约见").tap()
        button("editDinner").tap()
        button("field.A 住家").tap()
        findRow("searchLine.13", in: "searchResults").tap()
        button("stationInfo.cn-shanghai-jinyun-road").tap()
        let assign = button("assign.A 住家")
        XCTAssertEqual(assign.label, "填入「A 住家」")
        XCTAssertTrue(assign.isHittable)
        XCTAssertFalse(app.buttons["meetupAssignment"].exists)
        capture("picker-detail")
        assign.tap()
        XCTAssertTrue(button("field.A 住家").label.contains("金运路"))
        XCTAssertTrue(app.staticTexts["约见安排"].exists)
        button("back").tap()
        XCTAssertTrue(button("mode.双人约见").isSelected)
        choose("explore", "jas", "jing-an-temple")
        button("assign.A 工位").tap()
        XCTAssertTrue(button("field.A 工位").label.contains("静安寺"))
        XCTAssertTrue(button("field.A 住家").label.contains("金运路"))
        XCTAssertTrue(button("mode.双人约见").isSelected)
    }

    @MainActor func testHomeAndSettingsPickers() {
        start()
        button("homeward").tap()
        XCTAssertTrue(app.descendants(matching: .any)["pickerTarget"].label.contains("回家车站"))
        let hubs = app.scrollViews["transferHubs"]
        let temple = app.buttons["hub.cn-shanghai-jing-an-temple"]
        for _ in 0..<8 {
            if temple.exists && temple.isHittable { break }
            hubs.swipeLeft(velocity: .fast)
        }
        XCTAssertTrue(temple.isHittable)
        XCTAssertLessThanOrEqual(temple.frame.maxX, hubs.frame.maxX + 1)
        capture("picker-hubs")
        temple.tap()
        XCTAssertTrue(app.descendants(matching: .any)["pickerTarget"].label.contains("起点"))
        button("cancelSearch").tap()
        XCTAssertTrue(button("destination").label.contains("静安寺"))
        button("settings").tap()
        button("set.我的工位").tap()
        XCTAssertTrue(button("station.cn-shanghai-jing-an-temple").exists)
        findRow("searchLine.13", in: "searchResults").tap()
        button("lineStop.jyl").tap()
        XCTAssertTrue(button("set.我的工位").label.contains("金运路"))
        button("set.我的住家").tap()
        findRow("searchLine.13", in: "searchResults").tap()
        button("stationInfo.cn-shanghai-west-jinshajiang-road").tap()
        button("assign.我的住家").tap()
        XCTAssertTrue(button("set.我的住家").label.contains("金沙江西路"))
        button("back").tap()
        for (key, name, action) in [("jyl", "jinyun-road", "移除工位"), ("jsjxl", "west-jinshajiang-road", "移除住家")] {
            choose("explore", key, name)
            button("roleMenu").tap()
            button(action).tap()
            button("back").tap()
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
        planDinner()
        if app.buttons["participant.A"].exists { checkParticipants() }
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
        if pose == "portrait" {
            let panel = app.scrollViews["planner"]
            let map = app.otherElements["transitMap"]
            XCTAssertGreaterThan(map.frame.width, 640)
            XCTAssertTrue(app.otherElements["sheetGrip"].exists)
            XCTAssertLessThanOrEqual(button("goal.最少换乘").frame.maxX, app.scrollViews["goals"].frame.maxX)
            XCTAssertEqual(button("guide.A").frame.minY, button("guide.B").frame.minY, accuracy: 1)
            turn("expanded")
            checkParticipants()
            XCTAssertLessThanOrEqual(map.frame.maxX, panel.frame.minX)
            XCTAssertTrue(button("meet.cn-shanghai-changyi-road").isSelected)
            capture("meetup-landscape")
            turn("portrait")
            XCTAssertTrue(button("meet.cn-shanghai-changyi-road").isSelected)
            app.otherElements["sheetGrip"].swipeUp(velocity: .fast)
            XCTAssertTrue(button("guide.A").wait(for: \.isHittable, toEqual: true, timeout: 4))
            XCTAssertTrue(button("guide.B").isHittable)
            capture("meetup-guides")
        }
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

    @MainActor private func checkParticipants() {
        let a = button("participant.A").label, b = button("participant.B").label
        XCTAssertTrue(a.contains("中科路") && a.contains("上海财经大学"))
        XCTAssertTrue(b.contains("静安寺") && b.contains("江苏路"))
    }

    @MainActor private func planDinner() {
        button("mode.双人约见").tap()
        choose("field.A 工位", "zkl", "zhongke-road")
        choose("field.A 住家", "shcjdx", "shanghai-university-of-finance-and-economics")
        choose("field.B 工位", "jas", "jing-an-temple")
        choose("field.B 住家", "jsl", "jiangsu-road")
        XCTAssertTrue(button("meet.cn-shanghai-west-nanjing-road").isSelected)
    }

    #if DEBUG
    @MainActor func testAdvisory() {
        let day = "2026-09-23T10:00:00Z"
        start(date: day)
        choose("origin", "zkl", "zhongke-road")
        choose("destination", "shcjdx", "shanghai-university-of-finance-and-economics")
        let entry = app.otherElements["entry"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertTrue(entry.label.contains("22:30"))
        let bar = app.buttons["routeAdvisory"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        XCTAssertTrue(bar.label.contains("开延时加班车"))
        capture("route-alert")
        bar.tap()
        let summary = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '第48届世界技能'")).firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 3))
        XCTAssertTrue(app.links["官网原文"].firstMatch.isHittable)
        capture("route-alert-detail")
        weekday()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 4))
        XCTAssertTrue(entry.waitForExistence(timeout: 4))
        XCTAssertTrue(entry.label.contains("22:30"))
        start(date: day)
        planDinner()
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        capture("meetup-alert")
    }

    @MainActor func testNoticeArchive() {
        start()
        button("settings").tap()
        let panel = app.scrollViews["inspector"]
        let archive = button("notices")
        reveal(archive, in: panel)
        archive.tap()
        let fares = app.buttons.matching(NSPredicate(format: "label CONTAINS '票价机制'")).firstMatch
        XCTAssertTrue(fares.waitForExistence(timeout: 4))
        reveal(fares, in: panel)
        fares.tap()
        let source = app.links["官网原文"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 3))
        reveal(source, in: panel)
        capture("notices")
    }
    #endif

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
        for target in ["portrait", "expanded", "book", "tabletop", "portrait", "outer"] {
            turn(target)
            XCTAssertTrue(entry.label.contains("22:20"))
        }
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
            turn("portrait")
            let grip = app.otherElements["sheetGrip"]
            XCTAssertGreaterThan(map.frame.width, before.width)
            XCTAssertEqual(map.frame.maxY, grip.frame.minY, accuracy: 1)
            XCTAssertEqual(map.value as? String, zoom)
            XCTAssertTrue(app.otherElements["entry"].label.contains("21:47"))
            XCTAssertTrue(button("route.3").isSelected)
            capture("continuity-portrait")
            turn("expanded")
            let opened = map.frame
            XCTAssertNotEqual(opened.size, before.size)
            XCTAssertFalse(grip.exists)
            XCTAssertLessThanOrEqual(opened.maxX, app.scrollViews["planner"].frame.minX)
            XCTAssertEqual(map.value as? String, zoom)
            XCTAssertTrue(app.otherElements["entry"].label.contains("21:47"))
            capture("continuity-open")
            turn("book")
            XCTAssertLessThan(map.frame.width, opened.width)
            XCTAssertEqual(map.value as? String, zoom)
            XCTAssertTrue(app.otherElements["entry"].label.contains("21:47"))
            capture("continuity-book")
            turn("tabletop")
            XCTAssertGreaterThan(app.scrollViews["planner"].frame.minY - map.frame.maxY, 27)
            XCTAssertEqual(map.value as? String, zoom)
            XCTAssertTrue(button("route.3").isSelected)
            capture("continuity-tabletop")
        }
        button("destination").tap()
        let input = app.textFields["stationQuery"]
        XCTAssertTrue(input.waitForExistence(timeout: 4))
        input.tap()
        input.typeText("shang")
        if pose != nil {
            for target in ["book", "expanded", "portrait", "outer"] {
                turn(target)
                XCTAssertEqual(input.value as? String, "shang")
                XCTAssertEqual(map.value as? String, zoom)
            }
        }
        XCTAssertEqual(input.value as? String, "shang")
        capture("continuity-draft")
        button("cancelSearch").tap()
        XCTAssertTrue(button("origin").label.contains("上海火车站"))
        XCTAssertTrue(button("destination").label.contains("上海财经大学"))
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
        let mirror = app.descendants(matching: .any)["mirrorURL"].firstMatch
        let end = mirror.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.85))
        end.tap()
        if let previous = mirror.value as? String, previous.hasPrefix("https://") {
            mirror.typeKey(.downArrow, modifierFlags: .command)
            mirror.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count))
        }
        let address = "https://metro.invalid\nhttps://backup.invalid"
        mirror.typeText(address)
        button("finishMirrors").tap()
        start()
        button("settings").tap()
        XCTAssertEqual(mirror.value as? String, address)
        let check = button("checkUpdate")
        reveal(check, in: app.scrollViews["inspector"])
        capture("mirrors")
        check.tap()
        let status = app.staticTexts["updateStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 4))
        XCTAssertTrue(status.label.contains("当前离线"))
        XCTAssertTrue(status.isHittable)
        XCTAssertTrue(app.scrollViews["inspector"].frame.contains(status.frame))
        XCTAssertTrue(button("checkUpdate").isHittable && button("importPack").isHittable)
        capture("offline-update")
        end.tap()
        mirror.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: address.count))
        button("finishMirrors").tap()
        XCTAssertFalse(button("checkUpdate").isEnabled)
        start()
        button("settings").tap()
        XCTAssertFalse(button("checkUpdate").isEnabled)
        button("back").tap()
        railway()
    }
}
