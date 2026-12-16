import SwiftUI
import MetroCore
import MetroMapUI
import MetroRouting
import MetroStore
import MetroUpdate

enum PlannerMode: String, CaseIterable {
    case normal = "普通路线", last = "末班车", meetup = "双人约见"
}

enum RouteTime: String, CaseIterable {
    case now = "现在出发", depart = "指定出发", arrive = "指定到达"
}

enum Field: String {
    case origin = "起点", destination = "终点", explore = "站点与线路"
    case workA = "A 工位", homeA = "A 住家", workB = "B 工位", homeB = "B 住家"
    case work = "我的工位", home = "我的住家", returnHome = "回家车站"
}

enum Page: Hashable {
    case search(Field), station(Int), line(Int), settings, dinner, candidates
}

struct Schedule: Equatable {
    var work, home: Int?
    var earliest, latest: Int
    var flexible: Bool

    var participant: Participant? {
        guard let work, let home else { return nil }
        return Participant(work: work, home: home, earliest: earliest,
                           latest: max(earliest, latest), flexible: flexible)
    }

    var window: String {
        flexible ? clock(earliest) + "–" + clock(max(earliest, latest)) : clock(earliest) + " 固定"
    }
}

nonisolated struct PlanInput: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case route(Int, Int, RouteRequest)
        case meetup(MeetupQuery)
    }
    let day: ServiceDay
    let travel: TravelPreferences
    let kind: Kind

    func refreshesDeparture(_ prior: PlanInput?) -> Bool {
        guard let prior, day == prior.day, travel == prior.travel,
              case let .route(from, to, .depart(_, goal)) = kind,
              case let .route(oldFrom, oldTo, .depart(_, oldGoal)) = prior.kind else { return false }
        return from == oldFrom && to == oldTo && goal == oldGoal
    }

    @concurrent func compute(_ graph: TransitGraphSnapshot) async -> (MetroRouter, RouteResults?, MeetupSolution?) {
        let router = MetroRouter(graph: graph, day: day, preferences: travel)
        switch kind {
        case .route(let from, let to, let request):
            return (router, router.routes(from: from, to: to, request: request), nil)
        case .meetup(let query):
            return (router, nil, router.meetup(query))
        }
    }
}

@Observable final class MetroSession {
    let services: Services
    let map: MapLayout
    let source: ActivePack.Origin
    let cities: [String]
    var graph: TransitGraphSnapshot { map.graph }
    var profile: UserProfile {
        didSet {
            do { try services.users.save(profile, for: graph.cityID) }
            catch { message = "未能保存偏好 · " + error.localizedDescription }
        }
    }
    var message: String?
    var mode = PlannerMode.last
    var preview = CalendarPreview.auto
    var now = Date.now
    var origin: Int?
    var destination: Int?
    var routeTime = RouteTime.now
    var chosenTime: Int
    var goal = RouteGoal.fastest
    var a = Schedule(earliest: 63000, latest: 68400, flexible: true)
    var b = Schedule(earliest: 66600, latest: 66600, flexible: false)
    var duration = 120
    var maximumWait = 15

