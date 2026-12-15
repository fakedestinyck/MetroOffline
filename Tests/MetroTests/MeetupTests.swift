import Foundation
import MetroCore
@testable import MetroRouting
import Testing

func dinner(_ g: TransitGraphSnapshot, minutes: Int = 120) throws -> MeetupQuery {
    let a = Participant(work: try g.id("中科路"), home: try g.id("上海财经大学"),
                        earliest: 63000, latest: 68400, flexible: true)
    let b = Participant(work: try g.id("静安寺"), home: try g.id("江苏路"),
                        earliest: 66600, latest: 66600, flexible: false)
    return MeetupQuery(a: a, b: b, maximumWait: 900, duration: minutes*60)
}

@Suite struct GoldenMeetups {
    @Test(arguments: [90, 120, 180], [DayType.weekday, .extendedWeekday, .extendedWeekend, .weekend])
    func golden(minutes: Int, day: DayType) throws {
        let router = try testRouter(day)
        let g = router.graph
        let query = try dinner(g, minutes: minutes)
        let outcome = router.meetup(query)
        #expect(outcome.evaluatedStops >= 532)
        let candidates = outcome.candidates
        #expect(candidates.count > 10)
        for item in candidates {
            #expect(item.a.outbound.entry >= query.a.earliest && item.a.outbound.entry <= query.a.latest)
            #expect(item.b.outbound.entry == query.b.earliest)
            #expect(item.meet == max(item.a.outbound.arrival, item.b.outbound.arrival))
            #expect(item.wait <= query.maximumWait)
            #expect(item.end == item.meet + query.duration)
            #expect(item.deadline == min(item.a.homeward.entry, item.b.homeward.entry))
            #expect(item.end <= item.deadline)
            #expect(item.a.homeward.destination == query.a.home && item.b.homeward.destination == query.b.home)
            #expect(item.a.homeward.confidence != .insufficientData && item.b.homeward.confidence != .insufficientData)
            for side in [item.a, item.b] {
                #expect(side.afterDinner.entry >= item.end)
                #expect(side.afterDinner.changes.allSatisfy { $0.slack >= 0 })
                #expect(side.extra == max(0, side.outbound.duration + side.returnDuration - side.directDuration))
                #expect(side.outbound.destination == item.station && side.homeward.origin == item.station)
            }
        }
        var summary = [String]()
        for goal in MeetupGoal.allCases {
            let ranked = outcome.ranked(by: goal)
            let best = try #require(ranked.first)
            #expect(ranked.count == candidates.count)
            #expect(outcome.ranked(by: goal, mergeAdjacent: true).first?.id == best.id)
            switch goal {
            case .balanced: #expect(best.wait == 0)
            case .earliest: #expect(best.meet == candidates.map(\.meet).min())
            case .fair:
                let worst = candidates.map(\.worst).min()
                #expect(best.worst == worst)
                #expect(best.difference == candidates.filter { $0.worst == worst }.map(\.difference).min())
            case .wait: #expect(best.wait == 0)
            case .transfers: #expect(best.changes == candidates.map(\.changes).min())
            case .detour: #expect(best.extra == candidates.map(\.extra).min())
            case .total: #expect(best.total == candidates.map(\.total).min())
            }
            summary.append("\(goal.rawValue) \(g.stations[best.station].name) A\(ServiceDay.clock(best.a.outbound.entry)) 见\(ServiceDay.clock(best.meet)) 等\(best.wait)s 限\(ServiceDay.clock(best.deadline))")
        }
        print("Dinner \(day) \(minutes)m \(candidates.count) options: \(summary.joined(separator: " | "))")
        let ranks = outcome.ranked(by: .balanced)
        for name in ["昌邑路", "南京西路", "静安寺"] {
            let index = try #require(ranks.firstIndex { g.stations[$0.station].name == name })
            let item = ranks[index]
            #expect(item.wait == 0)
            if name == "昌邑路" {
                #expect(item.a.homeward.lineCodes(g) == ["18"])
                #expect(item.b.homeward.destination == query.b.home)
                #expect(item.b.afterDinner.lineCodes(g) == ["14", "2"])
                #expect(item.a.afterDinner.lineCodes(g) == ["18"])
            }
            if day == .weekday && minutes == 120 {
                print("Dinner candidate \(name) #\(index+1) A\(ServiceDay.clock(item.a.outbound.entry)) meet\(ServiceDay.clock(item.meet)) C\(ServiceDay.clock(item.deadline)) extra\(item.a.extra),\(item.b.extra) meal \(item.b.afterDinner.corridor(g)) home \(item.a.homeward.corridor(g)) & \(item.b.homeward.corridor(g))")
            }
        }
    }

