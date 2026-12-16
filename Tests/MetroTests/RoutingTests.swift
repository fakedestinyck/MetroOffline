import Foundation
import MetroCore
@testable import MetroRouting
import Testing

func testRouter(_ day: DayType = .weekday, options: TravelPreferences = TravelPreferences(),
                notices: [ServiceNotice] = []) throws -> MetroRouter {
    MetroRouter(graph: try shanghai.get(), day: ServiceDay(key: "20261215", type: day, time: 64800),
                preferences: options, additionalNotices: notices)
}

extension MetroRouter {
    func plans(_ from: String, _ to: String, _ request: RouteRequest = .lastTrain) throws -> RouteResults {
        routes(from: try graph.id(from), to: try graph.id(to), request: request)
    }
}

extension Journey {
    func corridor(_ g: TransitGraphSnapshot) -> String {
        let chain = rides.map { r in
            let service = g.patterns[r.pattern]
            let station = g.stations[g.stops[r.to].station].name
            return "\(g.lines[service.line].code)·\(service.direction)→\(station)"
        }
        return chain.joined(separator: "/")
    }

    func checkTiming(_ g: TransitGraphSnapshot) {
        #expect(entry + entranceWalk + gate + g.stops[rides[0].from].door == platform)
        #expect(arrival == rides.last?.arrival)
        #expect(arrival > entry)
        #expect(changes.count == rides.count-1)
        for (i, r) in rides.enumerated() {
            let pattern = g.patterns[r.pattern]
            #expect(pattern.calls[r.start].canBoard)
            #expect(r.end <= pattern.finalIndex(boardingAt: r.start))
            #expect(r.arrival == r.boarding.platform + (r.boarding.gap ?? 0) + r.duration)
            if i > 0 {
                let foot = changes[i-1]
                #expect(foot.slack >= 0)
                #expect(rides[i-1].arrival + foot.seconds + foot.slack == r.boarding.platform - g.stops[r.from].door)
            }
        }
        #expect(confidence == (maximumGap == nil ? .exact : .conservativeBound))
    }
}

@Suite struct GoldenRoutes {
    @Test(arguments: [DayType.weekday, .extendedWeekday, .extendedWeekend, .weekend])
    func lastTrain(day: DayType) throws {
        let router = try testRouter(day)
        let graph = router.graph
        for (from, to) in [("上海火车站","上海财经大学"), ("中科路","上海财经大学"), ("静安寺","江苏路")] {
            let result = try router.plans(from, to)
            let best = try #require(result.frontier.first)
            #expect(best.entry == result.all.map(\.entry).max())
            for trip in result.all { trip.checkTiming(graph) }
            let description = result.all.filter { trip in
                trip.entry == best.entry || [["3","18"],["1","18"],["4","12","18"],["1","12","18"]].contains(trip.lineCodes(graph))
            }.map { trip in
                "\(ServiceDay.clock(trip.entry)) \(ServiceDay.clock(trip.platform)) \(trip.corridor(graph)) \(ServiceDay.clock(trip.arrival)) \(trip.confidence!) slack=\(trip.changes.map(\.slack))"
            }.joined(separator: " | ")
            print("\(day) \(from) \(result.frontier.count)/\(result.all.count): \(description)")
            switch from {
            case "上海火车站":
                let options = result.all.map { $0.lineCodes(graph) }
                #expect(options.contains(["3","18"]))
                #expect(options.contains(["1","18"]))
                #expect(options.contains(["1","12","18"]))
                #expect(options.contains(["4","12","18"]))
                let branch = try #require(result.all.first { $0.lineCodes(graph) == ["4","12","18"] })
                #expect(graph.patterns[branch.rides[0].pattern].axis == 1)
                #expect(try graph.id("大连路") == graph.stops[branch.rides[0].to].station)
                #expect(result.laterDepartureGain > 0)
            case "中科路":
                #expect(result.all.contains { $0.lineCodes(graph) == ["13","18"] })
                #expect(best.platform <= 22*3600+35*60)
            default:
                #expect(best.lineCodes(graph) == ["2"])
                #expect(best.rides[0].stops == 1)
                #expect(best.platform == 23*3600 + 35*60)
                #expect(best.confidence == .exact)
            }
        }
    }