    var camera = MapCamera()
    var stack: [Page] = []
    var page: Page? { stack.last }
    var activeField: Field? {
        for case .search(let field) in stack.reversed() where field != .explore { return field }
        return nil
    }
    var meetupSlots: [(field: Field, station: Int?)] {
        [(.workA, a.work), (.homeA, a.home), (.workB, b.work), (.homeB, b.home)]
    }
    var draft = ""
    var sheet = 1
    var selection = 0
    var routes: RouteResults?
    var trips: [Journey] = []
    var router: MetroRouter?
    var solution: MeetupSolution?
    var meetings: [Meeting] = []
    var meetingIndex = 0
    var meetupGoal = MeetupGoal.balanced
    var merge = false
    var computing = false
    private var completedPlan: PlanInput?
    var mirror: String {
        didSet { UserDefaults.standard.set(mirror, forKey: "mirror." + graph.cityID) }
    }
    var mirrorDirectories: [String] {
        mirror.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    var automatic: Bool {
        didSet { UserDefaults.standard.set(automatic, forKey: "auto." + graph.cityID) }
    }
    var updating = false
    var updateStatus = ""

    init(services: Services, map: MapLayout, source: ActivePack.Origin, cities: [String]) throws {
        self.services = services
        self.map = map
        self.source = source
        self.cities = cities
        let g = map.graph
        chosenTime = g.serviceDay().time / 60 * 60
        let saved = try services.users.profile(for: g.cityID)
        profile = saved
        mirror = PackManager.mirror(for: g.cityID)
        automatic = UserDefaults.standard.bool(forKey: "auto." + g.cityID)
        a.work = saved.work.flatMap { g.stationIDs[$0] }
        a.home = saved.home.flatMap { g.stationIDs[$0] }
    }

    var day: ServiceDay { graph.serviceDay(at: now, preview: preview) }
    var plan: PlanInput? {
        let kind: PlanInput.Kind
        let service = day
        if mode == .meetup {
            guard let pa = a.participant, let pb = b.participant else { return nil }
            kind = .meetup(MeetupQuery(a: pa, b: pb, maximumWait: maximumWait*60, duration: duration*60))
        } else {
            guard let origin, let destination, origin != destination else { return nil }
            let request: RouteRequest
            if mode == .last { request = .lastTrain }
            else {
                request = switch routeTime {
                case .now: .depart(at: service.time, goal: goal)
                case .depart: .depart(at: chosenTime, goal: goal)
                case .arrive: .arrive(by: chosenTime)
                }
            }
            kind = .route(origin, destination, request)
        }
        // Only "now" uses wall-clock seconds. Other selections survive minute ticks.
        let calendar = ServiceDay(key: service.key, type: service.type, time: 0)
        return PlanInput(day: calendar, travel: profile.travel, kind: kind)
    }

    func solve(_ input: PlanInput?) async {
        // A scene can become active again during folding. Refresh live times in place.
        let refresh = routeTime == .now && input?.refreshesDeparture(completedPlan) == true
        if !refresh {
            completedPlan = nil
            selection = 0
            meetingIndex = 0
            trips = []
            routes = nil
            meetings = []
            solution = nil
            camera = MapCamera()
        }
        computing = input != nil
        guard let input else { return }
        let output = await input.compute(graph)
        guard !Task.isCancelled else { return }
        let options = output.1?.all ?? []
        if refresh, let current = trip {
            selection = options.firstIndex { option in
                option.rides.elementsEqual(current.rides) {
                    $0.pattern == $1.pattern && $0.from == $1.from && $0.to == $1.to
                }
            } ?? 0
        }
        router = output.0
        routes = output.1
        solution = output.2
        trips = options
        if solution != nil { rank() }
        completedPlan = input
        computing = false
    }

    func rank() {
        meetings = solution?.ranked(by: meetupGoal, mergeAdjacent: merge) ?? []
        meetingIndex = 0
        camera = MapCamera()
    }

    var trip: Journey? { trips.isEmpty ? nil : trips[selection] }
    var meeting: Meeting? { meetings.isEmpty ? nil : meetings[meetingIndex] }
    var advisories: [ServiceNotice] {
        guard let router else { return [] }
        if mode == .meetup, let meeting { return router.advisories(for: meeting) }
        if let trip { return router.advisories(for: [trip]) }
        return []
    }

    var comparison: Int? {
        guard trips.count > 1 else { return nil }
        if mode != .last || selection != 0 { return selection == 0 ? 1 : 0 }
        let indices = trips.indices.dropFirst()
        return indices.min {
            let x = trips[$0], y = trips[$1]
            if x.transferCount != y.transferCount { return x.transferCount < y.transferCount }
            if x.duration != y.duration { return x.duration < y.duration }
            return x.entry > y.entry
        }
    }

    var routeOrder: [Int] {
        guard let comparison else { return Array(trips.indices) }
        return [selection, comparison] + trips.indices.filter { $0 != selection && $0 != comparison }
    }

    var content: MapContent {
        switch page {
        case .station(let id): return .station(id, in: map)
        case .line(let id): return .line(id, in: map)
        default: break
        }
        if mode == .meetup {
            if let meeting {
                let next = meetings.first { $0.id != meeting.id }
                return .meeting(meeting, rank: meetingIndex + 1, in: map, next: next)
            }
        } else if let trip {
            let backup = mode == .last && selection != 0 ? trips.first : nil
            return .route(trip, in: map, alternative: backup)
        } else if let id = origin ?? destination {
            return .station(id, in: map)
        }
        return MapContent()
    }

    func search(_ field: Field) {
        draft = ""
        stack.append(.search(field))
    }

    func show(_ hit: MapHit) {
        switch hit {
        case .station(let id):
            if let activeField { choose(id, for: activeField) }
            else { showDetails(id) }
        case .line(let id):
            stack.append(.line(id))
            camera = MapCamera()
        }
    }

    func showDetails(_ id: Int) {
        if page == .search(.explore) { stack.removeLast() }
        stack.append(.station(id))
        camera = MapCamera()
    }

    func choose(_ id: Int, for field: Field) {
        // Preserve the form that launched this picker, including a nested settings editor.
        if let start = stack.lastIndex(of: .search(field)) {
            stack.removeSubrange(start...)
        } else if let dinner = stack.lastIndex(of: .dinner) {
            stack.removeSubrange((dinner + 1)...)
        } else {
            stack.removeAll()
        }
        switch field {
        case .explore: showDetails(id)
        case .origin, .destination:
            if field == .origin { origin = id } else { destination = id }
            sheet = 1
        case .workA: a.work = id
        case .homeA: a.home = id
        case .workB: b.work = id
        case .homeB: b.home = id
        case .work: profile.work = graph.stations[id].key
        case .home: profile.home = graph.stations[id].key
        case .returnHome:
            profile.home = graph.stations[id].key
            homeward()
        }
        camera = MapCamera()
    }

    func homeward() {
        mode = .last
        origin = origin ?? profile.work.flatMap { graph.stationIDs[$0] }
        destination = profile.home.flatMap { graph.stationIDs[$0] }
        if destination == nil { search(.returnHome) }
        else if origin == nil { search(.origin) }
    }

    func focus(_ id: Int) {
        camera = MapCamera(center: map.points[id], scale: 5200)
    }

    func name(_ id: Int?, _ fallback: String) -> String {
        id.map { graph.stations[$0].name } ?? fallback
    }
}
