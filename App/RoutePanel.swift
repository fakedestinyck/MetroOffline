import SwiftUI
import MetroCore
import MetroMapUI
import MetroRouting

struct RoutePanel: View {
    @Environment(MetroSession.self) var model
    @Environment(\.accessibilityReduceMotion) var reduced
    @Environment(\.dynamicTypeSize) var type
    let width: CGFloat
    let compact: Bool
    @State private var comparing = false

    var body: some View {
        if !compact && model.trip != nil { RouteHeader() }
        else { Endpoints(width: width) }
        if model.mode == .normal { RouteOptions() }
        if model.origin == nil || model.destination == nil {
            Shortcuts(width: width)
        } else if model.origin == model.destination {
            Text("已在目的地，无需乘车").font(.step).surface()
        } else if let trip = model.trip {
            if !compact { choices }
            RouteSummary(trip: trip, width: width, compact: compact)
            if compact {
                if let index = model.comparison {
                    Comparison(index: index, trip: model.trips[index], selected: trip)
                }
                choices.padding(.top, 16)
            }
            if let router = model.router {
                JourneyTimeline(router: router, trip: trip, width: width)
            }
        } else if let issue = model.routes?.issue {
            VStack(alignment: .leading, spacing: 8) {
                if issue == .noService {
                    Text("当前条件下没有可达路线").font(.station)
                } else {
                    Tag(.insufficient, "数据不足 · 无法确认")
                    Text(issue.rawValue).font(.step)
                }
                Button("检查线路和换乘设置") { model.stack.append(.settings) }
                    .font(.caption.bold()).foregroundStyle(Color.action)
            }
            .frame(maxWidth: .infinity, alignment: .leading).surface()
        } else if model.computing { ProgressView().frame(maxWidth: .infinity) }
    }

    @ViewBuilder private var choices: some View {
        if model.trips.count > 1 {
            if type.isAccessibilitySize {
                DisclosureGroup(isExpanded: $comparing) {
                    LazyVStack(spacing: 8) { options(width: width) }
                } label: {
                    Text("比较 \(model.trips.count) 条路线").font(.step)
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 8) {
                            let columns: CGFloat = width >= 570 && type <= .large && model.trips.count >= 3 ? 3 : 2
                            options(width: max(155, (width-8*(columns-1))/columns))
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned)
                    .scrollIndicators(.hidden)
                    .accessibilityIdentifier("routeChoices")
                    .onChange(of: model.selection, initial: true) {
                        withAnimation(reduced ? nil : .spring(response: 0.28, dampingFraction: 1)) {
                            proxy.scrollTo(model.selection, anchor: .leading)
                        }
                    }
                }
            }
        }
    }

    private func options(width: CGFloat) -> some View {
        let trips = model.trips
        return ForEach(model.routeOrder, id: \.self) { index in
            Choice(index: index, trip: trips[index], width: width).id(index)
        }
    }
}

private struct RouteHeader: View {
    @Environment(MetroSession.self) var model
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Button(model.name(model.origin, "起点")) { model.search(.origin) }
                    .accessibilityIdentifier("origin")
                SymbolButton("arrow.right", "互换起点和终点") {
                    (model.origin, model.destination) = (model.destination, model.origin)
                }.accessibilityIdentifier("swap")
                Button(model.name(model.destination, "终点")) { model.search(.destination) }
                    .accessibilityIdentifier("destination")
                Spacer(minLength: 0)
                SymbolButton("slider.horizontal.3", "出行与离线设置") { model.stack.append(.settings) }
                    .accessibilityIdentifier("settings")
            }
            .font(.station).multilineTextAlignment(.leading)
            HStack(spacing: 8) {
                Menu {
                    ForEach(PlannerMode.allCases, id: \.self) { mode in
                        Button(mode.rawValue) { model.mode = mode }
                            .accessibilityIdentifier("mode." + mode.rawValue)
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(model.mode.rawValue)
                        Image(systemName: "chevron.down").imageScale(.small)
                    }.foregroundStyle(Color.action)
                }.accessibilityIdentifier("changeMode")
                Text(model.calendarTitle + " · 换乘余量 +" + span(model.profile.travel.margin) +
                     (model.mode == .last ? " · 含停检缓冲" : ""))
                    .foregroundStyle(Color.subInk)
            }.font(.meta)
        }
        .padding(.horizontal, 3)
    }
}