    @Test func cutoffInBothDirections() throws {
        let r = try testRouter()
        let g = r.graph
        let terminal = try g.id("宜山路")
        for (start, before, across, axis) in [("上海火车站","上海体育馆","虹桥路",1),
                                               ("中山公园","虹桥路","上海体育馆",-1)] {
            let origin = try g.id(start)
            let direction = g.patterns.filter { $0.kind == .cutoff && $0.axis == axis }
            let branch = try #require(direction.first)
            #expect(!branch.allowThroughRiding)
            #expect(g.stops[branch.calls.last!.stop].station == terminal)
            let full = try #require(g.patterns.first { $0.kind == .loop && $0.axis == axis })
            #expect(full.calls.count == full.loopSpan * 2 + 1)
            let index = try #require(branch.calls.firstIndex { g.stops[$0.stop].station == origin })
            let end = try #require(branch.calls[index].last)
            #expect(end > (full.calls[index].last ?? 0))
            for target in ["宜山路",before] {
                let trips = try r.plans(start, target).all
                #expect(trips.contains { $0.rides.count == 1 && $0.rides[0].pattern == branch.id && $0.platform == end })
            }
            let trips = try r.plans(start, across).all
            #expect(!trips.contains { $0.rides.count == 1 && $0.rides[0].pattern == branch.id })
            #expect(trips.contains { $0.rides.count == 1 && $0.rides[0].pattern == full.id })
        }
    }

