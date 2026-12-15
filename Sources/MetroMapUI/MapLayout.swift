import CoreGraphics
import Foundation
import MetroCore

public enum MapHit: Equatable, Sendable {
    case station(Int)
    case line(Int)
}

public struct MapCamera: Equatable, Sendable {
    public var center: CGPoint
    public var scale: CGFloat

    public init(center: CGPoint = CGPoint(x: 0.5, y: 0.5), scale: CGFloat = 0) {
        self.center = center
        self.scale = scale
    }

    public func screen(_ point: CGPoint, size: CGSize) -> CGPoint {
        CGPoint(x: (point.x-center.x) * scale + size.width/2, y: (point.y-center.y) * scale + size.height/2)
    }

    public func world(_ point: CGPoint, size: CGSize) -> CGPoint {
        CGPoint(x: (point.x-size.width/2) / scale + center.x, y: (point.y-size.height/2) / scale + center.y)
    }

    public func zoom(_ factor: CGFloat, at anchor: CGPoint, size: CGSize) -> Self {
        let focus = world(anchor, size: size)
        let next = min(max(scale * factor, 240), 32000)
        return Self(center: CGPoint(x: focus.x - (anchor.x-size.width/2)/next,
                                    y: focus.y - (anchor.y-size.height/2)/next), scale: next)
    }

    public func pan(_ offset: CGSize) -> Self {
        Self(center: CGPoint(x: min(1, max(0, center.x - offset.width/scale)),
                             y: min(1, max(0, center.y - offset.height/scale))), scale: scale)
    }
}

public struct Track: Sendable {
    public let a, b, line: Int
    let offset: CGFloat

    func endpoints(in layout: MapLayout, camera: MapCamera, size: CGSize) -> (CGPoint, CGPoint) {
        let u = camera.screen(layout.points[a], size: size)
        let v = camera.screen(layout.points[b], size: size)
        if offset == 0 { return (u, v) }
        let d = offset * min(1, camera.scale / 1050) / max(1, hypot(v.x-u.x, v.y-u.y))
        let dx = (u.y-v.y) * d, dy = (v.x-u.x) * d
        return (CGPoint(x: u.x+dx, y: u.y+dy), CGPoint(x: v.x+dx, y: v.y+dy))
    }
}

public struct MapLayout: Sendable {
    public let graph: TransitGraphSnapshot
    public let points: [CGPoint]
    public let tracks: [Track]
    let hubOrder: [Int]
    public var transferHubs: [Station] {
        hubOrder.prefix(20).prefix { graph.stationStops[$0].count > 1 }.map { graph.stations[$0] }
    }
    let termini: Set<Int>
    let outside: [Int: Transfer]
    private let grid: [Int: [MapHit]]
    private static let cells = 64

    public init(graph: TransitGraphSnapshot) {
        self.graph = graph
        let points = graph.stations.map { CGPoint(x: $0.x, y: $0.y) }
        self.points = points
        var buckets: [Int: [MapHit]] = [:]
        func index(_ value: MapHit, _ a: CGPoint, _ b: CGPoint) {
            for col in Self.range(a.x, b.x) {
                for row in Self.range(a.y, b.y) {
                    buckets[row * Self.cells + col, default: []].append(value)
                }
            }
        }
        for (id, position) in points.enumerated() { index(.station(id), position, position) }
        // Keep the direction of the first occurrence along a chain, not the order of station IDs.
        var alignments: [Int: [Int]] = [:]
        let n = graph.stations.count
        var ends = Set<Int>()
        for p in graph.patterns where (p.kind == .regular || p.kind == .loop) && p.axis == 1 {
            if p.kind == .regular {
                ends.insert(graph.stops[p.calls[0].stop].station)
                ends.insert(graph.stops[p.calls.last!.stop].station)
            }
            for (u, v) in zip(p.calls, p.calls.dropFirst()) {
                let a = graph.stops[u.stop].station, b = graph.stops[v.stop].station
                let key = alignments[b*n+a] != nil ? b*n+a : a*n+b
                if alignments[key]?.contains(p.line) != true { alignments[key, default: []].append(p.line) }
            }
        }
        var tracks: [Track] = []
        for key in alignments.keys.sorted() {
            let lines = alignments[key]!.sorted()
            let a = key/n, b = key%n
            for (i, line) in lines.enumerated() {
                let offset = (CGFloat(i)-CGFloat(lines.count-1)/2) * 5
                index(.line(tracks.count), points[a], points[b])
                tracks.append(Track(a: a, b: b, line: line, offset: offset))
            }
        }
        self.tracks = tracks
        grid = buckets
        termini = ends
        hubOrder = graph.stations.indices.sorted { graph.stationStops[$0].count > graph.stationStops[$1].count }
        var outside: [Int: Transfer] = [:]
        for edge in graph.transfers where edge.kind == .outOfStation {
            let station = graph.stops[edge.from].station
            if outside[station] == nil { outside[station] = edge }
        }
        self.outside = outside
    }

