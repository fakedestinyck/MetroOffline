import Foundation

public enum LineMode: String, Sendable { case metro, airport, maglev }

public struct Line: Identifiable, Sendable {
    public let id: Int
    public let code, name: String
    public let mode: LineMode
    public let background, foreground: String

    public init(id: Int, code: String, name: String, mode: LineMode, background: String, foreground: String) {
        self.id = id
        self.code = code
        self.name = name
        self.mode = mode
        self.background = background
        self.foreground = foreground
    }
}

public struct Station: Identifiable, Sendable {
    public let id: Int
    public let key, name, english, pinyin, initials, aliases: String
    public let latitude, longitude, x, y: Double
    public let entry: Int

    public init(id: Int, key: String, name: String, english: String, pinyin: String, initials: String,
                aliases: String, latitude: Double, longitude: Double, x: Double, y: Double, entry: Int) {
        self.id = id
        self.key = key
        self.name = name
        self.english = english
        self.pinyin = pinyin
        self.initials = initials
        self.aliases = aliases
        self.latitude = latitude
        self.longitude = longitude
        self.x = x
        self.y = y
        self.entry = entry
    }
}

public struct Stop: Identifiable, Sendable {
    public let id: Int
    public let code: String
    public let station, line, gate, door: Int

    public init(id: Int, code: String, station: Int, line: Int, gate: Int, door: Int) {
        self.id = id
        self.code = code
        self.station = station
        self.line = line
        self.gate = gate
        self.door = door
    }
}

public struct Segment: Sendable {
    public let from, to, seconds: Int

    public init(_ from: Int, _ to: Int, _ seconds: Int) {
        self.from = from
        self.to = to
        self.seconds = seconds
    }
}

public enum TransferKind: String, Sendable {
    case inStation = "in_station"
    case crossPlatform = "cross_platform"
    case outOfStation = "out_of_station"
}

public enum PrecisionSource: String, Sendable {
    case curatedVerified = "curated_verified"
    case upstreamDifferentiated = "upstream_differentiated"
    case upstreamUniformDefault = "upstream_uniform_default"
}

public struct Transfer: Identifiable, Sendable {
    public let id, from, to, walk, security: Int
    public let kind: TransferKind
    public let source: PrecisionSource
    public let note: String
    public let fromAxis, toAxis: Int
    public let key: String

    public init(id: Int, from: Int, to: Int, walk: Int, kind: TransferKind, source: PrecisionSource,
                security: Int, note: String, fromAxis: Int, toAxis: Int, key: String) {
        self.id = id
        self.from = from
        self.to = to
        self.walk = walk
        self.kind = kind
        self.source = source
        self.security = security
        self.note = note
        self.fromAxis = fromAxis
        self.toAxis = toAxis
        self.key = key
    }

    public func matches(from incoming: Int, to outgoing: Int) -> Bool {
        (fromAxis == 0 || fromAxis == incoming) && (toAxis == 0 || toAxis == outgoing)
    }
}

public enum ServiceKind: String, Sendable {
    case regular, loop, cutoff, short, fixed, express, limited, extended = "extension"

    public var scheduled: Bool { self == .fixed || self == .express || self == .limited }
}

public struct Call: Sendable {
    public let stop, elapsed: Int
    public let first, last: Int?
    public let canBoard: Bool

    public init(stop: Int, elapsed: Int, first: Int?, last: Int?, canBoard: Bool) {
        self.stop = stop
        self.elapsed = elapsed
        self.first = first
        self.last = last
        self.canBoard = canBoard
    }
}

public struct ServicePattern: Identifiable, Sendable {
    public let id, line, axis, days, loopSpan: Int
    public let direction: String
    public let kind: ServiceKind
    public let allowThroughRiding: Bool
    public let calls: [Call]

    public init(id: Int, line: Int, direction: String, axis: Int, kind: ServiceKind, days: Int,
                loopSpan: Int, allowThroughRiding: Bool, calls: [Call]) {
        self.id = id
        self.line = line
        self.direction = direction
        self.axis = axis
        self.kind = kind
        self.days = days
        self.loopSpan = loopSpan
        self.allowThroughRiding = allowThroughRiding
        self.calls = calls
    }

    public func operates(on day: DayType) -> Bool { days & day.rawValue != 0 }