    @Test func regularAndBranches() throws {
        let r = try testRouter()
        for goal in RouteGoal.allCases {
            let result = try r.plans("上海火车站", "上海财经大学", .depart(at: 64800, goal: goal))
            let first = try #require(result.frontier.first)
            #expect(first.entry == 64800)
            #expect(first.arrival > 64800)
            if goal == .fewestChanges { #expect(first.transferCount == 1) }
            let arrive = try r.plans("上海火车站","上海财经大学",.arrive(by: 72000))
            #expect(try #require(arrive.frontier.first).arrival <= 72000)
        }
        for (from, to) in [("花桥","嘉定北"), ("航中路","虹桥火车站"), ("奉贤新城","闵行开发区")] {
            let trip = try #require(r.plans(from, to, .depart(at: 64800, goal: .fastest)).frontier.first)
            #expect(!trip.changes.isEmpty)
        }
    }

    @Test func fixedTrips() throws {
        let r = try testRouter()
        let trip = try #require(r.plans("龙阳路","滴水湖",.depart(at: 12*3600+26*60, goal: .earliest)).frontier.first)
        #expect(trip.rides.first?.boarding == .anchored(45000))
        #expect(trip.arrival == 13*3600+4*60)
        let late = try r.plans("虹桥火车站","龙阳路")
        #expect(late.all.contains { $0.rides.count == 1 && $0.rides[0].boarding == .anchored(84600) })
        for station in ["人民广场", "静安寺", "中山公园"] {
            let rows = try r.plans(station,"龙阳路")
            #expect(rows.all.allSatisfy { r.graph.patterns[$0.rides[0].pattern].kind != .limited })
        }
    }

    @Test func walkingAndServiceOptions() throws {
        let r = try testRouter()
        let g = r.graph
        let a = try g.stop("上海火车站","1"), b = try g.stop("上海火车站","3")
        let outside = try #require(r.transfer(from: a, to: b, arriving: 1, departing: 1, lastTrain: true))
        #expect(outside.walk == 600 && outside.gate == 180 && outside.security == 120)
        let uniform = try #require(g.transfers.first { $0.source == .upstreamUniformDefault })
        let edge = try #require(r.transfer(from: uniform.from, to: uniform.to, arriving: 1, departing: 1, lastTrain: true))
        #expect(edge.uncertainty == 60)
        var options = TravelPreferences()
        options.allowOutside = false
        options.includeMaglev = true
        options.includeAirport = true
        options.personalWalks[uniform.key] = 240
        let other = try testRouter(options: options)
        #expect(other.transfer(from: a, to: b, arriving: 1, departing: 1, lastTrain: true) == nil)
        let adjusted = try #require(other.transfer(from: uniform.from, to: uniform.to, arriving: 1, departing: 1, lastTrain: true))
        #expect(adjusted.walk == 240 && adjusted.uncertainty == 0)
        let airport = try r.plans("三林南","中春路")
        #expect(airport.frontier.isEmpty)
        #expect(try other.plans("三林南","中春路").frontier.first?.lineCodes(g) == ["51"])
        let maglev = try other.plans("龙阳路","浦东1号2号航站楼",.depart(at: 64800, goal: .fastest))
        #expect(maglev.frontier.first?.lineCodes(g) == ["42"])
    }

    @Test func skipAndClosure() throws {
        let g = try shanghai.get()
        let stop = try g.stop("中科路","13")
        for action in [ServiceNotice.Action.skip, .closed, .earlyEnd, .uncertain] {
            let notice = ServiceNotice(fromDate: "20261215", toDate: "20261215", line: g.stops[stop].line,
                                       station: g.stops[stop].station, start: 14400, end: 100800,
                                       action: action, summary: "测试调整", source: "test")
            let r = try testRouter(notices: [notice])
            let result = try r.plans("中科路","上海财经大学")
            #expect(result.confidence == .insufficientData)
            #expect(result.issue == .temporaryChange)
            #expect(try !r.plans("学林路","华夏中路").frontier.isEmpty)
        }
    }

    @Test func advisoryNeverBlocksTravel() throws {
        let reference = try testRouter()
        let g = reference.graph
        let line = g.stops[try g.stop("中科路", "13")].line
        func notice(_ action: ServiceNotice.Action, _ code: String, date: String = "20261215",
                    end: Int = 100800) -> ServiceNotice {
            ServiceNotice(fromDate: date, toDate: date, line: line, station: nil, start: 14400, end: end,
                          action: action, summary: "详见附图", source: code, title: "限速运行")
        }
        let warning = notice(.advisory, "update")
        let router = try testRouter(notices: [warning, warning, notice(.info, "news"),
                                             notice(.advisory, "past", date: "20261214"),
                                             notice(.advisory, "morning", end: 46800)])
        for request in [RouteRequest.lastTrain, .depart(at: 64800, goal: .fastest), .arrive(by: 78000)] {
            let normal = try reference.plans("中科路", "上海财经大学", request).all
            let trips = try router.plans("中科路", "上海财经大学", request).all
            #expect(!trips.isEmpty)
            #expect(trips.map(\.rides) == normal.map(\.rides))
            #expect(trips.map(\.entry) == normal.map(\.entry))
            #expect(router.advisories(for: trips).map(\.source) == ["update"])
        }
        let unrelated = try router.plans("静安寺", "江苏路").all
        #expect(router.advisories(for: [try #require(unrelated.first)]).isEmpty)
        let preview = MetroRouter(graph: g, day: ServiceDay(key: "", type: .weekday, time: 0),
                                  additionalNotices: [warning])
        #expect(try preview.advisories(for: router.plans("中科路", "上海财经大学").all).isEmpty)
    }

    @Test func advisoriesIncludeBothPeopleAndReturnLegs() throws {
        let normal = try testRouter()
        let query = try dinner(normal.graph)
        let expected = normal.meetup(query).ranked(by: .balanced)
        let station = try normal.graph.id("昌邑路")
        let item = try #require(expected.first { $0.station == station })
        func notice(_ trip: Journey, _ code: String) throws -> ServiceNotice {
            let ride = try #require(trip.rides.last)
            return ServiceNotice(fromDate: "20261214", toDate: "20261215",
                                 line: normal.graph.patterns[ride.pattern].line, station: nil,
                                 start: ride.boarding.platform, end: ride.arrival, action: .advisory,
                                 summary: "运行调整", source: code)
        }
        let router = try testRouter(notices: [notice(item.a.outbound, "A"), notice(item.b.afterDinner, "B"),
                                             notice(item.a.homeward, "last")])
        let actual = router.meetup(query).ranked(by: .balanced)
        #expect(actual.map(\.station) == expected.map(\.station))
        let same = try #require(actual.first { $0.station == station })
        #expect(same.meet == item.meet && same.deadline == item.deadline)
        #expect(router.advisories(for: same).map(\.source) == ["A", "B", "last"])
    }
}

@Suite(.serialized) struct RoutePerformance {
    @Test func benchmark() throws {
        let router = try testRouter(.extendedWeekday)
        let graph = router.graph
        let pairs = try [("上海火车站","上海财经大学"), ("中科路","上海财经大学"), ("静安寺","江苏路"),
                         ("迪士尼","花桥"), ("虹桥火车站","滴水湖"), ("人民广场","世纪大道")]
            .map { (try graph.id($0.0), try graph.id($0.1)) }
        #if DEBUG
        let rounds = 1
        #else
        let rounds = 25
        #endif
        for request in [RouteRequest.depart(at: 64800, goal: .fastest), .lastTrain] {
            var values: [Double] = []
            for _ in 0..<rounds {
                for (a, b) in pairs {
                    let start = ContinuousClock.now
                    let result = router.routes(from: a, to: b, request: request)
                    values.append(milliseconds(start.duration(to: .now)))
                    #expect(!result.frontier.isEmpty)
                }
            }
            values.sort()
            print("Routing \(request): \(values.count) median \(values[values.count/2]) p95 \(values[values.count*95/100]) max \(values.last!) ms")
            #if !DEBUG
            #expect(values[values.count*95/100] < 5)
            #endif
        }
    }
}

@Suite struct OperationalRules {
    @Test func allCircularPairs() throws {
        let r = try testRouter()
        for p in r.graph.patterns where p.kind == .loop {
            let short = try #require(r.graph.patterns.first { $0.kind == .cutoff && $0.axis == p.axis })
            for i in 0..<p.loopSpan {
                for distance in 1..<p.loopSpan {
                    let j = i + distance
                    var issue: MissingEvidence?
                    let route = try #require(r.backwardRide(p, i: i, j: j, required: 100800, lastTrain: true, issue: &issue))
                    #expect(route.stops < p.loopSpan)
                    if j < short.calls.count {
                        let night = try #require(r.backwardRide(short, i: i, j: j, required: 100800, lastTrain: true, issue: &issue))
                        #expect(night.boarding.platform > route.boarding.platform)
                    } else {
                        #expect(j > short.finalIndex(boardingAt: i))
                    }
                }
            }
        }
    }