private struct Endpoints: View {
    @Environment(MetroSession.self) var model
    @Environment(\.dynamicTypeSize) var type
    let width: CGFloat

    var body: some View {
        let origin = model.name(model.origin, "选择起点")
        let destination = model.name(model.destination, "选择终点")
        let single = CGFloat(origin.count+destination.count) * 16 + 110 <= width && type <= .xLarge
        HStack(spacing: 3) {
            if single {
                place(origin, isStart: true)
                swap
                place(destination, isStart: false)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    place(origin, isStart: true)
                    Rule()
                    place(destination, isStart: false)
                }
                swap
            }
            Spacer(minLength: 0)
            SymbolButton("slider.horizontal.3", "出行与离线设置") { model.stack.append(.settings) }
                .foregroundStyle(Color.subInk).accessibilityIdentifier("settings")
        }
        .padding(.leading, 10).padding(.trailing, 2).surface(padding: 2, radius: 11)
    }

    private var swap: some View {
        SymbolButton("arrow.left.arrow.right", "互换起点和终点") {
            (model.origin, model.destination) = (model.destination, model.origin)
        }
        .foregroundStyle(Color.faint).accessibilityIdentifier("swap")
    }

    private func place(_ name: String, isStart: Bool) -> some View {
        Button { model.search(isStart ? .origin : .destination) } label: {
            HStack(spacing: 7) {
                if isStart {
                    Circle().fill(Color.ink).frame(width: 7, height: 7)
                } else {
                    let color = model.trip?.rides.last.map { model.graph.lines[model.graph.stops[$0.to].line].background }
                    RoundedRectangle(cornerRadius: 2).fill(color.map { Color(metroHex: $0) } ?? Color.faint)
                        .frame(width: 8, height: 8)
                }
                Text(name).font(.station).multilineTextAlignment(.leading)
            }
            .frame(minHeight: 34).contentShape(Rectangle())
        }
        .accessibilityIdentifier(isStart ? "origin" : "destination")
        .accessibilityLabel((isStart ? "起点 " : "终点 ") + name)
    }
}

private struct RouteOptions: View {
    @Environment(MetroSession.self) var model

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ScrollView(.horizontal) {
                HStack(spacing: 5) {
                    ForEach(RouteTime.allCases, id: \.self) { time in
                        Button { model.routeTime = time } label: {
                            Text(time.rawValue).chip(active: model.routeTime == time)
                        }
                    }
                }
            }.scrollIndicators(.hidden)
            ViewThatFits(in: .horizontal) {
                HStack { options }
                VStack(alignment: .leading, spacing: 3) { options }
            }
        }
    }

    @ViewBuilder private var options: some View {
        @Bindable var m = model
        if model.routeTime != .arrive {
            Menu {
                ForEach(RouteGoal.allCases, id: \.self) { goal in
                    Button(goal.rawValue) { model.goal = goal }
                }
            } label: {
                Label(model.goal.rawValue, systemImage: "arrow.up.arrow.down")
                    .font(.caption.weight(.semibold)).foregroundStyle(Color.action).fixedSize()
                    .padding(.vertical, 6)
            }
            .accessibilityIdentifier("routeGoal")
        }
        Spacer(minLength: 0)
        if model.routeTime != .now {
            ServiceTimeField(label: model.routeTime == .depart ? "出发" : "到达", seconds: $m.chosenTime)
        } else {
            Text(clock(model.day.time) + " 出发").foregroundStyle(Color.subInk).font(.caption.weight(.medium))
        }
    }
}

struct Shortcuts: View {
    @Environment(\.dynamicTypeSize) var type
    @Environment(MetroSession.self) var model
    let width: CGFloat

