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
    @State private var container = CGSize.zero

    private func posture(_ geometry: GeometryProxy) -> FoldPostureContext {
        #if DEBUG
        if let name = ProcessInfo.processInfo.environment["METRO_TEST_POSTURE"],
           let mode = FoldPostureContext.Posture(rawValue: name) {
            return FoldPostureContext(simulating: mode, in: geometry.size)
        }
        #endif
        let keyboard = geometry.size.width == container.width ? max(0, container.height-geometry.size.height) : 0
        return FoldPostureContext(geometry, keyboardInset: keyboard)
    }

    var body: some View {
        GeometryReader { geometry in
            let context = posture(geometry)
            let size = context.bounds.size
            let compact = context.posture == .compact
            let meeting = model.mode == .meetup
            let top = context.posture == .expanded && meeting && model.meeting != nil &&
                model.page == nil && size.height > 480 && type <= .xLarge
            let stops = context.sheetStops
            let desired = model.page == nil ? stops[model.sheet] : inspectorHeight(size.height)
            let height = min(stops[2], max(stops[0], desired-drag))
            let parts = context.regions(sheet: height, meetup: meeting, header: top ? headerHeight : 0)
            let map = parts.map
            let safe = geometry.safeAreaInsets
            let overflow = EdgeInsets(top: map.minY == 0 ? safe.top : 0,
                                      leading: map.minX == 0 ? safe.leading : 0,
                                      bottom: map.maxY == geometry.size.height ? min(40, safe.bottom) : 0,
                                      trailing: map.maxX == geometry.size.width ? safe.trailing : 0)
            ZStack(alignment: .topLeading) {
                Color.panel
                    .frame(width: geometry.size.width+geometry.safeAreaInsets.trailing-parts.panel.minX,
                           height: parts.panel.height + (parts.panel.maxY < context.bounds.maxY ? 0 : safe.bottom))
                    .offset(x: parts.panel.minX, y: parts.panel.minY)
                    .allowsHitTesting(false)
                NetworkViewport(size: map.size, compact: compact, dashboard: top, overflow: overflow)
                    .frame(width: map.width, height: map.height)
                    .offset(x: map.minX, y: map.minY)
                VStack(spacing: 0) {
                    if context.usesSheet { handle(stops) }
                    ZStack(alignment: .top) {
                        planner(width: parts.panel.width, context: context, dashboard: top)
                            .opacity(model.page == nil ? 1 : 0)
                            .accessibilityHidden(model.page != nil)
                            .allowsHitTesting(model.page == nil)
                        if let page = model.page {
                            Inspector(page: page, width: parts.panel.width)
                                .transition(.opacity)
                        }
                    }
                    .animation(reduced ? .easeOut(duration: 0.18) : nil, value: model.page)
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
            .onChange(of: [model.origin, model.destination]) {
                if compact && type.isAccessibilitySize && model.origin != nil && model.destination != nil {
                    model.sheet = 2
                }
            }
            .onChange(of: context, initial: true) {
                let report = "\(context.posture) safe=\(context.bounds) band=\(context.exclusion) map=\(parts.map) panel=\(parts.panel) insets=\(geometry.safeAreaInsets)"
                Logger(subsystem: "MetroOffline", category: "Posture").info("\(report, privacy: .public)")
                #if DEBUG
                if ProcessInfo.processInfo.environment["METRO_OFFLINE_AUDIT"] != nil {
                    let camera = model.camera
                    let state = "\(context.posture) center=\(camera.center) scale=\(camera.scale)"
                    Logger(subsystem: "MetroOffline", category: "Posture").notice("\(state, privacy: .public)")
                }
                #endif
            }
        }
        .background {
            Color.clear
                .onGeometryChange(for: CGSize.self, of: { $0.size }) { container = $0 }
                .ignoresSafeArea(.keyboard)
        }
    }

    private func inspectorHeight(_ height: CGFloat) -> CGFloat {
        switch model.page {
        case .search where model.activeField != nil: height * (type.isAccessibilitySize ? 0.81 : 0.72)
        case .line where model.activeField != nil && type.isAccessibilitySize: height*0.81
        case .station, .line: height*0.62
        default: height*0.87
        }
    }

    private func handle(_ stops: [CGFloat]) -> some View {
        Capsule().fill(Color.faint.opacity(0.48)).frame(width: 36, height: 4)
            .frame(maxWidth: .infinity, minHeight: 22)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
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
            .accessibilityElement()
            .accessibilityLabel("调整面板高度")
            .accessibilityIdentifier("sheetGrip")
            .accessibilityAdjustableAction { direction in
                model.sheet = min(2, max(0, model.sheet + (direction == .increment ? 1 : -1)))
            }
    }

    private func planner(width: CGFloat, context: FoldPostureContext, dashboard: Bool) -> some View {
        let gutter: CGFloat = width < 400 ? 9 : 14
        let compact = context.posture == .compact
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if model.mode != .meetup && (compact || model.trip == nil) { ModeBar() }
                if let message = model.message {
                    Tag(.insufficient, message)
                }
                let advisories = model.advisories
                if !advisories.isEmpty { AdvisoryBar(notices: advisories) }
                if model.mode == .meetup {
                    MeetupPanel(width: width-2*gutter, dashboard: dashboard)
                } else {
                    RoutePanel(width: width-2*gutter, compact: compact)
                }
            }
            .frame(width: width-2*gutter, alignment: .leading)
            .padding(.horizontal, gutter)
            .padding(.top, context.usesSheet ? 0 : 10)
            .padding(.bottom, 20)
        }
        .modifier(RememberScroll(key: model.mode, endpoints: [model.origin, model.destination]))
        .accessibilityIdentifier("planner")
    }
}

