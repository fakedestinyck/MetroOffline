import Foundation
import MetroCore

public struct Participant: Equatable, Sendable {
    public var work, home, earliest, latest: Int
    public var flexible: Bool

    public init(work: Int, home: Int, earliest: Int, latest: Int, flexible: Bool) {
        self.work = work
        self.home = home
        self.earliest = earliest
        self.latest = latest
        self.flexible = flexible
    }

    public var end: Int { flexible ? latest : earliest }
}

public struct MeetupQuery: Equatable, Sendable {
    public var a, b: Participant
    public var maximumWait, duration: Int

    public init(a: Participant, b: Participant, maximumWait: Int, duration: Int) {
        self.a = a
        self.b = b
        self.maximumWait = maximumWait
        self.duration = duration
    }
}

public enum MeetupGoal: String, CaseIterable, Sendable {
    case balanced = "综合最优", fair = "双方最公平", detour = "额外绕路最短", total = "总通勤最短"
    case wait = "等待时间最短", earliest = "最早见面", transfers = "最少换乘"
}

public struct PersonPlan: Sendable {
    public let outbound, afterDinner, homeward: Journey
    public let directDuration: Int
    public var returnDuration: Int { afterDinner.duration }
    public var commute: Int { outbound.duration + returnDuration }
    public var extra: Int { max(0, commute - directDuration) }
    public var changes: Int { outbound.transferCount + afterDinner.transferCount }
}

public struct Meeting: Identifiable, Sendable {
    public let station: Int
    public let a, b: PersonPlan
    public let meet, end, deadline: Int
    public var id: Int { station }
    public var wait: Int { abs(a.outbound.arrival - b.outbound.arrival) }
    public var slack: Int { deadline - end }
    public var limitingA: Bool { a.homeward.entry <= b.homeward.entry }
    public var limitingRide: Ride? { (limitingA ? a : b).homeward.rides.first }
    public var changes: Int { a.changes + b.changes }
    public var total: Int { a.commute + b.commute }
    public var extra: Int { a.extra + b.extra }
    public var worst: Int { max(a.extra, b.extra) }
    public var difference: Int { abs(a.extra - b.extra) }
}

struct JointWindow {
    let departureA, departureB, meeting, wait: Int

    init(a: ClosedRange<Int>, b: ClosedRange<Int>, durationA: Int, durationB: Int) {
        meeting = max(a.lowerBound + durationA, b.lowerBound + durationB)
        departureA = min(a.upperBound, meeting - durationA)
        departureB = min(b.upperBound, meeting - durationB)
        wait = abs((departureA + durationA) - (departureB + durationB))
    }
}

public struct MeetupSolution: Sendable {
    public let candidates: [Meeting]
    public let maximumDuration: Int?
    public let evaluatedStops: Int
    public let elapsed: Duration
    let neighbors: CSR<Int>
    let scores: [Double]
    let nondominated: [Bool]

    public func ranked(by goal: MeetupGoal, mergeAdjacent: Bool = false) -> [Meeting] {
        let order = candidates.indices.sorted { i, j in
            let lhs = candidates[i], rhs = candidates[j]
            switch goal {
            case .balanced: break
            case .fair:
                if lhs.worst != rhs.worst { return lhs.worst < rhs.worst }
                if lhs.difference != rhs.difference { return lhs.difference < rhs.difference }
                if lhs.extra != rhs.extra { return lhs.extra < rhs.extra }
            case .detour: if lhs.extra != rhs.extra { return lhs.extra < rhs.extra }
            case .total: if lhs.total != rhs.total { return lhs.total < rhs.total }
            case .wait: if lhs.wait != rhs.wait { return lhs.wait < rhs.wait }
            case .earliest: if lhs.meet != rhs.meet { return lhs.meet < rhs.meet }
            case .transfers: if lhs.changes != rhs.changes { return lhs.changes < rhs.changes }
            }
            if nondominated[i] != nondominated[j] { return nondominated[i] }
            if scores[i] != scores[j] { return scores[i] < scores[j] }
            return lhs.station < rhs.station
        }
        if !mergeAdjacent { return order.map { candidates[$0] } }
        var visible: [Int: Int] = [:]
        var result: [Meeting] = []
        for index in order {
            let item = candidates[index]
            let similar = neighbors[item.station].contains { neighbor in
                guard let id = visible[neighbor] else { return false }
                let other = candidates[id]
                return abs(other.meet - item.meet) <= 300 && abs(other.worst - item.worst) <= 300 &&
                       abs(other.extra - item.extra) <= 480 && other.changes == item.changes
            }
            if !similar {
                visible[item.station] = index
                result.append(item)
            }
        }
        return result
    }
}