    var body: some View {
        let saved = model.graph.search("", profile: model.profile)
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Button { model.search(.explore) } label: {
                Label("查车站与线路", systemImage: "magnifyingglass").font(.step)
                    .frame(maxWidth: .infinity).surface(padding: 10, radius: 11)
            }
            .accessibilityIdentifier("lookup")
            Button { model.homeward() } label: {
                Label("回家末班车", systemImage: "house.fill")
                    .font(.step).foregroundStyle(Color.card)
                    .padding(.vertical, 11).frame(maxWidth: .infinity)
                    .background(Color.selectedBorder, in: .rect(cornerRadius: 11))
            }.accessibilityIdentifier("homeward")
        }
        if !saved.isEmpty {
            ForEach(saved) { station in
                Button { model.choose(station.id, for: model.origin == nil ? .origin : .destination) } label: {
                    StationRow(station: station)
                }
            }
        }
        HStack {
            Text("线路").font(.station)
            Spacer()
            Text("\(model.graph.lines.count) 条 · \(model.graph.stops.count) 个线路站点")
                .font(.meta).foregroundStyle(Color.subInk)
        }
        LineGrid(lines: model.graph.lines, width: width)
    }
}

struct LineGrid: View {
    @Environment(MetroSession.self) var model
    @Environment(\.dynamicTypeSize) var type
    let lines: [Line]
    let width: CGFloat

    var body: some View {
        let capacity = type.isAccessibilitySize ? 1 : max(2, Int(width/(type <= .large ? 61 : 86)))
        let rows = lines.filter { $0.name.hasSuffix("号线") }
        let longer = lines.filter { !$0.name.hasSuffix("号线") }
        let rowCount = max(1, (rows.count + capacity - 1) / capacity)
        let columns = model.activeField == nil ? capacity : max(1, (rows.count + rowCount - 1) / rowCount)
        VStack(alignment: .leading, spacing: 2) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: columns), spacing: 1) {
                ForEach(rows) { line in button(line) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: min(columns, max(1, longer.count))), spacing: 1) {
                ForEach(longer) { line in button(line) }
            }
        }.surface(padding: 5)
    }

    private func button(_ line: Line) -> some View {
        Button { model.show(.line(line.id)) } label: {
            LineBadge(line).frame(maxWidth: .infinity, minHeight: 35).contentShape(Rectangle())
        }
        .accessibilityIdentifier((model.activeField == nil ? "line." : "searchLine.") + line.code)
    }
}

private struct Choice: View {
    @Environment(MetroSession.self) var model
    @Environment(\.accessibilityReduceMotion) var reduced
    @Environment(\.dynamicTypeSize) var type
    let index: Int
    let trip: Journey
    let width: CGFloat

    var body: some View {
        let latest = model.mode == .last
        let lead = model.graph
        let via = trip.rides.dropLast().map { lead.stations[lead.stops[$0.to].station].name }
        let corridor = trip.lineCodes(lead).joined(separator: "→")
        let key = via.joined(separator: " / ")
        return Button {
            withAnimation(reduced ? .easeOut(duration: 0.18) : .spring(response: 0.28, dampingFraction: 1)) {
                model.selection = index
                model.camera = MapCamera()
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                let row = type > .large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) :
                    AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 5))
                row {
                    let time = clock(latest ? trip.entry : trip.arrival)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(time).font(.station)
                            Text(latest ? "进站" : "抵达").font(.meta)
                        }.fixedSize()
                        Text(time).font(.station).fixedSize()
                    }
                    if type <= .large { Spacer(minLength: 0) }
                    if latest, index == 0, let peer = model.comparison,
                       trip.entry > model.trips[model.selection == 0 ? peer : model.selection].entry {
                        let interval = trip.entry - model.trips[model.selection == 0 ? peer : model.selection].entry
                        Tag(.gain, "+" + departureGain(interval)).fixedSize()
                    } else {
                        Text(minutes(trip.duration)).foregroundStyle(Color.subInk).font(.meta).fixedSize()
                    }
                }
                .frame(minHeight: 21)
                let detail = corridor + (key.isEmpty ? " 直达" : " · " + key)
                Group {
                    if type.isAccessibilitySize {
                        Text(detail).fixedSize(horizontal: false, vertical: true)
                    } else {
                        ViewThatFits(in: .horizontal) {
                            Text(detail).fixedSize()
                            if let first = via.first { Text(corridor + " · " + first).fixedSize() }
                            Text(corridor + " · " + minutes(trip.duration))
                        }
                    }
                }.font(.meta).foregroundStyle(Color.subInk).multilineTextAlignment(.leading)
            }
            .frame(width: width-20, alignment: .leading)
            .surface(selected: model.selection == index, padding: 10, radius: 12)
        }
        .accessibilityIdentifier("route.\(index)")
        .accessibilityLabel("\(clock(trip.entry))进站，\(corridor)，\(via.isEmpty ? "直达" : key)，\(minutes(trip.duration))")
        .accessibilityAddTraits(model.selection == index ? .isSelected : [])
    }
}

