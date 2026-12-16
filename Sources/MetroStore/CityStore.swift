import Foundation
import GRDB
import MetroCore

public enum CityError: Error, Sendable { case invalidGraph }

/// SQLite connections end here. The routing engine receives only immutable Swift values.
public enum CityStore {
    public static func load(_ file: URL, checkIntegrity: Bool = false) throws -> TransitGraphSnapshot {
        var config = Configuration()
        config.readonly = true
        let queue = try DatabaseQueue(path: file.path, configuration: config)
        return try queue.read { db in
            guard try Int.fetchOne(db, sql: "PRAGMA user_version") == 1,
                  try Int.fetchOne(db, sql: "PRAGMA application_id") == 1296389202,
                  let meta = try Row.fetchOne(db, sql: "SELECT * FROM metadata"),
                  TimeZone(identifier: meta[2]) != nil else { throw CityError.invalidGraph }
            let city: String = meta[0]
            if checkIntegrity {
                guard try String.fetchOne(db, sql: "PRAGMA quick_check") == "ok",
                      try Row.fetchOne(db, sql: "PRAGMA foreign_key_check") == nil else { throw CityError.invalidGraph }
            }
            func records<T>(_ table: String, _ body: (Row, Int) throws -> T) throws -> [T] {
                let cursor = try Row.fetchCursor(db, sql: "SELECT * FROM \(table) WHERE city_id=? ORDER BY id", arguments: [city])
                var result: [T] = []
                while let row = try cursor.next() {
                    let id: Int = row[1]
                    guard id == result.count else { throw CityError.invalidGraph }
                    result.append(try body(row, id))
                }
                return result
            }
            func read(_ table: String, order: String, _ body: (Row) throws -> Void) throws {
                let cursor = try Row.fetchCursor(db, sql: "SELECT * FROM \(table) WHERE city_id=? ORDER BY \(order)", arguments: [city])
                while let row = try cursor.next() { try body(row) }
            }

            let lines: [Line] = try records("lines") { r, id in
                guard let mode = LineMode(rawValue: r[4]) else { throw CityError.invalidGraph }
                return Line(id: id, code: r[2], name: r[3], mode: mode, background: r[5], foreground: r[6])
            }
            let stations: [Station] = try records("stations") { r, id in
                Station(id: id, key: r[2], name: r[3], english: r[4], pinyin: r[5], initials: r[6],
                        aliases: r[7], latitude: r[8], longitude: r[9], x: r[11], y: r[12], entry: r[13])
            }
            let stops: [Stop] = try records("stops") { r, id in
                let s = Stop(id: id, code: r[2], station: r[3], line: r[4], gate: r[5], door: r[6])
                guard stations.indices.contains(s.station), lines.indices.contains(s.line) else { throw CityError.invalidGraph }
                return s
            }
            var segments: [Segment] = []
            try read("segments", order: "origin,destination") { r in
                let edge = Segment(r[1], r[2], r[3])
                guard stops.indices.contains(edge.from), stops.indices.contains(edge.to),
                      edge.seconds > 0, stops[edge.from].line == stops[edge.to].line else { throw CityError.invalidGraph }
                segments.append(edge)
            }
            let transfers: [Transfer] = try records("directed_transfers") { r, id in
                let a: Int = r[2], b: Int = r[3], fromAxis: Int = r[9], toAxis: Int = r[10]
                guard stops.indices.contains(a), stops.indices.contains(b), stops[a].station == stops[b].station,
                      let kind = TransferKind(rawValue: r[5]), let source = PrecisionSource(rawValue: r[6])
                else { throw CityError.invalidGraph }
                return Transfer(id: id, from: a, to: b, walk: r[4], kind: kind, source: source,
                                security: r[7], note: r[8], fromAxis: fromAxis, toAxis: toAxis,
                                key: "\(stops[a].code)>\(stops[b].code):\(fromAxis):\(toAxis)")
            }
            let count = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM service_patterns WHERE city_id=?", arguments: [city])!
            var calls = [[Call]](repeating: [], count: count)
            try read("pattern_stops", order: "pattern,seq") { r in
                let pattern: Int = r[1], index: Int = r[2]
                let call = Call(stop: r[3], elapsed: r[6], first: r[4], last: r[5], canBoard: r[7])
                guard calls.indices.contains(pattern), calls[pattern].count == index,
                      stops.indices.contains(call.stop), !call.canBoard || call.last != nil,
                      (calls[pattern].last?.elapsed ?? -1) < call.elapsed else { throw CityError.invalidGraph }
                calls[pattern].append(call)
            }
            let patterns: [ServicePattern] = try records("service_patterns") { r, id in
                let line: Int = r[2], span: Int = r[7], through: Bool = r[8]
                guard let kind = ServiceKind(rawValue: r[5]), calls[id].count >= 2,
                      calls[id].allSatisfy({ stops[$0.stop].line == line }),
                      kind == .loop ? through && span > 1 && span * 2 + 1 == calls[id].count : !through && span == 0
                else { throw CityError.invalidGraph }
                return ServicePattern(id: id, line: line, direction: r[3], axis: r[4], kind: kind,
                                      days: r[6], loopSpan: span, allowThroughRiding: through, calls: calls[id])
            }
            var intervals = [[Frequency]](repeating: [], count: lines.count)
            try read("frequencies", order: "line,category,start_time") { r in
                let line: Int = r[1]
                guard intervals.indices.contains(line) else { throw CityError.invalidGraph }
                intervals[line].append(Frequency(category: r[2], start: r[3], end: r[4], typical: r[5], maximum: r[6]))
            }
            var calendar: [String: DayType] = [:]
            try read("calendar_exceptions", order: "date") { r in
                guard let day = DayType(rawValue: r[2]) else { throw CityError.invalidGraph }
                calendar[r[1]] = day
            }
            var notices: [ServiceNotice] = []
            try read("notices", order: "from_date DESC,source,line") { r in
                let line: Int? = r[3], station: Int? = r[4]
                guard let action = ServiceNotice.Action(rawValue: r[7]),
                      line.map(lines.indices.contains) ?? !action.restrictsTravel,
                      station.map(stations.indices.contains) ?? true else { throw CityError.invalidGraph }
                // Earlier signed v1 packs have no publication metadata.
                notices.append(ServiceNotice(fromDate: r[1], toDate: r[2], line: line, station: station,
                                             start: r[5], end: r[6], action: action, summary: r[8], source: r[9],
                                             title: r["title"], published: r["published"] ?? ""))
            }
            var water: [Waterway] = []
            var points: [CGPoint] = []
            var width = 0.0
            try read("waterways", order: "path,seq") { r in
                let seq: Int = r[2]
                if seq == 0, !points.isEmpty {
                    water.append(Waterway(points: points, width: width))
                    points = []
                }
                let x: Double = r[3], y: Double = r[4]
                points.append(CGPoint(x: x, y: y))
                width = r[5]
            }
            if !points.isEmpty { water.append(Waterway(points: points, width: width)) }
            guard !lines.isEmpty, !stations.isEmpty, !patterns.isEmpty, !segments.isEmpty,
                  Set(stops.map(\.station)).count == stations.count else { throw CityError.invalidGraph }
            let graph = TransitGraphSnapshot(cityID: city, name: meta[1], timeZone: meta[2], version: meta[3],
                                            sourceDate: meta[4], attribution: meta[5], stations: stations,
                                            lines: lines, stops: stops, segments: segments, transfers: transfers,
                                            patterns: patterns, frequencies: intervals, calendar: calendar,
                                            notices: notices, waterways: water)
            if checkIntegrity { try validate(graph) }
            return graph
        }
    }

    private static func validate(_ graph: TransitGraphSnapshot) throws {
        var neighbors = [[Int]](repeating: [], count: graph.stops.count)
        for p in graph.patterns {
            for (a, b) in zip(p.calls, p.calls.dropFirst()) {
                if let x = a.last, let y = b.last, x >= y { throw CityError.invalidGraph }
                if a.canBoard { neighbors[a.stop].append(b.stop) }
            }
        }
        for stop in graph.stops {
            let group = graph.stationStops[stop.station]
            for other in group where other != stop.id {
                guard graph.transfer(from: stop.id, to: other, arriving: 0, departing: 0) != nil
                else { throw CityError.invalidGraph }
                neighbors[stop.id].append(other)
            }
        }
        var reversed = [[Int]](repeating: [], count: neighbors.count)
        for (a, list) in neighbors.enumerated() {
            for b in list { reversed[b].append(a) }
        }
        for edges in [neighbors, reversed] {
            var visited: Set<Int> = [0]
            var stack = [0]
            while let node = stack.popLast() {
                for next in edges[node] where visited.insert(next).inserted { stack.append(next) }
            }
            if visited.count != graph.stops.count { throw CityError.invalidGraph }
        }
    }
}