    public func finalIndex(boardingAt index: Int) -> Int {
        loopSpan > 0 ? index + loopSpan - 1 : calls.count - 1
    }
}

public struct Frequency: Sendable {
    public let category, start, end, typical: Int
    public let maximum: Int?

    public init(category: Int, start: Int, end: Int, typical: Int, maximum: Int?) {
        self.category = category
        self.start = start
        self.end = end
        self.typical = typical
        self.maximum = maximum
    }
}

public struct Waterway: Sendable {
    public let points: [CGPoint]
    public let width: Double

    public init(points: [CGPoint], width: Double) {
        self.points = points
        self.width = width
    }
}

/// Contiguous row storage. Slices share their immutable backing array.
public struct CSR<Element: Sendable>: Sendable {
    @usableFromInline let offsets: [Int]
    @usableFromInline let values: [Element]

    public init(_ rows: [[Element]]) {
        var bounds = [0]
        var buffer: [Element] = []
        buffer.reserveCapacity(rows.reduce(0) { $0 + $1.count })
        for row in rows {
            buffer.append(contentsOf: row)
            bounds.append(buffer.count)
        }
        offsets = bounds
        values = buffer
    }

    @inlinable public subscript(row: Int) -> ArraySlice<Element> {
        values[offsets[row]..<offsets[row+1]]
    }
}

public struct Occurrence: Sendable {
    public let pattern, index: Int
}

public struct TransitGraphSnapshot: Sendable {
    public let cityID, name, timeZone, sourceDate, attribution: String
    public let version: Int
    public let stations: [Station]
    public let lines: [Line]
    public let stops: [Stop]
    public let segments: [Segment]
    public let transfers: [Transfer]
    public let patterns: [ServicePattern]
    public let waterways: [Waterway]
    public let stationStops, outgoing, incoming: CSR<Int>
    public let occurrences: CSR<Occurrence>
    public let frequencies: CSR<Frequency>
    public let calendar: [String: DayType]
    public let notices: [ServiceNotice]
    public let stationIDs: [String: Int]
    let terms: [[String]]

    public init(cityID: String, name: String, timeZone: String, version: Int, sourceDate: String,
                attribution: String, stations: [Station], lines: [Line], stops: [Stop],
                segments: [Segment], transfers: [Transfer], patterns: [ServicePattern],
                frequencies: [[Frequency]], calendar: [String: DayType], notices: [ServiceNotice],
                waterways: [Waterway]) {
        self.cityID = cityID
        self.name = name
        self.timeZone = timeZone
        self.version = version
        self.sourceDate = sourceDate
        self.attribution = attribution
        self.stations = stations
        self.lines = lines
        self.stops = stops
        self.segments = segments
        self.transfers = transfers
        self.patterns = patterns
        self.waterways = waterways
        self.frequencies = CSR(frequencies)
        self.calendar = calendar
        self.notices = notices
        stationIDs = Dictionary(uniqueKeysWithValues: stations.map { ($0.key, $0.id) })
        var stationRows = [[Int]](repeating: [], count: stations.count)
        var from = [[Int]](repeating: [], count: stops.count)
        var to = from
        var events = [[Occurrence]](repeating: [], count: stops.count)
        for stop in stops { stationRows[stop.station].append(stop.id) }
        for edge in transfers {
            from[edge.from].append(edge.id)
            to[edge.to].append(edge.id)
        }
        for pattern in patterns {
            for (index, call) in pattern.calls.enumerated() {
                events[call.stop].append(Occurrence(pattern: pattern.id, index: index))
            }
        }
        stationStops = CSR(stationRows)
        outgoing = CSR(from)
        incoming = CSR(to)
        occurrences = CSR(events)
        terms = stations.map { s in
            [s.name, s.english, s.pinyin, s.initials] + s.aliases.split(separator: " ").map(String.init)
        }.map { $0.map(Self.searchKey) }
    }

    public func lines(at station: Int) -> [Line] {
        stationStops[station].map { lines[stops[$0].line] }
    }

    public func transfer(from: Int, to: Int, arriving: Int, departing: Int) -> Transfer? {
        var fallback: Transfer?
        for index in outgoing[from] {
            let edge = transfers[index]
            if edge.to != to { continue }
            if edge.fromAxis == 0 && edge.toAxis == 0 {
                fallback = edge
            } else if edge.matches(from: arriving, to: departing) {
                return edge
            }
        }
        return fallback
    }
}
