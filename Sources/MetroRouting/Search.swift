import MetroCore

struct Node: Sendable {
    let ride: Ride
    let parent: Int
    let time: Int
    let endpoint: Int
    let depth: Int
    let finalArrival: Int
}

struct Profile: Sendable {
    let router: MetroRouter
    let root: Int
    let reverse, lastTrain: Bool
    let time: Int
    var nodes: [Node] = []
    var best: [Int]
    var bestSlot: [Int]
    var candidates: [Int] = []
    var issue: MissingEvidence?

    init(router: MetroRouter, root: Int, reverse: Bool, lastTrain: Bool, time: Int) {
        self.router = router
        self.root = root
        self.reverse = reverse
        self.lastTrain = lastTrain
        self.time = time
        best = [Int](repeating: -1, count: router.graph.stations.count)
        bestSlot = [Int](repeating: -1, count: router.graph.stops.count * 2)
        nodes.reserveCapacity(bestSlot.count * 2)
    }

    func trip(to station: Int) -> Journey? {
        if station == root {
            return Journey(origin: root, destination: root, entry: time, arrival: time, entranceWalk: 0,
                           gate: 0, rides: [], changes: [], confidence: lastTrain ? .exact : nil)
        }
        return best[station] >= 0 ? journey(best[station]) : nil
    }

    func journey(_ index: Int, evaluateRisk: Bool = false) -> Journey {
        let graph = router.graph
        var current = index
        var rides: [Ride] = []
        while current != -1 {
            let node = nodes[current]
            rides.append(node.ride)
            current = node.parent
        }
        if !reverse { rides.reverse() }
        var changes: [Change] = []
        for (a, b) in zip(rides, rides.dropFirst()) {
            let aAxis = graph.patterns[a.pattern].axis, bAxis = graph.patterns[b.pattern].axis
            var change = router.transfer(from: a.to, to: b.from, arriving: aAxis,
                                         departing: bAxis, lastTrain: lastTrain)!
            change.slack = b.boarding.platform - graph.stops[b.from].door - a.arrival - change.seconds
            if lastTrain && evaluateRisk {
                // After missing the intended departure the passenger is already on its platform.
                let missed = b.boarding.platform + (b.boarding.gap ?? 0)
                for stop in graph.stationStops[graph.stops[b.from].station] {
                    for axis in [-1, 1] {
                        let id = bestSlot[slot(stop, axis)]
                        if id < 0 { continue }
                        let escape = nodes[id]
                        let cost: Int
                        if stop == b.from {
                            cost = axis == bAxis ? 0 : router.preferences.pace.adjusted(120)
                        } else {
                            guard let foot = router.transfer(from: b.from, to: stop, arriving: bAxis,
                                                             departing: axis, lastTrain: true) else { continue }
                            cost = foot.seconds
                        }
                        if escape.time > missed + cost && escape.time > (change.fallbackTime ?? 0) {
                            change.fallbackLine = graph.stops[stop].line
                            change.fallbackTime = escape.time
                        }
                    }
                }
            }
            changes.append(change)
        }
        let start = graph.stops[rides[0].from]
        let end = graph.stops[rides.last!.to]
        let confidence: Confidence = rides.contains(where: { $0.boarding.gap != nil }) ? .conservativeBound : .exact
        return Journey(origin: start.station, destination: end.station, entry: reverse ? nodes[index].endpoint : time,
                       arrival: rides.last!.arrival, entranceWalk: router.entrance(start.id),
                       gate: lastTrain ? start.gate : 0, rides: rides, changes: changes,
                       confidence: lastTrain ? confidence : nil)
    }
}

