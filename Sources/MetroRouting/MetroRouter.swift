import MetroCore

/// A slot is one line stop approached in one direction. Opposite platforms have different footpaths.
@inline(__always) func slot(_ stop: Int, _ axis: Int) -> Int { stop * 2 + (axis > 0 ? 0 : 1) }

struct Footpath: Sendable {
    let source, target, edge, walk, uncertainty, security, gate, margin: Int
    let personalized: Bool
    var total: Int { walk + security + gate + margin + uncertainty }

    func change(in graph: TransitGraphSnapshot) -> Change {
        Change(transfer: edge < 0 ? nil : graph.transfers[edge], walk: walk, security: security,
               uncertainty: uncertainty, gate: gate, margin: margin, personalized: personalized, slack: 0)
    }
}

struct Headways: Sendable {
    let ordinary: [Frequency]
    let late: [Frequency]

    func typical(at time: Int, extended: Bool) -> Int {
        let rows = extended ? late : ordinary
        for row in rows where row.start <= time && time < row.end { return row.typical }
        return 0
    }

    /// The bound must cover the whole closed interval, even if it touches two windows.
    func upper(at limit: Int, extended: Bool) -> Int? {
        var rows = extended ? late : ordinary
        var bound = 0
        // Frequencies are half-open, but the departure limit itself must be covered.
        var cursor = limit + 1
        var i = rows.count
        while i > 0 {
            i -= 1
            let row = rows[i]
            if row.start >= cursor { continue }
            guard row.end >= cursor, let gap = row.maximum else { return nil }
            bound = max(bound, gap)
            if limit - bound >= row.start { return bound }
            cursor = row.start
            // Only cross a verified extension's leading edge, never a hole or an unknown gap.
            if i == 0 && row.category == 4 {
                rows = ordinary
                i = rows.count
            }
        }
        return nil
    }
}

public struct MetroRouter: Sendable {
    public let graph: TransitGraphSnapshot
    public let day: ServiceDay
    public let preferences: TravelPreferences
    public let notices: [ServiceNotice]
    private let warnings: [ServiceNotice]
    let active: [Bool]
    let intervals: [Headways]
    let from, to: CSR<Footpath>
    let windowStarts: [[Int?]]

    public init(graph: TransitGraphSnapshot, day: ServiceDay, preferences: TravelPreferences = TravelPreferences(),
                additionalNotices: [ServiceNotice] = []) {
        self.graph = graph
        self.day = day
        self.preferences = preferences
        let dated = (graph.notices + additionalNotices).filter {
            !day.key.isEmpty && !$0.fromDate.isEmpty && $0.fromDate <= day.key && day.key <= $0.toDate
        }
        notices = dated.filter { $0.action.restrictsTravel }
        warnings = dated.filter { $0.action == .advisory }
        active = graph.patterns.map { $0.operates(on: day.type) && preferences.permits(graph.lines[$0.line].mode) }
        intervals = graph.lines.map { line in
            let rows = graph.frequencies[line.id]
            let category = day.type.isWeekend ? 3 : (day.type.isExtended ? 2 : 1)
            let preferred = rows.filter { $0.category == category }
            return Headways(ordinary: preferred.isEmpty ? rows.filter { $0.category == 1 } : preferred,
                            late: rows.filter { $0.category == 4 })
        }
        windowStarts = graph.patterns.map { p in
            p.calls.map { call in
                if p.kind != .cutoff && p.kind != .short { return call.first }
                // The separate tail has a last train but no first. Its reliable window starts
                // at the final through train serving the same track, never at midnight.
                var previous: Int?
                for event in graph.occurrences[call.stop] {
                    let other = graph.patterns[event.pattern]
                    if (other.kind == .regular || other.kind == .loop) && other.axis == p.axis,
                       let time = other.calls[event.index].last, let last = call.last, time < last {
                        previous = max(previous ?? 0, time)
                    }
                }
                return previous
            }
        }
        var forward = [[Footpath]](repeating: [], count: graph.stops.count * 2)
        var reverse = forward
        var branches = [Int](repeating: 0, count: graph.stops.count)
        for edge in graph.segments { branches[edge.from] += 1 }
        for stop in graph.stops {
            let local = graph.stationStops[stop.station]
            for incoming in [-1, 1] {
                for outgoing in [-1, 1] {
                    let a = slot(stop.id, incoming)
                    if branches[stop.id] > 2 && incoming != outgoing {
                        let b = slot(stop.id, outgoing)
                        let path = Footpath(source: a, target: b, edge: -1, walk: preferences.pace.adjusted(120),
                                            uncertainty: 0, security: 0, gate: 0, margin: preferences.margin,
                                            personalized: false)
                        forward[a].append(path)
                        reverse[b].append(path)
                    }
                    for next in local where next != stop.id {
                        guard let edge = graph.transfer(from: stop.id, to: next, arriving: incoming, departing: outgoing)
                        else { continue }
                        let outside = edge.kind == .outOfStation
                        if outside && !preferences.allowOutside { continue }
                        let personal = preferences.personalWalks[edge.key]
                        let uniform = edge.source == .upstreamUniformDefault && personal == nil
                        let b = slot(next, outgoing)
                        let path = Footpath(source: a, target: b, edge: edge.id,
                                            walk: preferences.walkTime(edge),
                                            uncertainty: uniform ? (local.count >= 3 ? 120 : 60) : 0,
                                            security: edge.security, gate: outside ? graph.stops[next].gate : 0,
                                            margin: preferences.margin, personalized: personal != nil)
                        forward[a].append(path)
                        reverse[b].append(path)
                    }
                }
            }
        }
        from = CSR(forward)
        to = CSR(reverse)
    }