/// A large viewport may fit the entire page. Its clamped offset must not erase the reader's position.
struct RememberScroll<Key: Hashable>: ViewModifier {
    let key: Key
    var endpoints: [Int?] = []
    @State private var position = ScrollPosition()
    @State private var saved: [Key: CGFloat] = [:]

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollPhaseChange { old, new, context in
                if new == .idle && old != .animating {
                    saved[key] = max(0, context.geometry.contentOffset.y)
                }
            }
            .onScrollGeometryChange(for: CGSize.self, of: { $0.containerSize }) { _, _ in
                if let offset = saved[key] { position.scrollTo(y: offset) }
            }
            .onChange(of: key) { position.scrollTo(y: saved[key] ?? 0) }
            .onChange(of: endpoints) {
                saved.removeAll()
                position.scrollTo(edge: .top)
            }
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
    let overflow: EdgeInsets
    @State private var legend = CGRect.zero
    @State private var buttons = CGRect.zero
    @State private var banner = CGRect.zero

    private var animation: Animation? {
        reduced ? nil : .spring(response: 0.42, dampingFraction: 0.94)
    }

    var body: some View {
        @Bindable var session = model
        let content = model.content
        ZStack {
            TransitMap(layout: model.map, content: content, camera: $session.camera,
                       excluded: [banner, legend, buttons], overflow: overflow) { hit in
                withAnimation(animation) { model.show(hit) }
            }
            .animation(animation, value: content.summary)
            VStack(alignment: .leading, spacing: 0) {
                if !dashboard && size.height > 100 {
                    status
                        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("network")) }) { banner = $0 }
                        .onDisappear { banner = .zero }
                }
                Spacer(minLength: 0)
                HStack(alignment: .bottom, spacing: 6) {
                    if size.height > 175 && type <= .xxLarge {
                        key
                            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("network")) }) { legend = $0 }
                            .onDisappear { legend = .zero }
                    }
                    Spacer(minLength: 0)
                    if size.height >= 86 {
                        controls
                            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("network")) }) { buttons = $0 }
                            .onDisappear { buttons = .zero }
                    }
                }
            }
            .padding(.horizontal, 9).padding(.vertical, 7)
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .coordinateSpace(name: "network")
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
                        Text("离线模式 · \(g.name)地铁 v\(stamp) · 已验签").fixedSize()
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
            } else if let edge = trip.outsideApproach(g) {
                let line = g.lines[g.stops[edge.from].line]
                Button { model.show(.station(trip.origin)) } label: {
                    Tag(.outside, "从\(line.name)出站换乘 · 步行约\(span(model.profile.travel.walkTime(edge)))")
                }
            }
        }
    }
}

struct Inspector: View {
    @Environment(\.dynamicTypeSize) var type
    @Environment(MetroSession.self) var model
    let page: Page
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if case .search(let field) = page {
                SearchPanel(field: field, width: width - 24)
            } else {
                HStack(spacing: 4) {
                    SymbolButton("chevron.left", "返回") { model.back() }.accessibilityIdentifier("back")
                    Text(title).font(.station)
                    Spacer()
                    if case .station = page, !type.isAccessibilitySize { CalendarButton() }
                    if model.stack.count > 1 {
                        SymbolButton("xmark", "关闭") { model.stack.removeAll(); model.camera = MapCamera() }
                    }
                }
                .padding(.horizontal, 6).padding(.vertical, 2)
                if case .line = page, let field = model.activeField {
                    PickerHint(field: field).padding(.horizontal, 12).padding(.bottom, 8)
                }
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
                .modifier(RememberScroll(key: page))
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
