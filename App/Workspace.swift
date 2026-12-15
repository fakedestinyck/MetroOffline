import SwiftUI
import MetroCore
import MetroMapUI
import MetroRouting
import os

struct Workspace: View {
    @Environment(MetroSession.self) private var model
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduced
    @GestureState private var drag: CGFloat = 0
    @State private var headerHeight: CGFloat = 96
    @State private var scroll = ScrollPosition()
    @State private var offsets: [PlannerMode: CGFloat] = [:]
    @State private var offset: CGFloat = 0

    private func posture(_ geometry: GeometryProxy) -> FoldPostureContext {
        #if DEBUG
        let size = geometry.size
        switch ProcessInfo.processInfo.environment["METRO_TEST_POSTURE"] {
        case "tabletop":
            return FoldPostureContext(size: size, division: CGRect(x: 0, y: size.height/2-14, width: size.width, height: 28))
        case "book":
            return FoldPostureContext(size: size, division: CGRect(x: size.width/2-14, y: 0, width: 28, height: size.height))
        default: break
        }
        #endif
        return FoldPostureContext(geometry)
    }

    var body: some View {
        GeometryReader { geometry in
            let context = posture(geometry)
            let size = context.bounds.size
            let compact = context.posture == .compact
            let meeting = model.mode == .meetup
            let top = context.posture == .expanded && meeting && model.meeting != nil &&
                model.page == nil && size.height > 480 && type <= .xLarge
            let stops = [min(120, size.height*0.35), size.height*0.59, size.height*0.88]
            let desired = model.page == nil ? stops[model.sheet] : inspectorHeight(size.height)
            let height = min(stops[2], max(stops[0], desired-drag))
            let parts = context.regions(sheet: height, meetup: meeting, header: top ? headerHeight : 0)
            ZStack(alignment: .topLeading) {
                Color.panel
                    .frame(width: geometry.size.width+geometry.safeAreaInsets.trailing-parts.panel.minX,
                           height: geometry.size.height+geometry.safeAreaInsets.bottom-parts.panel.minY)
                    .offset(x: parts.panel.minX, y: parts.panel.minY)
                    .allowsHitTesting(false)
                NetworkViewport(size: parts.map.size, compact: compact, dashboard: top)
                    .placed(in: parts.map)
                VStack(spacing: 0) {
                    if compact { handle(stops) }
                    ZStack(alignment: .top) {
                        planner(width: parts.panel.width, compact: compact, dashboard: top)
                            .opacity(model.page == nil ? 1 : 0)
                            .accessibilityHidden(model.page != nil)
                            .allowsHitTesting(model.page == nil)
                        if let page = model.page {
                            Inspector(page: page, width: parts.panel.width)
                        }
                    }
                }
                .background(Color.panel)
                .overlay(alignment: .top) { Rule() }
                .placed(in: parts.panel)
                if top {
                    MeetupHeader(width: size.width)
                        .frame(width: size.width)
                        .background(Color.panel)
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { headerHeight = $0 }
                        .offset(x: context.bounds.minX, y: context.bounds.minY)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .background(Color.paper.ignoresSafeArea())
            .onChange(of: context, initial: true) {
                let report = "\(context.posture) safe=\(context.bounds) band=\(context.exclusion) map=\(parts.map) panel=\(parts.panel) insets=\(geometry.safeAreaInsets)"
                Logger(subsystem: "MetroOffline", category: "Posture").info("\(report, privacy: .public)")
            }
            .onChange(of: context.posture) {
                let retained = offset
                Task { @MainActor in
                    await Task.yield()
                    scroll.scrollTo(y: retained)
                }
            }
        }
    }

    private func inspectorHeight(_ height: CGFloat) -> CGFloat {
        switch model.page {
        case .station, .line: height*0.62
        default: height*0.87
        }
    }

    private func handle(_ stops: [CGFloat]) -> some View {
        Capsule().fill(Color.faint.opacity(0.48)).frame(width: 36, height: 4)
            .frame(maxWidth: .infinity, minHeight: 22)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 3)
                .updating($drag) { value, state, _ in state = value.translation.height }
                .onEnded { value in
                    withAnimation(reduced ? .easeOut(duration: 0.18) : .spring(response: 0.36, dampingFraction: 0.84)) {
                        if model.page != nil {
                            if value.predictedEndTranslation.height > 90 { model.back() }
                        } else {
                            let target = stops[model.sheet]-value.predictedEndTranslation.height
                            model.sheet = stops.indices.min { abs(stops[$0]-target) < abs(stops[$1]-target) }!
                        }
                    }
                })
            .onTapGesture {
                withAnimation(reduced ? .easeOut(duration: 0.18) : .spring(response: 0.28, dampingFraction: 1)) {
                    if model.page == nil { model.sheet = (model.sheet+1)%3 }
                    else { model.back() }
                }
            }
            .accessibilityLabel("调整面板高度")
            .accessibilityIdentifier("sheetGrip")
            .accessibilityAdjustableAction { direction in
                model.sheet = min(2, max(0, model.sheet + (direction == .increment ? 1 : -1)))
            }
    }

