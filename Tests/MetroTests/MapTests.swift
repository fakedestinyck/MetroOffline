import CoreGraphics
import MetroCore
@testable import MetroMapUI
import SwiftUI
import Testing

@Suite struct MapTests {
    let size = CGSize(width: 480, height: 420)

    @Test func zoomKeepsTouchAndPanIsOneToOne() {
        let initial = MapCamera(center: CGPoint(x: 0.49, y: 0.32), scale: 2200)
        let anchor = CGPoint(x: 100, y: 92)
        let world = initial.world(anchor, size: size)
        let camera = initial.zoom(2.5, at: anchor, size: size).pan(CGSize(width: 88, height: -13))
        let projected = camera.screen(world, size: size)
        #expect(abs(projected.x-188) < 0.001)
        #expect(abs(projected.y-79) < 0.001)
        #expect(camera.scale == 5500)
    }

    @Test func allStationCenters() throws {
        let layout = MapLayout(graph: try shanghai.get())
        #expect(layout.tracks.count * 2 == layout.graph.segments.count)
        for id in layout.points.indices {
            let camera = layout.fit([id], size: size)
            let center = camera.screen(layout.points[id], size: size)
            #expect(layout.hit(center, camera: camera, size: size) == .station(id))
        }
    }

    @Test func separateParallelLines() throws {
        let layout = MapLayout(graph: try shanghai.get())
        let tracks = layout.tracks.filter { $0.offset != 0 }
        let shared = Dictionary(grouping: tracks) { [$0.a, $0.b] }
        #expect(shared.count >= 8)
        for group in shared.values {
            let camera = layout.fit([group[0].a, group[0].b], size: size)
            for track in group {
                let (u,v) = track.endpoints(in: layout, camera: camera, size: size)
                let mid = CGPoint(x: (u.x+v.x)/2, y: (u.y+v.y)/2)
                #expect(layout.hit(mid, camera: camera, size: size) == .line(track.line))
            }
        }
    }

    @Test func mapOverlaysFit() throws {
        let r = try testRouter()
        let map = MapLayout(graph: r.graph)
        let trips = try r.plans("上海火车站","上海财经大学").all
        let branch = try #require(trips.first { $0.lineCodes(r.graph) == ["4","12","18"] })
        let content = MapContent.route(branch, in: map)
        #expect(content.traces.contains { $0.dashed && $0.secondary })
        #expect(content.pins.contains { $0.style == .alert })
        #expect(content.outside.contains(branch.origin))
        for viewport in [size, CGSize(width: 338, height: 276), CGSize(width: 810, height: 340)] {
            let camera = map.fit(content.focus, size: viewport)
            for id in content.focus {
                let point = camera.screen(map.points[id], size: viewport)
                #expect(CGRect(origin: .zero, size: viewport).contains(point))
            }
        }
    }

    @MainActor @Test func renderCanvas() throws {
        let r = try testRouter()
        let map = MapLayout(graph: r.graph)
        let plans = try r.plans("中科路","上海财经大学")
        let route = try #require(plans.frontier.first)
        let content = MapContent.route(route, in: map)
        let canvas = TransitMap(layout: map, content: content, camera: .constant(MapCamera())) { _ in }
            .frame(width: 390, height: 370)
        let bitmap = try #require(ImageRenderer(content: canvas).cgImage)
        #expect(bitmap.width == 390 && bitmap.height == 370)
    }
}