    private static func range(_ x: CGFloat, _ y: CGFloat) -> ClosedRange<Int> {
        func cell(_ value: CGFloat) -> Int { max(0, min(cells-1, Int(value * CGFloat(cells)))) }
        return cell(min(x,y))...cell(max(x,y))
    }

    public func hit(_ point: CGPoint, camera: MapCamera, size: CGSize) -> MapHit? {
        let target = camera.world(point, size: size)
        let radius = min(18, max(7, camera.scale/190))
        let reach = (radius + 4) / camera.scale
        var bestStation: Int?, bestLine: Int?
        var stationDistance = radius, lineDistance: CGFloat = 9
        for col in Self.range(target.x-reach, target.x+reach) {
            for row in Self.range(target.y-reach, target.y+reach) {
                for item in grid[row * Self.cells + col, default: []] {
                    switch item {
                    case .station(let id):
                        let p = camera.screen(points[id], size: size)
                        let length = hypot(p.x-point.x, p.y-point.y)
                        if length < stationDistance { stationDistance = length; bestStation = id }
                    case .line(let index):
                        let track = tracks[index]
                        let (u,v) = track.endpoints(in: self, camera: camera, size: size)
                        let dx = v.x-u.x, dy = v.y-u.y
                        let t = min(1, max(0, ((point.x-u.x)*dx+(point.y-u.y)*dy) / max(1, dx*dx+dy*dy)))
                        let length = hypot(u.x+t*dx-point.x, u.y+t*dy-point.y)
                        if length < lineDistance { lineDistance = length; bestLine = track.line }
                    }
                }
            }
        }
        if let bestStation { return .station(bestStation) }
        return bestLine.map(MapHit.line)
    }

    public func fit(_ ids: [Int], size: CGSize) -> MapCamera {
        if ids.isEmpty {
            let hubs = hubOrder.prefix(max(1, hubOrder.count/12))
            let m = CGFloat(hubs.count)
            let center = CGPoint(x: hubs.reduce(0) { $0 + points[$1].x }/m,
                                 y: hubs.reduce(0) { $0 + points[$1].y }/m)
            return MapCamera(center: center, scale: max(950, min(size.width, size.height) * 5.2))
        }
        var left = points[ids[0]].x, right = left
        var top = points[ids[0]].y, bottom = top
        for id in ids {
            let p = points[id]
            left = min(left, p.x)
            right = max(right, p.x)
            top = min(top, p.y)
            bottom = max(bottom, p.y)
        }
        let width = max(70, size.width - min(116, size.width * 0.26))
        let height = max(45, size.height - min(154, size.height * 0.46))
        let scale = min(width/max(0.038, right-left), height/max(0.035, bottom-top))
        let magnification = ids.count == 1 ? 4900 : min(9000, max(240, scale))
        // Leave space for the 36 pt control rail and the station ring in narrow split views.
        let rightInset = (size.width - (right-left)*magnification)/2
        let shift = size.height >= 206 && ids.count > 1 ? max(0, min(16, 57-rightInset)) : 0
        return MapCamera(center: CGPoint(x: (left+right)/2 + shift/magnification, y: (top+bottom)/2 - 12/magnification),
                         scale: magnification)
    }
}