    private func planner(width: CGFloat, compact: Bool, dashboard: Bool) -> some View {
        let gutter: CGFloat = width < 400 ? 9 : 14
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if !dashboard && (compact || model.trip == nil || model.mode == .meetup) { ModeBar() }
                if let message = model.message {
                    Tag(.insufficient, message)
                }
                if model.mode == .meetup {
                    MeetupPanel(width: width-2*gutter, dashboard: dashboard)
                } else {
                    RoutePanel(width: width-2*gutter, compact: compact)
                }
            }
            .padding(.horizontal, gutter)
            .padding(.top, compact ? 0 : 10)
            .padding(.bottom, 20)
        }
        .scrollPosition($scroll)
        .onScrollGeometryChange(for: CGFloat.self, of: { max(0, $0.contentOffset.y) }) { _, value in offset = value }
        .onChange(of: model.mode) { old, new in
            offsets[old] = offset
            scroll.scrollTo(y: offsets[new] ?? 0)
        }
        .onChange(of: model.origin) { scroll.scrollTo(edge: .top) }
        .onChange(of: model.destination) { scroll.scrollTo(edge: .top) }
        .accessibilityIdentifier("planner")
    }
}

private extension View {
    func placed(in area: CGRect) -> some View {
        frame(width: area.width, height: area.height, alignment: .topLeading)
            .clipped().contentShape(Rectangle()).offset(x: area.minX, y: area.minY)
    }
}

extension MetroSession {
    func back() {
        if case .station = page { camera = MapCamera() }
        if case .line = page { camera = MapCamera() }
        stack.removeLast()
    }
}