extension Journey {
    /// Moving an estimated commute must never move a published train.
    func movingDeparture(to time: Int) -> Journey {
        if time == entry { return self }
        let offset = time - entry
        let updated = rides.map { ride in
            Ride(pattern: ride.pattern, start: ride.start, end: ride.end, from: ride.from, to: ride.to,
                 boarding: .forecast(ready: ride.boarding.platform + offset), arrival: ride.arrival + offset,
                 duration: ride.duration)
        }
        return Journey(origin: origin, destination: destination, entry: time, arrival: arrival + offset,
                       entranceWalk: entranceWalk, gate: gate, rides: updated, changes: changes, confidence: nil)
    }
}

extension MetroRouter {
    public func advisories(for meeting: Meeting) -> [ServiceNotice] {
        advisories(for: [meeting.a, meeting.b].flatMap { [$0.outbound, $0.afterDinner, $0.homeward] })
    }

    private func departureWindow(_ person: Participant, trip: Journey) -> ClosedRange<Int> {
        var shift = person.end - person.earliest
        for ride in trip.rides {
            guard case .forecast = ride.boarding else { shift = 0; break }
            let call = graph.patterns[ride.pattern].calls[ride.start]
            shift = min(shift, call.last! - (ride.arrival - ride.duration))
        }
        return person.earliest...(person.earliest + max(0, shift))
    }

    private func available(_ trip: Journey) -> Bool {
        if notices.isEmpty { return true }
        return trip.rides.allSatisfy { ride in
            !affected(ride.from, start: ride.boarding.platform, end: ride.arrival - ride.duration)
                && !affected(ride.to, start: ride.arrival, end: ride.arrival)
        }
    }

    // Replay only ride endpoints already reached in the two reverse scans. A later departure
    // can require an expensive detour that is unnecessary when dinner ends earlier.
    private func afterDinner(_ profile: Profile, indices: ArraySlice<Int>, latest: Journey, at end: Int) -> Journey {
        if latest.rides.isEmpty { return latest.movingDeparture(to: end) }
        var best: Journey?
        for index in indices where profile.nodes[index].endpoint >= end {
            let proof = index == profile.best[latest.origin] ? latest : profile.journey(index)
            var ready = end + proof.entranceWalk
            var rides: [Ride] = []
            var changes: [Change] = []
            for (i, leg) in proof.rides.enumerated() {
                if i > 0 {
                    let step = proof.changes[i-1]
                    let change = Change(transfer: step.transfer, walk: step.walk, security: step.security,
                                        uncertainty: 0, gate: 0, margin: step.margin,
                                        personalized: step.personalized, slack: 0)
                    changes.append(change)
                    ready += change.seconds
                }
                var selected: Ride?
                for event in graph.occurrences[leg.from] where active[event.pattern] {
                    let p = graph.patterns[event.pattern]
                    guard p.axis == graph.patterns[leg.pattern].axis,
                          let (time, board) = forwardBoard(p, at: event.index, ready: ready) else { continue }
                    let finish: Int
                    if p.id == leg.pattern {
                        finish = leg.end
                    } else {
                        guard let match = p.calls[(event.index+1)...p.finalIndex(boardingAt: event.index)]
                            .firstIndex(where: { $0.stop == leg.to }) else { continue }
                        finish = match
                    }
                    let candidate = forwardRide(p, i: event.index, j: finish, departure: time, board: board)
                    if candidate.arrival < (selected?.arrival ?? Int.max) { selected = candidate }
                }
                guard let selected else { break }
                if i > 0 {
                    changes[i-1].slack = selected.boarding.platform - graph.stops[leg.from].door - ready
                }
                rides.append(selected)
                ready = selected.arrival
            }
            if rides.count == proof.rides.count && ready < (best?.arrival ?? Int.max) {
                let trip = Journey(origin: proof.origin, destination: proof.destination, entry: end,
                                   arrival: ready, entranceWalk: proof.entranceWalk, gate: 0,
                                   rides: rides, changes: changes, confidence: nil)
                if available(trip) { best = trip }
            }
        }
        return best ?? latest
    }

