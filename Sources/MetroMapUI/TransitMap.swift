import SwiftUI
import MetroCore

public extension Color {
    init(metroHex hex: String) {
        let rgb = UInt32(hex, radix: 16)!
        self.init(.sRGB, red: Double(rgb >> 16)/255, green: Double((rgb >> 8) & 255)/255, blue: Double(rgb & 255)/255)
    }
}

public struct TransitMap: View {
    public let layout: MapLayout
    public let content: MapContent
    private let excluded: [CGRect]
    private let overflow: EdgeInsets
    @Binding private var camera: MapCamera
    private let picked: (MapHit) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var start: MapCamera?
    @ScaledMetric(relativeTo: .caption) private var fontSize = 11.0

    public init(layout: MapLayout, content: MapContent, camera: Binding<MapCamera>,
                excluded: [CGRect] = [], overflow: EdgeInsets = EdgeInsets(), picked: @escaping (MapHit) -> Void) {
        self.layout = layout
        self.content = content
        _camera = camera
        self.excluded = excluded
        self.overflow = overflow
        self.picked = picked
    }

    public var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let position = camera.scale == 0 ? layout.fit(content.focus, size: size) : camera
            let extent = CGRect(x: -overflow.leading, y: -overflow.top,
                                width: size.width+overflow.leading+overflow.trailing,
                                height: size.height+overflow.top+overflow.bottom)
            MapSurface(layout: layout, content: content, camera: position, dark: scheme == .dark,
                       fontSize: min(19, fontSize), size: size, extent: extent, excluded: excluded)
                .frame(width: extent.width, height: extent.height)
                .clipped()
                .transaction { if reduced { $0.animation = nil } }
                .id(reduced ? content.summary : "")
                .transition(.opacity)
                .animation(reduced ? .easeOut(duration: 0.18) : nil, value: reduced ? content.summary : "")
                .offset(x: extent.minX, y: extent.minY)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .contentShape(Rectangle())
                .gesture(movement(position, size))
                .simultaneousGesture(taps(position, size))
                .accessibilityElement()
                .accessibilityIdentifier("transitMap")
                .accessibilityLabel(content.summary)
                .accessibilityValue("缩放 \(Int(position.scale))")
                .accessibilityAdjustableAction { direction in
                    zoom(position, factor: direction == .increment ? 1.5 : 0.67,
                         anchor: CGPoint(x: size.width/2, y: size.height/2), size: size)
                }
                .accessibilityAction(named: "显示全程") { camera = MapCamera() }
        }
    }

    private func movement(_ position: MapCamera, _ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4).simultaneously(with: MagnifyGesture())
            .onChanged { value in
                if start == nil { start = position }
                var next = start!
                if let pinch = value.second {
                    let point = CGPoint(x: pinch.startAnchor.x * size.width, y: pinch.startAnchor.y * size.height)
                    next = next.zoom(pinch.magnification, at: point, size: size)
                }
                if let drag = value.first { next = next.pan(drag.translation) }
                camera = next
            }
            .onEnded { value in
                start = nil
                if !reduced, value.second == nil, let pan = value.first {
                    let travel = CGSize(width: (pan.predictedEndTranslation.width - pan.translation.width)*0.72,
                                        height: (pan.predictedEndTranslation.height - pan.translation.height)*0.72)
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                        camera = camera.pan(travel)
                    }
                }
            }
    }

    private func taps(_ position: MapCamera, _ size: CGSize) -> some Gesture {
        SpatialTapGesture(count: 2).exclusively(before: SpatialTapGesture())
            .onEnded { value in
                switch value {
                case .first(let tap):
                    zoom(position, factor: 1.9, anchor: tap.location, size: size)
                case .second(let tap):
                    if let hit = layout.hit(tap.location, camera: position, size: size) { picked(hit) }
                }
            }
    }

    private func zoom(_ current: MapCamera, factor: CGFloat, anchor: CGPoint, size: CGSize) {
        withAnimation(reduced ? nil : .spring(response: 0.28, dampingFraction: 1)) {
            camera = current.zoom(factor, at: anchor, size: size)
        }
    }
}

private struct MapSurface: View, Animatable {
    let layout: MapLayout
    let content: MapContent
    nonisolated var camera: MapCamera
    let dark: Bool
    let fontSize: CGFloat
    let size: CGSize
    let extent: CGRect
    let excluded: [CGRect]