    @Test func chooseCorrectTerminus() throws {
        let r = try testRouter()
        for (from, to, wrong) in [("江苏路","花桥","嘉定北"),("同济大学","虹桥火车站","航中路"),
                                  ("人民广场","唐镇","广兰路")] {
            let result = try r.plans(from, to, .depart(at: 64800, goal: .fewestChanges))
            let ride = try #require(result.frontier.first?.rides.first)
            let advice = r.advice(for: ride)
            #expect(advice.avoid.contains(wrong), "\(from)→\(to) · \(r.graph.patterns[ride.pattern].direction) · \(advice)")
            #expect(!advice.allowed.contains(wrong))
        }
        let late = try r.plans("上海火车站","大连路")
        let trip = try #require(late.all.first { $0.lineCodes(r.graph) == ["4"] })
        #expect(trip.platform == 22*3600+55*60)
        #expect(r.graph.patterns[trip.rides[0].pattern].kind == .cutoff)
        #expect(trip.arrival == 23*3600+6*60)
    }

    @Test func extensionAndDeadline() throws {
        let friday = try testRouter(.extendedWeekday)
        let normal = try testRouter()
        let late = try #require(friday.plans("上海火车站","呼兰路").frontier.first)
        let plain = try #require(normal.plans("上海火车站","呼兰路").frontier.first)
        #expect(late.platform == 24*3600+36*60)
        #expect(plain.platform == 23*3600+8*60)
        let linked = try #require(friday.plans("上海火车站","上海财经大学").all.first { $0.lineCodes(friday.graph) == ["1","18"] })
        #expect(linked.rides[1].boarding == .anchored(22*3600+19*60))
        #expect(linked.entry < plain.entry)
        let closed = try normal.plans("中科路", "莲溪路", .depart(at: 22*3600+30*60+1, goal: .earliest))
        #expect(!closed.all.contains { $0.lineCodes(normal.graph) == ["13"] })
    }