    public func meetup(_ query: MeetupQuery) -> MeetupSolution {
        let start = ContinuousClock.now
        var adjacent = [[Int]](repeating: [], count: graph.stations.count)
        for segment in graph.segments {
            adjacent[graph.stops[segment.from].station].append(graph.stops[segment.to].station)
        }
        let a = query.a, b = query.b
        let frontA = profile(root: a.work, time: a.earliest, reverse: false, lastTrain: false)
        let frontB = profile(root: b.work, time: b.earliest, reverse: false, lastTrain: false)
        let backA = profile(root: a.home, time: 100800, reverse: true, lastTrain: true)
        let backB = profile(root: b.home, time: 100800, reverse: true, lastTrain: true)
        let labelsA = backA.endpoints(), labelsB = backB.endpoints()
        var options: [Meeting] = []
        var longest: Int?
        if let baseA = frontA.trip(to: a.home), let baseB = frontB.trip(to: b.home),
           a.end >= a.earliest, b.end >= b.earliest {
            for station in graph.stations.indices {
                guard let outA = frontA.trip(to: station), let outB = frontB.trip(to: station),
                      let homeA = backA.trip(to: station), let homeB = backB.trip(to: station) else { continue }
                let joint = JointWindow(a: departureWindow(a, trip: outA), b: departureWindow(b, trip: outB),
                                        durationA: outA.duration, durationB: outB.duration)
                let deadline = min(homeA.entry, homeB.entry)
                let budget = deadline-joint.meeting
                guard joint.wait <= query.maximumWait, budget >= 0 else { continue }
                let commuteA = outA.movingDeparture(to: joint.departureA)
                let commuteB = outB.movingDeparture(to: joint.departureB)
                guard available(commuteA), available(commuteB) else { continue }
                longest = max(longest ?? 0, budget)
                guard query.duration <= budget else { continue }
                let end = joint.meeting + query.duration
                let planA = PersonPlan(outbound: commuteA,
                                       afterDinner: afterDinner(backA, indices: labelsA[station], latest: homeA, at: end),
                                       homeward: homeA, directDuration: baseA.duration)
                let planB = PersonPlan(outbound: commuteB,
                                       afterDinner: afterDinner(backB, indices: labelsB[station], latest: homeB, at: end),
                                       homeward: homeB, directDuration: baseB.duration)
                options.append(Meeting(station: station, a: planA, b: planB,
                                       meet: joint.meeting, end: end, deadline: deadline))
            }
        }
        let criteria = options.map { [$0.extra, $0.worst, $0.wait, $0.changes, -$0.slack] }
        let pareto = criteria.indices.map { i in
            !criteria.indices.contains { j in
                if j == i { return false }
                var better = false
                for k in 0..<5 {
                    if criteria[j][k] > criteria[i][k] { return false }
                    if criteria[j][k] < criteria[i][k] { better = true }
                }
                return better
            }
        }
        let weights = [0.30, 0.30, 0.15, 0.15, 0.10]
        var scores = [Double](repeating: 0, count: options.count)
        for k in weights.indices {
            let values = criteria.map { $0[k] }
            guard let low = values.min(), let high = values.max(), high > low else { continue }
            for index in values.indices {
                scores[index] += weights[k] * Double(values[index] - low) / Double(high - low)
            }
        }
        return MeetupSolution(candidates: options, maximumDuration: longest, evaluatedStops: graph.stops.count,
                              elapsed: start.duration(to: .now), neighbors: CSR(adjacent),
                              scores: scores, nondominated: pareto)
    }
}

extension Profile {
    func endpoints() -> CSR<Int> {
        var rows = [[Int]](repeating: [], count: router.graph.stations.count)
        for (i, node) in nodes.enumerated() {
            rows[router.graph.stops[node.ride.from].station].append(i)
        }
        return CSR(rows)
    }
}