private struct RouteSummary: View {
    @Environment(MetroSession.self) var model
    @Environment(\.dynamicTypeSize) var type
    let trip: Journey
    let width: CGFloat
    let compact: Bool

    var body: some View {
        let latest = model.mode == .last
        VStack(alignment: .leading, spacing: compact ? 7 : 9) {
            let showEvidence = compact || !latest
            if showEvidence && !type.isAccessibilitySize { evidence }
            let inline = width >= 314 && type <= .large
            let layout = inline ? AnyLayout(HStackLayout(alignment: .bottom, spacing: 7)) :
                AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            layout { metrics(inline: inline) }
            if showEvidence && type.isAccessibilitySize { evidence }
            if compact {
                Rule()
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(trip.rides.indices, id: \.self) { index in
                        let ride = trip.rides[index]
                        let p = model.graph.patterns[ride.pattern]
                        let layout = type.isAccessibilitySize ?
                            AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) :
                            AnyLayout(HStackLayout(spacing: 6))
                        layout {
                            LineBadge(model.graph.lines[p.line])
                            if trip.transferCount > 1 {
                                let stop = model.graph.stops[ride.to]
                                let destination = model.graph.stations[stop.station].name
                                Text("\(p.direction) · \(ride.stops)站至\(destination)").fixedSize(horizontal: false, vertical: true)
                                if !type.isAccessibilitySize { Spacer(minLength: 0) }
                                Text(ride.boarding.summary).font(.meta).foregroundStyle(Color.subInk)
                            } else {
                                Text("\(p.direction)方向 · \(ride.stops)站 · \(ride.boarding.summary)")
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .font(.caption.weight(.semibold))
                        if trip.transferCount == 1 && index == 0 {
                            let change = trip.changes[index]
                            let stop = model.graph.stops[ride.to]
                            let place = model.graph.stations[stop.station].name
                            Button { model.focus(stop.station) } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "figure.walk")
                                    Text("\(place) \(change.kind)\(span(change.walk)) + 安全\(span(change.margin))")
                                        .multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                    if latest { Slack(change: change) }
                                }
                                .foregroundStyle(Color.subInk).font(.meta)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(selected: compact, padding: compact ? 10 : 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("summary")
    }

    private var evidence: some View {
        let count = trip.transferCount == 0 ? "直达" : "换乘\(trip.transferCount)次"
        let elapsed = "全程 \(minutes(trip.duration)) · " + count
        return ViewThatFits(in: .horizontal) {
            HStack { Evidence(trip: trip).fixedSize(); Spacer(); Text(elapsed).fixedSize() }
            VStack(alignment: .leading) { Evidence(trip: trip); Text(elapsed) }
        }
        .font(.meta).foregroundStyle(Color.subInk)
    }

    @ViewBuilder private func metrics(inline: Bool) -> some View {
        let latest = model.mode == .last
        let showTag = !compact && latest
        Metric(clock(trip.entry), latest ? "建议最晚进站" : "出发进站", hero: latest)
            .accessibilityIdentifier("entry")
        if inline {
            Rectangle().fill(Color.hairline).frame(width: 0.7, height: 34).padding(.bottom, 5)
        }
        if latest {
            Metric(clock(trip.platform), "站台候车截止").accessibilityIdentifier("platform")
        }
        if inline { Spacer(minLength: 0) }
        if showTag {
            Evidence(trip: trip, concise: width < 350)
        } else {
            Metric(clock(trip.arrival), latest ? "预计抵达" : "抵达终点", hero: !latest, trailing: inline)
        }
    }
}

extension Boarding {
    var summary: String {
        switch self {
        case .anchored(let departure): "\(clock(departure)) 时刻锚点"
        case .window(_, let limit): "搭 ≤\(clock(limit)) 发车"
        case .forecast(let time): "\(clock(time)) 候车"
        }
    }
}

extension Change {
    var kind: String {
        switch transfer?.kind {
        case .outOfStation: "出站步行"
        case .crossPlatform: "同台换乘"
        case .inStation: "站内换乘"
        case nil: "换向"
        }
    }
}

private func departureGain(_ seconds: Int) -> String {
    seconds >= 60 ? "\(seconds/60)分" : "\(seconds)秒"
}

private struct Comparison: View {
    @Environment(\.dynamicTypeSize) var type
    @Environment(MetroSession.self) var model
    let index: Int
    let trip, selected: Journey

    var body: some View {
        let gain = trip.entry - selected.entry
        let row = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5)) :
            AnyLayout(HStackLayout(spacing: 5))
        return Button {
            model.selection = index
            model.camera = MapCamera()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { tag(gain); confidence; Spacer(minLength: 6); deadline(trip) }
                    HStack { tag(gain); Spacer(minLength: 6); deadline(trip) }
                    VStack(alignment: .leading) { tag(gain); deadline(trip) }
                }
                row {
                    ViewThatFits(in: .horizontal) {
                        corridor(stationNames: true)
                        corridor(stationNames: false)
                        Text(trip.rides.map { model.graph.lines[model.graph.patterns[$0.pattern].line].name }
                            .joined(separator: " → ")).multilineTextAlignment(.leading)
                    }
                    if !type.isAccessibilitySize { Spacer(minLength: 4) }
                    Text(minutes(trip.duration)).foregroundStyle(Color.subInk).fixedSize()
                }.font(.caption.weight(.semibold))
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .surface(padding: 10)
        }
        .accessibilityIdentifier("compare")
    }

    private func corridor(stationNames: Bool) -> some View {
        HStack(spacing: 5) {
            ForEach(trip.rides.indices, id: \.self) { i in
                if i > 0 {
                    if stationNames {
                        let transfer = model.graph.stops[trip.rides[i].from].station
                        Text(model.graph.stations[transfer].name).font(.meta)
                    } else {
                        Image(systemName: "arrow.right").font(.caption2).foregroundStyle(Color.subInk)
                    }
                }
                let p = model.graph.patterns[trip.rides[i].pattern]
                LineBadge(model.graph.lines[p.line], p.kind == .extended ? " 延时" : "")
            }
            if trip.transferCount == 0 { Text("直达") }
        }.fixedSize()
    }

    private func deadline(_ trip: Journey) -> some View {
        Text(clock(trip.entry) + " 进站").font(.subheadline.bold()).fixedSize()
    }

    @ViewBuilder private var confidence: some View {
        if trip.confidence == .exact { Tag(.exact, "精确时刻").fixedSize() }
        if trip.confidence == .conservativeBound { Tag(.bound, "保守推算").fixedSize() }
    }

    @ViewBuilder private func tag(_ gain: Int) -> some View {
        if gain > 0 {
            Tag(.gain, "可晚出发 +\(departureGain(gain))")
        } else if gain < 0 {
            Tag(.gain, "当前可晚出发 +\(departureGain(-gain))")
        } else {
            Text("另一条路线").font(.meta)
        }
    }
}