    public func transfer(from a: Int, to b: Int, arriving: Int, departing: Int, lastTrain: Bool) -> Change? {
        from[slot(a, arriving)].first(where: { $0.target == slot(b, departing) })?.forSearch(lastTrain).change(in: graph)
    }

    public func advisories(for journeys: [Journey]) -> [ServiceNotice] {
        var seen = Set<String>()
        return warnings.filter { notice in
            journeys.contains { trip in
                trip.rides.contains { ride in
                    graph.patterns[ride.pattern].line == notice.line &&
                    ride.boarding.platform < notice.end && ride.arrival >= notice.start
                }
            } && seen.insert(notice.source).inserted
        }
    }

    func affected(_ stop: Int, start: Int, end: Int) -> Bool {
        if notices.isEmpty { return false }
        let node = graph.stops[stop]
        return notices.contains {
            $0.line == node.line && ($0.station == nil || $0.station == node.station) &&
            $0.start <= end && $0.end > start
        }
    }

    func entrance(_ stop: Int) -> Int {
        preferences.pace.adjusted(graph.stations[graph.stops[stop].station].entry)
    }

    func forwardBoard(_ p: ServicePattern, at i: Int, ready: Int) -> (Int, Boarding)? {
        let call = p.calls[i]
        guard call.canBoard, let last = call.last else { return nil }
        let earliest = ready + graph.stops[call.stop].door
        guard earliest <= last else { return nil }
        if p.kind.scheduled || earliest == last { return (last, .anchored(last)) }
        guard let first = windowStarts[p.id][i] else { return nil }
        if earliest <= first {
            if p.kind == .regular || p.kind == .loop { return (first, .anchored(first)) }
            return nil
        }
        let estimate = intervals[p.line].typical(at: earliest, extended: p.kind == .extended)
        guard estimate > 0 else { return nil }
        let time = min(last, earliest + estimate / 2)
        return (time, time == last ? .anchored(last) : .forecast(ready: earliest))
    }

    func forwardRide(_ p: ServicePattern, i: Int, j: Int, departure: Int, board: Boarding) -> Ride {
        let u = p.calls[i], v = p.calls[j]
        let duration: Int
        if departure == u.last, let downstream = v.last {
            duration = downstream - departure
        } else {
            duration = v.elapsed - u.elapsed
        }
        return Ride(pattern: p.id, start: i, end: j, from: u.stop, to: v.stop,
                    boarding: board, arrival: departure + duration, duration: duration)
    }