struct ModeBar: View {
    @Environment(MetroSession.self) var model
    @Environment(\.dynamicTypeSize) var type

    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
        layout {
            ForEach(PlannerMode.allCases, id: \.self) { mode in
                let active = model.mode == mode
                Button {
                    model.mode = mode
                    model.sheet = 1
                } label: {
                    Text(mode == .last && active && type <= .large ? "末班车最晚出发" : mode.rawValue)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(active ? Color.card : .subInk)
                        .frame(maxWidth: .infinity, minHeight: 29)
                        .background(active ? Color.selectedBorder : .clear, in: .rect(cornerRadius: 8))
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(mode.rawValue)
                .accessibilityIdentifier("mode." + mode.rawValue)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.faint.opacity(0.13), in: .rect(cornerRadius: 10))
        .sensoryFeedback(.selection, trigger: model.mode)
    }
}

private struct NetworkViewport: View {
    @Environment(MetroSession.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var type
    let size: CGSize
    let compact: Bool
    let dashboard: Bool

    private var animation: Animation? {
        reduced ? nil : .spring(response: 0.42, dampingFraction: 0.94)
    }

    var body: some View {
        @Bindable var session = model
        let content = model.content
        ZStack {
            TransitMap(layout: model.map, content: content, camera: $session.camera) { hit in
                withAnimation(animation) { model.show(hit) }
            }
            .animation(animation, value: content.summary)
            VStack(alignment: .leading, spacing: 0) {
                if !dashboard && size.height > 100 {
                    status
                }
                Spacer(minLength: 0)
                HStack(alignment: .bottom, spacing: 6) {
                    if size.height > 175 && type <= .xxLarge {
                        key
                    }
                    Spacer(minLength: 0)
                    if size.height >= 86 {
                        controls
                    }
                }
            }
            .padding(.horizontal, 9).padding(.vertical, 7)
        }
    }

    private var status: some View {
        let g = model.graph
        let version = String(g.version)
        let stamp = String(version.prefix(4)) + "." + String(version.dropFirst(4).prefix(2))
        return HStack(spacing: 5) {
            Button { model.stack.append(.settings) } label: {
                HStack(spacing: 5) {
                    Circle().fill(Color.confirmed).frame(width: 6, height: 6)
                    ViewThatFits(in: .horizontal) {
                        Text("离线模式 · \(g.name)地铁 v\(stamp)（已验签）").fixedSize()
                        Text("离线 · \(g.name) v\(stamp)").fixedSize()
                        Text(g.name).fixedSize()
                    }
                }
                .font(.meta)
            }
            .accessibilityIdentifier("packInfo")
            Spacer(minLength: 0)
            if size.width > 255 || type <= .large { CalendarButton() }
        }
        .padding(.horizontal, 11).padding(.vertical, 2)
        .background(Color.card.opacity(0.94), in: Capsule())
        .shadow(color: .black.opacity(0.065), radius: 8, y: 3)
    }

    private var controls: some View {
        VStack(spacing: 0) {
            if model.page == nil {
                SymbolButton("magnifyingglass", "搜索车站或线路") { model.search(.explore) }
                    .accessibilityIdentifier("explore")
            }
            if size.height >= 206 {
                SymbolButton("scope", "显示全程") { withAnimation(animation) { model.camera = MapCamera() } }
                    .accessibilityIdentifier("fitMap")
                if !compact || model.page == nil && model.trip == nil {
                    Rule().frame(width: 23)
                    SymbolButton("plus", "放大地图") { zoom(1.55) }
                    SymbolButton("minus", "缩小地图") { zoom(1/1.55) }
                }
            }
        }
        .background(Color.card.opacity(0.95), in: .rect(cornerRadius: 12))
        .shadow(color: .black.opacity(0.08), radius: 9, y: 3)
    }

    private func zoom(_ ratio: CGFloat) {
        let start = model.camera.scale == 0 ? model.map.fit(model.content.focus, size: size) : model.camera
        withAnimation(animation) {
            model.camera = start.zoom(ratio, at: CGPoint(x: size.width/2, y: size.height/2), size: size)
        }
    }

    @ViewBuilder private var key: some View {
        if model.page == nil && model.mode != .meetup, let trip = model.trip {
            let g = model.graph
            if let ride = trip.rides.first(where: { g.patterns[$0.pattern].kind == .cutoff }) {
                let pattern = g.patterns[ride.pattern]
                VStack(alignment: .leading, spacing: 5) {
                    Label(pattern.direction + " 清客", systemImage: "arrow.uturn.right.circle.fill")
                        .foregroundStyle(Color.special)
                    Text("实线乘车 · 虚线至清客终点").foregroundStyle(Color.subInk)
                }
                .font(.meta).padding(8)
                .background(Color.card.opacity(0.94), in: .rect(cornerRadius: 9))
            } else if let entrance = trip.rides.first?.from,
                      let edge = g.incoming[entrance].map({g.transfers[$0]}).first(where: { $0.kind == .outOfStation }) {
                let line = g.lines[g.stops[edge.from].line]
                Button { model.show(.station(trip.origin)) } label: {
                    Tag(.outside, "从\(line.name)出站换乘 · 步行约\(span(model.profile.travel.personalWalks[edge.key] ?? edge.walk))")
                }
            }
        }
    }
}

struct Inspector: View {
    @Environment(MetroSession.self) var model
    let page: Page
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if case .search(let field) = page {
                SearchPanel(field: field)
            } else {
                HStack(spacing: 4) {
                    SymbolButton("chevron.left", "返回") { model.back() }.accessibilityIdentifier("back")
                    Text(title).font(.station)
                    Spacer()
                    if case .station = page { CalendarButton() }
                    if model.stack.count > 1 {
                        SymbolButton("xmark", "关闭") { model.stack.removeAll(); model.camera = MapCamera() }
                    }
                }
                .padding(.horizontal, 6).padding(.vertical, 2)
                ScrollView {
                    let inner = width - 24
                    Group {
                        switch page {
                        case .station(let id): StationPanel(station: model.graph.stations[id], width: inner)
                        case .line(let id): LinePanel(line: model.graph.lines[id])
                        case .settings: SettingsPanel()
                        case .dinner: DinnerEditor()
                        case .candidates: CandidateList()
                        case .search: EmptyView()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.bottom, 20)
                }
                .id(page)
                .scrollDismissesKeyboard(.interactively)
                .accessibilityIdentifier("inspector")
            }
        }
    }

    private var title: String {
        switch page {
        case .station(let id): model.graph.stations[id].name
        case .line(let id): model.graph.lines[id].name
        case .settings: "出行与离线设置"
        case .dinner: "约见安排"
        case .candidates: "候选站 · \(model.meetings.count)"
        case .search(let field): field.rawValue
        }
    }
}