    @Test(arguments: [DayType.weekend, .extendedWeekend])
    func weekendAcrossShanghai(_ day: DayType) throws {
        let router = try testRouter(day)
        for (from, line, transfer, last, entry) in [("航中路", "10", "罗山路", 81540, 75480),
                                                    ("西岑", "17", "龙阳路", 81000, 72584)] {
            let result = try router.plans(from, "滴水湖")
            let trip = try #require(result.frontier.first, "\(from) · \(String(describing: result.issue))")
            trip.checkTiming(router.graph)
            #expect(trip.confidence == .conservativeBound)
            #expect(trip.lineCodes(router.graph).first == line)
            #expect(trip.lineCodes(router.graph).last == "16")
            #expect(trip.rides.first?.boarding.gap == 840)
            #expect(trip.entry == entry)
            #expect(try trip.rides.last?.from == router.graph.stop(transfer, "16"))
            #expect(trip.rides.last?.boarding == .anchored(last))
            print("Weekend \(day) \(from) entry=\(trip.entry) board=\(trip.platform) \(trip.corridor(router.graph))")
        }
        let unverified = try router.plans("汇臻路", "上海财经大学")
        #expect(unverified.confidence == .insufficientData)
        #expect(unverified.issue == .missingHeadway)
        #expect(unverified.all.isEmpty)
    }