    @Test func noSolutionAndExactMaximum() throws {
        let router = try testRouter()
        var request = try dinner(router.graph, minutes: 660)
        let tooLong = router.meetup(request)
        #expect(tooLong.candidates.isEmpty)
        request.duration = try #require(tooLong.maximumDuration)
        print("Dinner max seconds \(request.duration)")
        #expect(!router.meetup(request).candidates.isEmpty)
        request.duration += 1
        #expect(router.meetup(request).candidates.isEmpty)
        request.duration = 900
        request.a.flexible = false
        request.a.earliest = 20*3600
        request.maximumWait = 0
        #expect(router.meetup(request).candidates.allSatisfy { $0.wait == 0 })
    }

    @Test func closedFormAgainstDiscreteOracle() {
        for startA in 0..<5 {
            for startB in 0..<5 {
                let a = startA...(startA+3), b = startB...(startB+1)
                let choice = JointWindow(a: a, b: b, durationA: 2, durationB: 1)
                let oracle = a.flatMap { x in b.map { y in (max(x+2, y+1), abs(x+2-y-1)) } }
                #expect(choice.meeting == oracle.map(\.0).min())
                #expect(choice.wait == oracle.map(\.1).min())
                #expect(a.contains(choice.departureA) && b.contains(choice.departureB))
            }
        }
    }

    @Test func swappedPeopleAndInsideWindow() throws {
        let router = try testRouter()
        let input = try dinner(router.graph)
        let switched = MeetupQuery(a: input.b, b: input.a, maximumWait: input.maximumWait, duration: input.duration)
        let original = router.meetup(input), reversed = router.meetup(switched)
        for goal in MeetupGoal.allCases {
            let x = try #require(original.ranked(by: goal).first)
            let y = try #require(reversed.ranked(by: goal).first)
            #expect(x.station == y.station)
            #expect(x.a.outbound.entry == y.b.outbound.entry)
            #expect(x.b.extra == y.a.extra)
            #expect(x.deadline == y.deadline)
        }
        let all = original.ranked(by: .balanced)
        let merged = original.ranked(by: .balanced, mergeAdjacent: true)
        #expect(merged.count < all.count)
        #expect(all.count == Set(all.map(\.station)).count)
        var invalid = input
        invalid.a.latest = invalid.a.earliest-1
        #expect(router.meetup(invalid).candidates.isEmpty)
    }

    @Test func fullNetworkTiming() throws {
        let router = try testRouter(.extendedWeekday)
        let request = try dinner(router.graph)
        var times: [Double] = []
        #if DEBUG
        let rounds = 1
        #else
        let rounds = 30
        #endif
        for _ in 0..<rounds {
            let start = ContinuousClock.now
            let result = router.meetup(request).ranked(by: .balanced, mergeAdjacent: true)
            times.append(milliseconds(start.duration(to: .now)))
            #expect(!result.isEmpty)
        }
        times.sort()
        print("Meetup ms n=\(times.count) median \(times[times.count/2]) p95 \(times[times.count*95/100]) max \(times.last!)")
        #if !DEBUG
        #expect(times[times.count*95/100] < 50)
        #endif
    }
}