    nonisolated var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(camera.scale, .init(camera.center.x, camera.center.y)) }
        set {
            camera.scale = newValue.first
            camera.center = CGPoint(x: newValue.second.first, y: newValue.second.second)
        }
    }

    var body: some View {
        Canvas(opaque: true) { context, _ in
            context.translateBy(x: -extent.minX, y: -extent.minY)
            let chart = Chart(layout: layout, content: content, camera: camera,
                              dark: dark, fontSize: fontSize, size: size, bounds: extent, excluded: excluded)
            chart.draw(&context)
        }
    }
}

private struct Chart {
    let layout: MapLayout
    let content: MapContent
    let camera: MapCamera
    let dark: Bool
    let fontSize: CGFloat
    let size: CGSize
    let bounds: CGRect
    let excluded: [CGRect]
    var graph: TransitGraphSnapshot { layout.graph }
    var foreground: Color { Color(metroHex: dark ? "F3F5F8" : "121417") }
    var background: Color { Color(metroHex: dark ? "0B0D11" : "F3F2EE") }
    var subdued: Bool { !content.traces.isEmpty || !content.highlight.isEmpty }
    var opacity: Double { dark ? 0.16 : 0.18 }

    func point(_ station: Int) -> CGPoint { camera.screen(layout.points[station], size: size) }

    func draw(_ context: inout GraphicsContext) {
        context.fill(Path(bounds), with: .color(background))
        var grid = Path()
        let origin = camera.screen(.zero, size: size)
        for x in stride(from: origin.x.truncatingRemainder(dividingBy: 44) - 132, to: bounds.maxX, by: 44) {
            grid.move(to: CGPoint(x: x, y: bounds.minY))
            grid.addLine(to: CGPoint(x: x, y: bounds.maxY))
        }
        for y in stride(from: origin.y.truncatingRemainder(dividingBy: 44) - 132, to: bounds.maxY, by: 44) {
            grid.move(to: CGPoint(x: bounds.minX, y: y))
            grid.addLine(to: CGPoint(x: bounds.maxX, y: y))
        }
        context.stroke(grid, with: .color(foreground.opacity(0.045)), lineWidth: 0.6)
        for water in graph.waterways {
            var path = Path()
            let points = water.points.map { camera.screen($0, size: size) }
            path.move(to: points[0])
            for (a, b) in zip(points, points.dropFirst()) {
                path.addQuadCurve(to: CGPoint(x: (a.x+b.x)/2, y: (a.y+b.y)/2), control: a)
            }
            path.addLine(to: points.last!)
            let thickness = water.width * min(3.2, max(0.45, camera.scale/1250))
            context.stroke(path, with: .color(Color(metroHex: dark ? "131B26" : "DFE8F0")), lineWidth: thickness)
        }
        let colors = graph.lines.map { Color(metroHex: $0.background) }
        var lines = [Path](repeating: Path(), count: graph.lines.count)
        let clip = bounds.insetBy(dx: -12, dy: -12)
        for track in layout.tracks {
            let (u, v) = track.endpoints(in: layout, camera: camera, size: size)
            if max(u.x,v.x) < clip.minX || min(u.x,v.x) > clip.maxX ||
                max(u.y,v.y) < clip.minY || min(u.y,v.y) > clip.maxY { continue }
            lines[track.line].move(to: u)
            lines[track.line].addLine(to: v)
        }
        let thickness = max(1.5, min(4.2, camera.scale / 540))
        for id in lines.indices where !content.highlight.contains(id) {
            context.stroke(lines[id], with: .color(colors[id].opacity(subdued ? opacity : 0.96)),
                           style: StrokeStyle(lineWidth: thickness, lineCap: .round))
        }
        for id in content.highlight {
            context.stroke(lines[id], with: .color(colors[id]),
                           style: StrokeStyle(lineWidth: max(4, thickness + 1.1), lineCap: .round))
        }
        for trace in content.traces where trace.secondary { route(trace, colors: colors, context: &context) }
        for trace in content.traces where !trace.secondary { route(trace, colors: colors, context: &context) }
        let pinned = Set(content.pins.map(\.id))
        let cutoff = content.pins.first { $0.style == .alert }?.id
        let highlighted = content.stops.union(pinned)
        var labelIDs: [Int] = []
        for id in layout.hubOrder where clip.contains(point(id)) {
            let stops = graph.stationStops[id]
            let onLine = !content.highlight.isEmpty && stops.contains { content.highlight.contains(graph.stops[$0].line) }
            let active = highlighted.contains(id) || onLine
            let hub = stops.count > 1
            let p = point(id)
            let color = colors[graph.stops[stops.first!].line]
            if active || !subdued {
                if active || hub || camera.scale > 1050 {
                    let radius: CGFloat = pinned.contains(id) ? 7.5 : active ? 4.1 : hub ? (camera.scale > 1600 ? 4.3 : 2.5) : 2.75
                    let disk = Path(ellipseIn: CGRect(x: p.x-radius, y: p.y-radius, width: radius*2, height: radius*2))
                    context.fill(disk, with: .color(dark ? background : .white))
                    let stroke = id == cutoff ? Color(metroHex: dark ? "F97066" : "B42318") :
                        pinned.contains(id) || hub ? foreground : color
                    context.stroke(disk, with: .color(stroke),
                                   lineWidth: pinned.contains(id) ? 2.6 : 1.6)
                }
            }
            if !pinned.contains(id) && (onLine || (!subdued && (hub || layout.termini.contains(id) || camera.scale > 2150))
                || (subdued && camera.scale > 2500 && (hub || active))) {
                labelIDs.append(id)
            }
        }
        for id in content.outside {
            let p = point(id)
            var connection = Path()
            let q = CGPoint(x: p.x - 24, y: p.y)
            connection.move(to: p)
            connection.addLine(to: q)
            context.stroke(connection, with: .color(Color(metroHex: dark ? "FDBA8C" : "7A2E0E")),
                           style: StrokeStyle(lineWidth: 2.3, dash: [5, 4]))
            let second = Path(ellipseIn: CGRect(x: q.x-6, y: q.y-6, width: 12, height: 12))
            context.fill(second, with: .color(background))
            let line = content.outsideLines[id] ?? graph.stops[layout.outside[id]!.from].line
            context.stroke(second, with: .color(colors[line]), lineWidth: 2.2)
        }
        let viewport = CGRect(origin: .zero, size: size)
        if bounds != viewport {
            var edge = Path(bounds)
            edge.addRect(viewport)
            context.fill(edge, with: .color(background.opacity(0.62)), style: FillStyle(eoFill: true))
        }
        labels(labelIDs, context: &context)
    }