    @Test(arguments: [DayType.extendedWeekday, .extendedWeekend])
    func extendedBoundary(_ day: DayType) throws {
        let router = try testRouter(day)
        let graph = router.graph
        for (code, start, gap) in [("1", 81000, 900), ("8", 81000, 900), ("9", 82500, 1080),
                                   ("10", 81000, 900), ("13", 81000, 1200)] {
            let line = try #require(graph.lines.first { $0.code == code })
            let h = router.intervals[line.id]
            for offset in [0, 60, gap - 1, gap] {
                #expect(h.upper(at: start + offset, extended: true) == gap, "Line \(code) +\(offset)")
            }
        }
        let ten = try #require(graph.lines.first { $0.code == "10" })
        #expect(router.intervals[ten.id].upper(at: 81060, extended: false) == 840)
        for code in ["7", "9"] {
            let p = try #require(graph.patterns.first { $0.kind == .extended && graph.lines[$0.line].code == code && $0.axis == 1 })
            let limit = code == "9" ? 83340 : 84600
            let run = max(p.calls[1].last! - p.calls[0].last!, p.calls[1].elapsed - p.calls[0].elapsed)
            var issue: MissingEvidence?
            let ride = router.backwardRide(p, i: 0, j: 1, required: limit + run, lastTrain: true, issue: &issue)
            if code == "9" {
                #expect(ride?.boarding == .window(safe: 82260, limit: limit))
                #expect(issue == nil)
            } else {
                #expect(ride == nil)
                #expect(issue == .missingHeadway)
                let gap = router.intervals[p.line].upper(at: limit, extended: true)
                #expect(TIBR.resolve(first: p.calls[0].first, last: p.calls[0].last!, travel: run,
                                     requiredArrival: limit + run, maximumGap: gap) == .insufficientData(.missingHeadway))
            }
        }
    }

    @Test func coverageAcrossServiceTypes() {
        func row(_ start: Int, _ end: Int, _ gap: Int?, _ category: Int = 3) -> Frequency {
            Frequency(category: category, start: start, end: end, typical: 10, maximum: gap)
        }
        let late = [row(200, 400, 20, 4)]
        let h = Headways(ordinary: [row(0, 170, 80), row(170, 200, 50), row(200, 400, nil)], late: late)
        #expect(h.upper(at: 210, extended: true) == 80)
        #expect(h.upper(at: 220, extended: true) == 20)
        #expect(h.upper(at: 210, extended: false) == nil)
        #expect(Headways(ordinary: [row(0, 199, 60)], late: late).upper(at: 210, extended: true) == nil)
        #expect(Headways(ordinary: [row(0, 400, 60)], late: [row(200, 400, nil, 4)])
            .upper(at: 210, extended: true) == nil)
        #expect(Headways(ordinary: [row(0, 400, 60)], late: [])
            .upper(at: 210, extended: true) == nil)
    }

    @Test func intervalSpanningWindows() {
        let headways = Headways(ordinary: [
            Frequency(category: 1, start: 0, end: 100, typical: 30, maximum: 45),
            Frequency(category: 1, start: 100, end: 180, typical: 20, maximum: 30),
            Frequency(category: 1, start: 180, end: 300, typical: 15, maximum: nil)
        ], late: [])
        #expect(headways.upper(at: 112, extended: false) == 45)
        #expect(headways.upper(at: 130, extended: false) == 30)
        #expect(headways.upper(at: 186, extended: false) == nil)
    }
}

@Suite struct NetworkChecks {
    @Test func averageOnlyIsNotALastTrainGuarantee() throws {
        let router = try testRouter()
        let result = try router.plans("汇臻路", "上海财经大学")
        #expect(result.issue == .missingHeadway)
        #expect(result.confidence == .insufficientData)
        #expect(result.all.isEmpty)
        #expect(try router.plans("汇臻路", "沈杜公路").confidence == .exact)
    }

    // Independent forward scan: a bound H needs H + 1 consecutive covered seconds, including the limit.
    @Test func headwaysMatchForwardCoverage() throws {
        for day in [DayType.weekday, .extendedWeekday, .extendedWeekend, .weekend] {
            let router = try testRouter(day)
            var checked = 0
            for line in router.graph.lines {
                let intervals = router.intervals[line.id]
                for extended in [false, true] {
                    if extended && (!day.isExtended || intervals.late.isEmpty) { continue }
                    let seam = extended ? intervals.late[0].start : 100800
                    let rows = extended ? intervals.ordinary + intervals.late : intervals.ordinary
                    var ceiling = [Int](repeating: .max, count: 100800)
                    for row in rows {
                        let end = row.category == 4 ? row.end : min(row.end, seam)
                        if row.start < end, let gap = row.maximum {
                            for second in row.start..<end { ceiling[second] = gap }
                        }
                    }
                    var expected = [Int?](repeating: nil, count: 100800)
                    for gap in Set(rows.compactMap(\.maximum)).sorted() {
                        var run = 0
                        for second in 14400..<100800 {
                            run = ceiling[second] <= gap ? run + 1 : 0
                            if run > gap && expected[second] == nil { expected[second] = gap }
                        }
                    }
                    for limit in (extended ? seam : 14400)..<100800 {
                        let actual = intervals.upper(at: limit, extended: extended)
                        guard actual == expected[limit] else {
                            Issue.record("\(day) line \(line.code) extended=\(extended) at \(limit) expected \(String(describing: expected[limit])), got \(String(describing: actual))")
                            return
                        }
                        checked += 1
                    }
                }
            }
            print("Verified \(day) \(checked) one-second headway limits")
        }
    }

