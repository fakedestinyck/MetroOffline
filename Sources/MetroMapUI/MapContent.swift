import Foundation
import MetroCore
import MetroRouting

struct Pin: Sendable {
    enum Style: Sendable { case endpoint, change, meeting, alert, muted }
    let id: Int
    let title, subtitle: String
    let style: Style
}

struct Trace: Sendable {
    let stations: [Int]
    let line: Int
    let dashed: Bool
    let secondary: Bool
}

public struct MapContent: Sendable {
    var pins: [Pin] = []
    var traces: [Trace] = []
    var outside: Set<Int> = []
    var outsideLines: [Int: Int] = [:]
    var highlight: Set<Int> = []
    var stops: Set<Int> = []
    public private(set) var focus: [Int] = []
    public private(set) var summary = "离线线路图"

    public init() {}

    public static func station(_ id: Int, in map: MapLayout) -> MapContent {
        var content = MapContent()
        let station = map.graph.stations[id]
        let lines = map.graph.lines(at: id)
        content.highlight = Set(lines.map(\.id))
        content.focus = [id]
        content.summary = station.name
        let subtitle = lines.map(\.name).joined(separator: " / ")
        content.pins = [Pin(id: id, title: station.name, subtitle: subtitle, style: .endpoint)]
        if map.outside[id] != nil { content.outside.insert(id) }
        return content
    }

    public static func line(_ id: Int, in map: MapLayout) -> MapContent {
        var content = MapContent()
        content.highlight = [id]
        content.focus = map.graph.stops.filter { $0.line == id }.map(\.station)
        content.summary = map.graph.lines[id].name
        let ends = map.graph.patterns.filter { $0.line == id && $0.kind == .regular }
            .flatMap { [$0.calls[0].stop, $0.calls.last!.stop] }
        for key in Set(ends.map { map.graph.stops[$0].station }).sorted() {
            content.pins.append(Pin(id: key, title: map.graph.stations[key].name, subtitle: "", style: .change))
        }
        return content
    }

    private mutating func add(_ trip: Journey, in map: MapLayout, dashed: Bool = false, secondary: Bool = false) {
        let g = map.graph
        for ride in trip.rides {
            let p = g.patterns[ride.pattern]
            let stations = p.calls[ride.start...ride.end].map { g.stops[$0.stop].station }
            traces.append(Trace(stations: stations, line: p.line, dashed: dashed, secondary: secondary))
            if !secondary {
                stops.formUnion(stations)
                focus.append(contentsOf: stations)
            }
        }
        for change in trip.changes where change.transfer?.kind == .outOfStation {
            if let transfer = change.transfer { outside.insert(g.stops[transfer.from].station) }
        }
    }

    public static func route(_ selected: Journey, in map: MapLayout, alternative: Journey? = nil) -> MapContent {
        var content = MapContent()
        let g = map.graph
        if let alternative { content.add(alternative, in: map, dashed: true, secondary: true) }
        content.add(selected, in: map)
        let origin = g.stations[selected.origin], end = g.stations[selected.destination]
        content.summary = "\(origin.name) 至 \(end.name)"
        let boarding = selected.confidence == nil ? "出发" : "最晚进站"
        content.pins = [
            Pin(id: origin.id, title: origin.name, subtitle: "\(ServiceDay.clock(selected.entry)) \(boarding)", style: .endpoint),
            Pin(id: end.id, title: end.name, subtitle: "\(ServiceDay.clock(selected.arrival)) 抵达", style: .endpoint)
        ]
        if let other = selected.outsideApproach(g) {
            content.outside.insert(origin.id)
            content.outsideLines[origin.id] = g.stops[other.from].line
        }
        for (index, change) in selected.changes.enumerated() {
            let node = g.stops[selected.rides[index+1].from]
            let label = change.transfer?.kind == .outOfStation ? "出站" : "换"
            content.pins.append(Pin(id: node.station, title: g.stations[node.station].name,
                                    subtitle: "\(label)\(g.lines[node.line].name) · \(ServiceDay.duration(change.walk))",
                                    style: .change))
        }
        for ride in selected.rides {
            let p = g.patterns[ride.pattern]
            if p.kind == .cutoff, ride.end < p.calls.count-1 {
                let tail = p.calls[ride.end...].map { g.stops[$0.stop].station }
                let last = p.calls.last!
                let terminal = g.stations[g.stops[last.stop].station]
                content.traces.append(Trace(stations: tail, line: p.line, dashed: true, secondary: true))
                content.focus.append(contentsOf: tail)
                content.pins.append(Pin(id: terminal.id, title: "终点清客 · \(terminal.name)",
                                        subtitle: ServiceDay.clock(last.last!), style: .alert))
            }
        }
        if let alternative, alternative.entry > selected.entry, let leg = alternative.rides.dropLast().first {
            let id = g.stops[leg.to].station
            content.focus.append(id)
            content.pins.append(Pin(id: id, title: g.stations[id].name + "（备选）",
                                    subtitle: "可晚出发 \((alternative.entry-selected.entry)/60)分", style: .muted))
        }
        return content
    }

    public static func meeting(_ item: Meeting, rank: Int, in map: MapLayout, next: Meeting? = nil) -> MapContent {
        var content = MapContent()
        let g = map.graph
        let name = g.stations[item.station].name
        content.summary = "\(name) 双人约见"
        content.pins = [Pin(id: item.station, title: "#\(rank) \(name) · \(ServiceDay.clock(item.meet))",
                            subtitle: "最晚 \(ServiceDay.clock(item.deadline)) 散场", style: .meeting)]
        for (letter, plan) in [("A", item.a), ("B", item.b)] {
            content.add(plan.afterDinner, in: map, dashed: true)
            content.add(plan.outbound, in: map)
            let work = g.stations[plan.outbound.origin], home = g.stations[plan.homeward.destination]
            content.pins.append(Pin(id: work.id, title: "\(letter) 工位 · \(work.name)",
                                    subtitle: "\(ServiceDay.clock(plan.outbound.entry)) 出发", style: .change))
            content.pins.append(Pin(id: home.id, title: "\(letter) 住家 · \(home.name)",
                                    subtitle: "返程约 \((plan.returnDuration+59)/60)分", style: .muted))
        }
        for trip in [item.a.outbound, item.b.outbound] {
            for (ride, next) in zip(trip.rides, trip.rides.dropFirst()) {
                let id = g.stops[ride.to].station
                content.pins.append(Pin(id: id, title: g.stations[id].name,
                                        subtitle: "换" + g.lines[g.stops[next.from].line].name, style: .muted))
            }
        }
        if let next {
            content.pins.append(Pin(id: next.id, title: g.stations[next.id].name, subtitle: "备选", style: .muted))
        }
        content.focus.append(item.station)
        return content
    }
}