    func backwardRide(_ p: ServicePattern, i: Int, j: Int, required: Int, lastTrain: Bool,
                      issue: inout MissingEvidence?) -> Ride? {
        let u = p.calls[i], v = p.calls[j]
        guard u.canBoard, let last = u.last else { return nil }
        let travel = v.elapsed - u.elapsed
        let door = graph.stops[u.stop].door
        // A published downstream last time bounds the anchored train, including a branch
        // merging onto a trunk. Use the slower bound for an earlier, unanchored service.
        let anchoredRun = v.last.map { $0 - last } ?? travel
        let anchorFits = last + anchoredRun <= required
        let run = anchorFits ? anchoredRun : (lastTrain ? max(travel, anchoredRun) : travel)
        let limit = min(last, required - run)
        let board: Boarding
        if anchorFits {
            board = .anchored(last)
        } else if p.kind.scheduled {
            return nil
        } else if lastTrain {
            let bound = intervals[p.line].upper(at: limit, extended: p.kind == .extended)
            switch TIBR.resolve(first: windowStarts[p.id][i], last: last, travel: run,
                                requiredArrival: required, maximumGap: bound) {
            case .exact(let t): board = .anchored(t)
            case .conservativeBound(let safe, let limit): board = .window(safe: safe, limit: limit)
            case .insufficientData(let why):
                if issue == nil { issue = why }
                return nil
            }
        } else {
            guard let first = windowStarts[p.id][i], limit >= first else { return nil }
            let typical = intervals[p.line].typical(at: limit, extended: p.kind == .extended)
            guard typical > 0 else { return nil }
            let ready = limit - typical / 2
            if ready < first && p.kind != .regular && p.kind != .loop { return nil }
            board = .forecast(ready: ready)
        }
        let arrival = limit + run
        if !notices.isEmpty && (affected(u.stop, start: board.platform - door, end: limit)
            || affected(v.stop, start: board.platform + travel, end: arrival)) {
            issue = .temporaryChange
            return nil
        }
        return Ride(pattern: p.id, start: i, end: j, from: u.stop, to: v.stop, boarding: board,
                    arrival: arrival, duration: run)
    }
}

extension Footpath {
    func forSearch(_ lastTrain: Bool) -> Footpath {
        if lastTrain { return self }
        return Footpath(source: source, target: target, edge: edge, walk: walk, uncertainty: 0,
                        security: security, gate: 0, margin: margin, personalized: personalized)
    }
}

public struct BoardingAdvice: Sendable {
    public let allowed, avoid: [String]
}

extension MetroRouter {
    /// Compare the actual sequence of calls; an identical line number alone is insufficient on a Y.
    public func advice(for ride: Ride) -> BoardingAdvice {
        let selected = graph.patterns[ride.pattern]
        let path = selected.calls[ride.start...ride.end].map(\.stop)
        var allowed = [selected.direction]
        var avoid: [String] = []
        for event in graph.occurrences[ride.from] where active[event.pattern] && event.pattern != selected.id {
            let service = graph.patterns[event.pattern]
            let call = service.calls[event.index]
            guard service.axis == selected.axis, call.canBoard, !service.kind.scheduled,
                  let last = call.last, last >= ride.boarding.platform else { continue }
            let end = service.finalIndex(boardingAt: event.index)
            let slice = service.calls[event.index...end]
            if slice.prefix(path.count).map(\.stop) == path {
                if service.kind == .extended && ride.boarding.platform < (call.first ?? 0) { continue }
                if !allowed.contains(service.direction) { allowed.append(service.direction) }
            } else if !avoid.contains(service.direction) {
                avoid.append(service.direction)
            }
        }
        return BoardingAdvice(allowed: allowed, avoid: avoid.filter { !allowed.contains($0) })
    }
}
