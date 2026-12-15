import MetroCore

public enum Confidence: Int, Sendable, Comparable {
    case insufficientData, conservativeBound, exact
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public enum MissingEvidence: String, Sendable {
    case missingHeadway = "该时段没有可靠的最大间隔"
    case missingTravel = "缺少站间运行时间"
    case conflictingTimes = "首末班时刻存在冲突"
    case temporaryChange = "运营临时调整，无法确认衔接"
    case outsideWindow = "安全候车窗口超出运营时间"
    case noService = "当前时间或偏好下没有可达路线"
}

public enum Reachability: Equatable, Sendable {
    case exact(departure: Int)
    case conservativeBound(platform: Int, limit: Int)
    case insufficientData(MissingEvidence)

    public var confidence: Confidence {
        switch self {
        case .exact: .exact
        case .conservativeBound: .conservativeBound
        case .insufficientData: .insufficientData
        }
    }

    public var platform: Int? {
        switch self {
        case .exact(let departure): departure
        case .conservativeBound(let safe, _): safe
        case .insufficientData: nil
        }
    }
}

public enum TIBR {
    /// All times are seconds on the same service day. No phase or departure is interpolated.
    public static func resolve(first: Int?, last: Int, travel: Int?, requiredArrival: Int,
                               maximumGap: Int?, scheduled: [Int] = [],
                               disruption: MissingEvidence? = nil) -> Reachability {
        if let disruption { return .insufficientData(disruption) }
        guard let travel, travel > 0 else { return .insufficientData(.missingTravel) }
        if let first, first > last { return .insufficientData(.conflictingTimes) }
        let limit = min(last, requiredArrival - travel)
        if !scheduled.isEmpty {
            guard let trip = scheduled.last(where: { $0 <= limit }) else { return .insufficientData(.outsideWindow) }
            return .exact(departure: trip)
        }
        if limit == last { return .exact(departure: last) }
        guard let maximumGap, maximumGap > 0 else { return .insufficientData(.missingHeadway) }
        guard let first, limit - maximumGap >= first else { return .insufficientData(.outsideWindow) }
        return .conservativeBound(platform: limit - maximumGap, limit: limit)
    }
}

public enum Boarding: Equatable, Sendable {
    case anchored(Int)
    case window(safe: Int, limit: Int)
    case forecast(ready: Int)

    public var platform: Int {
        switch self {
        case .anchored(let t), .forecast(let t), .window(let t, _): t
        }
    }

    public var gap: Int? {
        if case .window(let safe, let limit) = self { return limit-safe }
        return nil
    }
}

public struct Ride: Equatable, Sendable {
    public let pattern, start, end: Int
    public let from, to: Int
    public let boarding: Boarding
    public let arrival: Int
    public let duration: Int
    public var stops: Int { end-start }
}

public struct Change: Sendable {
    public let transfer: Transfer?
    public let walk, security, uncertainty, gate, margin: Int
    public let personalized: Bool
    public var seconds: Int { walk + security + uncertainty + gate + margin }
    public var slack: Int
    public var fallbackLine: Int?
    public var fallbackTime: Int?
}

public struct Journey: Sendable {
    public let origin, destination: Int
    public let entry, arrival: Int
    public let entranceWalk, gate: Int
    public let rides: [Ride]
    public let changes: [Change]
    public let confidence: Confidence?
    public var duration: Int { arrival - entry }
    public var platform: Int { rides.first?.boarding.platform ?? entry }
    public var maximumGap: Int? { rides.compactMap { $0.boarding.gap }.max() }
    public var walk: Int { changes.reduce(entranceWalk) { $0 + $1.walk } }
    public var transferCount: Int { changes.count }

    public func outsideApproach(_ graph: TransitGraphSnapshot) -> Transfer? {
        guard let entrance = rides.first?.from else { return nil }
        return graph.incoming[entrance].lazy.map { graph.transfers[$0] }.first { $0.kind == .outOfStation }
    }

    public func lineCodes(_ graph: TransitGraphSnapshot) -> [String] {
        rides.map { graph.lines[graph.stops[$0.from].line].code }
    }

    public func stationSequence(_ graph: TransitGraphSnapshot) -> [Int] {
        var result = [origin]
        for ride in rides {
            for call in graph.patterns[ride.pattern].calls[(ride.start+1)...ride.end] {
                result.append(graph.stops[call.stop].station)
            }
        }
        return result
    }
}

public enum RouteGoal: String, Sendable, CaseIterable {
    case fastest = "最短耗时", fewestChanges = "最少换乘", earliest = "最早到达"
}

public enum RouteRequest: Sendable, Equatable {
    case depart(at: Int, goal: RouteGoal)
    case arrive(by: Int)
    case lastTrain
}

public struct RouteResults: Sendable {
    public let frontier: [Journey]
    public let alternatives: [Journey]
    public let issue: MissingEvidence?
    public var all: [Journey] { frontier + alternatives }
    public var confidence: Confidence? { frontier.isEmpty ? .insufficientData : frontier[0].confidence }
    public var laterDepartureGain: Int {
        guard let first = frontier.first, let fast = all.min(by: { $0.duration < $1.duration }) else { return 0 }
        return max(0, first.entry - fast.entry)
    }
}