    func route(_ trace: Trace, colors: [Color], context: inout GraphicsContext) {
        let points = trace.stations.map(point)
        var path = Path()
        path.addLines(points)
        let ink = colors[trace.line].opacity(trace.secondary ? 0.42 : 1)
        context.stroke(path, with: .color(ink),
                       style: StrokeStyle(lineWidth: trace.secondary ? 3.4 : 6.1, lineCap: .round,
                                          lineJoin: .round, dash: trace.dashed ? [6,5] : []))
        guard !trace.secondary && !trace.dashed else { return }
        var previous: CGPoint?
        for (u, v) in zip(points, points.dropFirst()) {
            let distance = hypot(v.x-u.x, v.y-u.y)
            if distance < 26 { continue }
            let m = CGPoint(x: (u.x+v.x)/2, y: (u.y+v.y)/2)
            if let previous, hypot(previous.x-m.x, previous.y-m.y) < 76 { continue }
            previous = m
            let dx = (v.x-u.x)/distance, dy = (v.y-u.y)/distance
            var arrow = Path()
            arrow.addLines([CGPoint(x: m.x-dx*2-dy*2.5, y: m.y-dy*2+dx*2.5),
                            CGPoint(x: m.x+dx*1.5, y: m.y+dy*1.5),
                            CGPoint(x: m.x-dx*2+dy*2.5, y: m.y-dy*2-dx*2.5)])
            context.stroke(arrow, with: .color(Color(metroHex: graph.lines[trace.line].foreground).opacity(0.85)),
                           style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
    }
}

extension Chart {
    func labels(_ ids: [Int], context: inout GraphicsContext) {
        let safe = CGRect(origin: .zero, size: size).insetBy(dx: 8, dy: 8)
        var occupied = excluded.map { $0.insetBy(dx: -5, dy: -5) }
        for station in content.outside {
            let center = point(station)
            occupied.append(CGRect(x: center.x-33, y: center.y-8, width: 33, height: 16))
        }
        var labeled = Set<Int>()
        let markers = content.pins.map { pin in
            let p = point(pin.id)
            return CGRect(x: p.x-7, y: p.y-7, width: 14, height: 14)
        }
        let riding = content.stops.map { id in
            let p = point(id)
            return CGRect(x: p.x-6, y: p.y-6, width: 12, height: 12)
        }
        func place(_ p: CGPoint, width: CGFloat, height: CGFloat, gap: CGFloat, pin: Bool = false) -> CGRect? {
            let candidates = [
                CGPoint(x: p.x+gap, y: p.y-height/2), CGPoint(x: p.x-gap-width, y: p.y-height/2),
                CGPoint(x: p.x-width/2, y: p.y-gap-height), CGPoint(x: p.x-width/2, y: p.y+gap),
                CGPoint(x: p.x+gap, y: p.y-height-gap), CGPoint(x: p.x-gap-width, y: p.y+gap),
                CGPoint(x: p.x-gap-width, y: p.y-height-gap), CGPoint(x: p.x+gap, y: p.y+gap),
                CGPoint(x: p.x+gap, y: p.y-height/2-3), CGPoint(x: p.x-gap-width, y: p.y-height/2-3)
            ]
            var fallback: CGRect?
            for origin in candidates {
                let rect = CGRect(origin: origin, size: CGSize(width: width, height: height))
                guard safe.contains(rect), !occupied.contains(where: { $0.intersects(rect) }),
                      !markers.contains(where: { $0.intersects(rect) }) else { continue }
                if !riding.contains(where: { $0.intersects(rect) }) { return rect }
                if pin && fallback == nil { fallback = rect }
            }
            return fallback
        }
        for pin in content.pins where safe.contains(point(pin.id)) {
            if !labeled.insert(pin.id).inserted { continue }
            let fill: Color
            let ink: Color
            switch pin.style {
            case .endpoint: fill = Color(metroHex: "16191F"); ink = .white
            case .meeting: fill = Color(metroHex: "4ADE9B"); ink = Color(metroHex: "062618")
            case .alert:
                fill = Color(metroHex: dark ? "2E1A12" : "FFF1EB")
                ink = Color(metroHex: dark ? "FDBA8C" : "7A2E0E")
            case .change, .muted:
                fill = Color(metroHex: dark ? "1B1F26" : "FFFFFF").opacity(pin.style == .muted ? 0.84 : 0.97)
                ink = foreground.opacity(pin.style == .muted ? 0.76 : 1)
            }
            let title = context.resolve(Text(pin.title).font(.system(size: fontSize+1, weight: .bold))
                .monospacedDigit().foregroundStyle(ink))
            let detail = context.resolve(Text(pin.subtitle).font(.system(size: fontSize-0.5, weight: .semibold))
                .monospacedDigit().foregroundStyle(ink.opacity(0.8)))
            let room = CGSize(width: max(95, min(210, size.width - 32)), height: 100)
            let titleSize = title.measure(in: room)
            let subSize = pin.subtitle.isEmpty ? .zero : detail.measure(in: room)
            let full = place(point(pin.id), width: max(titleSize.width, subSize.width).rounded(.up)+16,
                             height: (titleSize.height+subSize.height).rounded(.up)+11, gap: 12,
                             pin: pin.style != .muted)
            guard let rect = full ?? place(point(pin.id), width: titleSize.width.rounded(.up)+16,
                                           height: titleSize.height.rounded(.up)+9, gap: 12) else { continue }
            occupied.append(rect.insetBy(dx: -4, dy: -4))
            let shape = Path(roundedRect: rect, cornerRadius: 8, style: .continuous)
            context.fill(shape, with: .color(fill))
            context.stroke(shape, with: .color(foreground.opacity(0.13)), lineWidth: 0.7)
            context.draw(title, in: CGRect(x: rect.minX+8, y: rect.minY+5, width: rect.width-16, height: titleSize.height+1))
            if full != nil && !pin.subtitle.isEmpty {
                context.draw(detail, in: CGRect(x: rect.minX+8, y: rect.minY+6+titleSize.height,
                                               width: rect.width-16, height: subSize.height+1))
            }
        }
        for id in ids {
            let node = graph.stations[id]
            let hub = graph.stationStops[id].count > 1
            let emphasis = content.highlight.contains { line in
                graph.stationStops[id].contains { graph.stops[$0].line == line }
            }
            if camera.scale < 920 && !emphasis && graph.stationStops[id].count < 3 { continue }
            if subdued && !emphasis && !content.stops.contains(id) && camera.scale < 3300 { continue }
            let text = context.resolve(Text(node.name).font(.system(size: fontSize - (hub ? 0 : 1),
                                                weight: hub || emphasis ? .semibold : .medium))
                .foregroundStyle(foreground.opacity(subdued && !emphasis ? 0.64 : 0.93)))
            let textSize = text.measure(in: CGSize(width: 400, height: 50))
            guard let rect = place(point(id), width: textSize.width+4, height: textSize.height+1, gap: 7) else { continue }
            occupied.append(rect.insetBy(dx: -4, dy: -3))
            context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(background.opacity(0.9)))
            context.draw(text, at: CGPoint(x: rect.midX, y: rect.midY))
        }
    }
}