    @Test func reverseProfilesPreserveEveryConnection() throws {
        var options = TravelPreferences()
        options.includeAirport = true
        options.includeMaglev = true
        for day in [DayType.weekday, .extendedWeekday, .extendedWeekend, .weekend] {
            let router = try testRouter(day, options: options)
            let g = router.graph
            var checked = 0
            #if DEBUG
            let roots = try ["上海财经大学", "江苏路", "龙阳路"].map { try g.id($0) }
            #else
            let roots = g.stations.indices
            #endif
            for destination in roots {
                let profile = router.profile(root: destination, time: 100800, reverse: true, lastTrain: true)
                for node in profile.nodes {
                    let leg = node.ride
                    let p = g.patterns[leg.pattern]
                    let last = p.calls[leg.start].last!
                    let safe = leg.boarding.platform
                    let evidence: Bool
                    switch leg.boarding {
                    case .anchored(let time): evidence = time == last
                    case .window(_, let limit):
                        evidence = limit < last && safe >= (router.windowStarts[p.id][leg.start] ?? Int.max)
                            && limit-safe == router.intervals[p.line].upper(at: limit, extended: p.kind == .extended)
                    case .forecast: evidence = false
                    }
                    let required: Int
                    if node.parent >= 0 {
                        let next = profile.nodes[node.parent]
                        let foot = router.transfer(from: leg.to, to: next.ride.from, arriving: p.axis,
                                                   departing: g.patterns[next.ride.pattern].axis, lastTrain: true)!
                        required = next.time - foot.seconds
                    } else { required = 100800 }
                    guard evidence, leg.end <= p.finalIndex(boardingAt: leg.start), leg.duration > 0,
                          safe + (leg.boarding.gap ?? 0) + leg.duration == leg.arrival, leg.arrival <= required,
                          node.endpoint + router.entrance(leg.from) + g.stops[leg.from].gate == node.time else {
                        Issue.record("Invalid \(day) leg \(leg) toward \(g.stations[destination].name), due \(required)")
                        return
                    }
                    checked += 1
                }
            }
            #expect(checked > 0)
            print("Verified \(day) \(roots.count) destinations, \(checked) reverse labels")
        }
    }

    @Test func allStationsReachableInService() throws {
        var options = TravelPreferences()
        options.includeAirport = true
        options.includeMaglev = true
        let router = try testRouter(options: options)
        let g = router.graph
        let root = try g.id("人民广场")
        let profile = router.profile(root: root, time: 64800, reverse: false, lastTrain: false)
        for station in g.stations {
            let trip = try #require(profile.trip(to: station.id), "\(station.name)")
            #expect(trip.arrival >= trip.entry)
            #expect(trip.changes.allSatisfy { $0.slack >= 0 }, "\(station.name) \(trip.corridor(g)) \(trip.changes.map(\.slack))")
        }
    }

    @Test func everyLastTrainSupported() throws {
        let r = try testRouter()
        let g = r.graph
        let returns = r.profile(root: try g.id("上海财经大学"), time: 100800, reverse: true, lastTrain: true)
        for item in g.stations {
            guard let trip = returns.trip(to: item.id), !trip.rides.isEmpty else { continue }
            trip.checkTiming(g)
            for ride in trip.rides {
                let p = g.patterns[ride.pattern]
                let call = p.calls[ride.start]
                switch ride.boarding {
                case .anchored(let t): #expect(t == call.last)
                case .window(let safe, let limit):
                    #expect(limit < (call.last ?? 0))
                    #expect(limit-safe == r.intervals[p.line].upper(at: limit, extended: p.kind == .extended))
                case .forecast: Issue.record("Unanchored precise departure")
                }
            }
        }
    }
}