extension MetroRouter {
    /// One round adds one ride. At each directional slot a later arrival (earlier reverse
    /// departure) cannot improve a subsequent round with the same or more interchanges.
    func profile(root: Int, target: Int? = nil, time: Int, reverse: Bool, lastTrain: Bool) -> Profile {
        let count = 2 * graph.stops.count
        var result = Profile(router: self, root: root, reverse: reverse, lastTrain: lastTrain, time: time)
        let worst = reverse ? -1 : Int.max
        var ready = [Int](repeating: worst, count: count)
        var parent = [Int](repeating: -1, count: count)
        var seeds: [Int] = []
        for stop in graph.stationStops[root] {
            for axis in [-1, 1] {
                let key = slot(stop, axis)
                ready[key] = reverse ? time : time + entrance(stop)
                seeds.append(key)
            }
        }
        var reached = [Int](repeating: worst, count: count)
        var round = 0
        var marked = [Int](repeating: 0, count: count)
        var queued = marked
        while !seeds.isEmpty {
            round += 1
            var changed: [Int] = []
            for key in seeds {
                let at = ready[key], link = parent[key]
                let stop = key / 2
                for event in graph.occurrences[stop] where active[event.pattern] {
                    let p = graph.patterns[event.pattern]
                    if slot(stop, p.axis) != key { continue }
                    let position = event.index
                    let range: Range<Int>
                    var departure = 0
                    var boarding = Boarding.forecast(ready: at)
                    if reverse {
                        let lower = p.loopSpan > 0 ? max(0, position - p.loopSpan + 1) : 0
                        let upper = p.loopSpan > 0 ? min(p.loopSpan, position) : position
                        if lower >= upper { continue }
                        range = lower..<upper
                    } else {
                        if link == -1, !p.kind.scheduled, let last = p.calls[position].last,
                           at + graph.stops[stop].gate + graph.stops[stop].door > last { continue }
                        guard let start = forwardBoard(p, at: position, ready: at),
                              !affected(stop, start: at, end: start.0) else { continue }
                        departure = start.0
                        boarding = start.1
                        range = (position+1)..<(p.finalIndex(boardingAt: position)+1)
                    }
                    for other in range {
                        let call = p.calls[other]
                        let end = graph.stops[call.stop]
                        if end.station == root { continue }
                        let oriented = slot(call.stop, p.axis)
                        let candidate = end.station == target
                        let ride: Ride
                        let value: Int
                        if reverse {
                            if !candidate && at - (p.calls[position].elapsed - call.elapsed) <= reached[oriented] {
                                continue
                            }
                            var issue: MissingEvidence?
                            guard let leg = backwardRide(p, i: other, j: position, required: at,
                                                         lastTrain: lastTrain, issue: &issue) else {
                                if candidate, let issue, result.issue == nil || issue == .temporaryChange {
                                    result.issue = issue
                                }
                                continue
                            }
                            value = leg.boarding.platform - end.door
                            ride = leg
                        } else {
                            let duration: Int
                            if departure == p.calls[position].last, let downstream = call.last {
                                duration = downstream - departure
                            } else {
                                duration = call.elapsed - p.calls[position].elapsed
                            }
                            value = departure + duration
                            if !candidate && value >= reached[oriented] { continue }
                            if affected(call.stop, start: value, end: value) { continue }
                            ride = Ride(pattern: p.id, start: position, end: other, from: stop, to: call.stop,
                                        boarding: boarding, arrival: value, duration: duration)
                        }
                        let better = reverse ? value > reached[oriented] : value < reached[oriented]
                        if !better && !candidate { continue }
                        let endpoint = reverse ? value - entrance(end.id) - (lastTrain ? end.gate : 0) : value
                        let idx = result.nodes.count
                        let finalArrival = reverse && link != -1 ? result.nodes[link].finalArrival : ride.arrival
                        result.nodes.append(Node(ride: ride, parent: link, time: value, endpoint: endpoint,
                                                 depth: round, finalArrival: finalArrival))
                        if candidate { result.candidates.append(idx) }
                        if !better { continue }
                        reached[oriented] = value
                        result.bestSlot[oriented] = idx
                        let old = result.best[end.station]
                        if old == -1 || (reverse ? endpoint > result.nodes[old].endpoint : endpoint < result.nodes[old].endpoint) {
                            result.best[end.station] = idx
                        }
                        if !candidate && marked[oriented] != round {
                            changed.append(oriented)
                            marked[oriented] = round
                        }
                    }
                }
            }
            seeds.removeAll(keepingCapacity: true)
            for oriented in changed {
                for edge in (reverse ? to[oriented] : from[oriented]) {
                    let cost = edge.forSearch(lastTrain).total
                    let next = reverse ? edge.source : edge.target
                    let value = reached[oriented] + (reverse ? -cost : cost)
                    if reverse ? value > ready[next] : value < ready[next] {
                        ready[next] = value
                        parent[next] = result.bestSlot[oriented]
                        if queued[next] != round {
                            queued[next] = round
                            seeds.append(next)
                        }
                    }
                }
            }
        }
        return result
    }

    public func routes(from origin: Int, to destination: Int, request: RouteRequest) -> RouteResults {
        let search: Profile
        let goal: RouteGoal
        switch request {
        case .depart(let time, let preference):
            search = profile(root: origin, target: destination, time: time, reverse: false, lastTrain: false)
            goal = preference
        case .arrive(let time):
            search = profile(root: destination, target: origin, time: time, reverse: true, lastTrain: false)
            goal = .earliest
        case .lastTrain:
            search = profile(root: destination, target: origin, time: 28*3600, reverse: true, lastTrain: true)
            goal = .earliest
        }
        if origin == destination {
            return RouteResults(frontier: [search.trip(to: origin)!], alternatives: [], issue: nil)
        }
        var unique: Set<[Int]> = []
        var options: [Journey] = []
        let ranked = search.candidates.sorted {
            let a = search.nodes[$0], b = search.nodes[$1]
            if goal == .fewestChanges && a.depth != b.depth { return a.depth < b.depth }
            if a.endpoint != b.endpoint { return search.reverse ? a.endpoint > b.endpoint : a.endpoint < b.endpoint }
            if a.depth != b.depth { return a.depth < b.depth }
            return a.finalArrival < b.finalArrival
        }
        for id in ranked {
            let trip = search.journey(id, evaluateRisk: true)
            let path = trip.stationSequence(graph)
            guard Set(path).count == path.count else { continue }
            let signature = trip.rides.flatMap { [$0.from, $0.to, graph.patterns[$0.pattern].axis] }
            if unique.insert(signature).inserted { options.append(trip) }
        }
        var frontier: [Journey] = []
        var alternatives: [Journey] = []
        for trip in options {
            let dominated = options.contains { rival in
                let time = search.reverse ? rival.entry - trip.entry : trip.arrival - rival.arrival
                let duration = trip.duration - rival.duration
                let transfers = trip.transferCount - rival.transferCount
                let walk = trip.walk - rival.walk
                return time >= 0 && duration >= 0 && transfers >= 0 && walk >= 0 &&
                       (time > 0 || duration > 0 || transfers > 0 || walk > 0)
            }
            if dominated { alternatives.append(trip) } else { frontier.append(trip) }
        }
        return RouteResults(frontier: frontier, alternatives: alternatives,
                            issue: frontier.isEmpty ? (search.issue ?? .noService) : nil)
    }
}
