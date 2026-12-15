import SwiftUI
import MetroCore
import MetroMapUI

extension Transfer {
    static let linkedFare = "交通卡、乘车码及适用的纸质二维码单程票可在 30 分钟内联程。"
}

struct StationPanel: View {
    @Environment(MetroSession.self) var model
    @Environment(\.dynamicTypeSize) var type
    let station: Station
    let width: CGFloat
    @State private var edit: Int?

    private var g: TransitGraphSnapshot { model.graph }
    private var lines: [Line] { g.lines(at: station.id) }
    private var favorite: Bool { model.profile.favorites.contains(station.key) }

    var body: some View {
        let edges = g.stationStops[station.id].flatMap { g.outgoing[$0] }.map { g.transfers[$0] }
            .sorted { $0.walk < $1.walk }
        let split = width >= 578 && type <= .xLarge
        let sideBadge = !split && width < 390 && type <= .large
        let dense = split || sideBadge
        let header = split ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
        VStack(alignment: .leading, spacing: dense ? 8 : 10) {
            if let field = model.activeField {
                assignment("填入「" + field.rawValue + "」", field: field)
            } else if model.mode == .meetup {
                let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) :
                    AnyLayout(HStackLayout(spacing: 10))
                layout {
                    if let next = model.meetupSlots.first(where: { $0.station == nil }) {
                        assignment("设为 " + next.field.rawValue, field: next.field)
                    }
                    Menu {
                        ForEach(model.meetupSlots, id: \.field) { slot in
                            Button("设为 " + slot.field.rawValue) { model.choose(station.id, for: slot.field) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("填入约见")
                            Image(systemName: "chevron.down")
                        }.chip().fixedSize().frame(minHeight: 42)
                    }
                    .accessibilityIdentifier("meetupAssignment")
                }
            }
            header {
                VStack(alignment: .leading, spacing: 5) {
                    ScrollView(.horizontal) {
                        HStack(spacing: 5) {
                            ForEach(lines) { line in
                                Button { model.show(.line(line.id)) } label: {
                                    LineBadge(line, compact: type.isAccessibilitySize).accessibilityLabel(line.name)
                                }
                                .accessibilityIdentifier("line." + line.code)
                            }
                        }
                    }.scrollIndicators(.hidden)
                    Text(station.english).font(.caption.weight(.medium)).foregroundStyle(Color.subInk)
                }
                if split { Spacer(minLength: 0) }
                if type.isAccessibilitySize { CalendarButton() }
                let actions = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) :
                    AnyLayout(HStackLayout(spacing: 6))
                actions {
                    HStack(spacing: 6) {
                        SymbolButton(favorite ? "star.fill" : "star", favorite ? "取消收藏" : "收藏车站") {
                            if favorite { model.profile.favorites.removeAll { $0 == station.key } }
                            else { model.profile.favorites.append(station.key) }
                        }
                        .accessibilityIdentifier("favorite")
                        roles
                    }
                    if model.activeField == nil && model.mode != .meetup {
                        Button { model.choose(station.id, for: .origin) } label: { Text("设为起点").chip() }
                            .accessibilityIdentifier("setOrigin")
                        Button { model.choose(station.id, for: .destination) } label: { Text("设为终点").chip(active: true) }
                            .accessibilityIdentifier("setDestination")
                    }
                }
            }
            if !edges.isEmpty {
                VStack(alignment: .leading, spacing: dense ? 4 : 6) {
                    HStack {
                        Text("有向换乘步行耗时").font(.subheadline.bold())
                        Spacer(minLength: 0)
                        Text("点按耗时可校准").font(.meta).foregroundStyle(Color.action)
                    }
                    Rule()
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: split ? 2 : 1),
                              alignment: .leading, spacing: dense ? 2 : 3) {
                        ForEach(edges) { edge in
                            TransferCell(edge: edge, editing: $edit)
                        }
                    }
                }
                .surface(padding: dense ? 8 : 12)
            }
            VStack(alignment: .leading, spacing: dense ? 5 : 9) {
                Text("各方向首末班").font(.subheadline.bold())
                Rule()
                LazyVGrid(columns: [GridItem(.adaptive(minimum: type > .xLarge ? 280 : 180), alignment: .topLeading)],
                          alignment: .leading, spacing: sideBadge ? 7 : 12) {
                    ForEach(Array(g.stationStops[station.id]), id: \.self) { id in
                        Timetable(stop: g.stops[id], dense: dense, sideBadge: sideBadge)
                    }
                }
            }.surface(padding: dense ? 8 : 12)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("detail." + station.initials)
    }

    private func assignment(_ title: String, field: Field) -> some View {
        Button { model.choose(station.id, for: field) } label: {
            Text(title).font(.station).foregroundStyle(Color.card)
                .frame(maxWidth: .infinity, minHeight: 42)
                .background(Color.selectedBorder, in: .rect(cornerRadius: 11))
        }
        .accessibilityIdentifier("assign." + field.rawValue)
    }

    private var roles: some View {
        Menu {
            Button(model.profile.work == station.key ? "移除工位" : "设为工位") {
                model.profile.work = model.profile.work == station.key ? nil : station.key
            }
            Button(model.profile.home == station.key ? "移除住家" : "设为住家") {
                model.profile.home = model.profile.home == station.key ? nil : station.key
            }
        } label: {
            Image(systemName: "house").font(.subheadline.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 32, height: 34)
        }
        .accessibilityLabel("设置工位与住家")
        .accessibilityIdentifier("roleMenu")
    }
}

private struct TransferCell: View {
    @Environment(MetroSession.self) var model
    @Environment(\.dynamicTypeSize) var type
    let edge: Transfer
    @Binding var editing: Int?

    private var g: TransitGraphSnapshot { model.graph }
    private var custom: Int? { model.profile.travel.personalWalks[edge.key] }
    private var seconds: Int { custom ?? edge.walk }
    private var duration: String { (custom == nil ? "" : "个人 ") + span(seconds) }
    private var descriptor: String {
        if edge.source == .upstreamUniformDefault {
            if custom != nil { return kind }
            let count = g.stationStops[g.stops[edge.from].station].count
            return "通用估算 · 末班另加\(count >= 3 ? 2 : 1)分"
        }
        if edge.kind == .outOfStation { return edge.security == 0 ? "出站 · 免安检" : "出站 · 另加安检\(span(edge.security))" }
        return edge.note.isEmpty ? kind : edge.note
    }
    private var kind: String {
        switch edge.kind {
        case .crossPlatform: "同台换乘"
        case .inStation: "站内换乘"
        case .outOfStation: "出站换乘"
        }
    }

    var body: some View {
        let from = g.lines[g.stops[edge.from].line], to = g.lines[g.stops[edge.to].line]
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5)) :
            AnyLayout(HStackLayout(spacing: 6))
        VStack(alignment: .leading, spacing: 6) {
            Button {
                editing = editing == edge.id ? nil : edge.id
            } label: {
                layout {
                    HStack(spacing: 5) {
                        LineBadge(from)
                        Image(systemName: "arrow.right").font(.caption2.bold()).foregroundStyle(Color.faint)
                        LineBadge(to)
                    }
                    Text(descriptor).font(.meta)
                        .foregroundStyle(edge.kind == .outOfStation ? Color.special : .subInk)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    if !type.isAccessibilitySize { Spacer(minLength: 0) }
                    Text(duration).font(.caption.bold()).fixedSize()
                        .foregroundStyle(custom == nil ? Color.confirmed : .action)
                }
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("\(from.name)换\(to.name)，\(descriptor)，\(duration)")
            .accessibilityIdentifier("walk.\(from.code).\(to.code).\(edge.kind.rawValue)")
            if editing == edge.id {
                HStack {
                    Button("恢复 \(span(edge.walk))") { model.profile.travel.personalWalks[edge.key] = nil }
                        .font(.meta).foregroundStyle(Color.action).accessibilityIdentifier("restoreWalk")
                    Spacer()
                    SymbolButton("minus.circle", "缩短 30 秒") { adjust(-30) }
                        .disabled(seconds <= 30).accessibilityIdentifier("walkMinus")
                    SymbolButton("plus.circle", "增加 30 秒") { adjust(30) }
                        .disabled(seconds >= 3600).accessibilityIdentifier("walkPlus")
                }
                if !edge.note.isEmpty && edge.note != descriptor {
                    Text(edge.note).font(.caption).foregroundStyle(Color.subInk)
                }
                if edge.note.contains("联程") { Tag(.outside, Transfer.linkedFare) }
                Rule()
            }
        }
    }

    private func adjust(_ difference: Int) {
        model.profile.travel.personalWalks[edge.key] = max(30, seconds + difference)
    }
}

private struct Timetable: View {
    @Environment(MetroSession.self) var model
    let stop: Stop
    let dense: Bool
    let sideBadge: Bool
    @State private var expanded = false

    var body: some View {
        let graph = model.graph
        let day = model.day
        // Branches can publish the same inbound timetable on their shared trunk.
        var shown = Set<String>()
        let events = graph.occurrences[stop.id].filter { item in
            let p = graph.patterns[item.pattern]
            let call = p.calls[item.index]
            return p.operates(on: day.type) && call.canBoard &&
                shown.insert("\(p.prefix)\(p.direction)|\(call.first ?? -1)|\(call.last ?? -1)").inserted
        }
        let fixed = events.filter { graph.patterns[$0.pattern].kind.scheduled }
        let layout = sideBadge ? AnyLayout(HStackLayout(alignment: .top, spacing: 10)) :
            AnyLayout(VStackLayout(alignment: .leading, spacing: dense ? 2 : 4))
        layout {
            LineBadge(graph.lines[stop.line])
            VStack(alignment: .leading, spacing: dense ? 2 : 4) {
                ForEach(events.filter { !graph.patterns[$0.pattern].kind.scheduled }, id: \.pattern) { item in
                    let p = graph.patterns[item.pattern]
                    let call = p.calls[item.index]
                    let first = call.first.map { "首 " + clock($0) + "  " } ?? ""
                    let last = call.last.map { "末 " + clock($0) } ?? "末班未公布"
                    let direction = Text(p.prefix + p.direction).font(.caption.weight(.semibold))
                    let times = Text(first + last).font(.meta)
                        .foregroundStyle(p.kind == .extended ? Color.gain : p.kind == .cutoff ? .special : .subInk)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { direction.fixedSize(); Spacer(minLength: 0); times.fixedSize() }
                        VStack(alignment: .leading, spacing: 2) { direction; times }
                    }.accessibilityElement(children: .combine)
                }
                if !fixed.isEmpty {
                    Button(expanded ? "收起定点车" : "查看 \(fixed.count) 趟定点车") { expanded.toggle() }
                        .font(.caption.bold()).foregroundStyle(Color.action)
                    if expanded {
                        ForEach(fixed, id: \.pattern) { item in
                            let p = graph.patterns[item.pattern]
                            Text(p.prefix + p.direction + " " + clock(p.calls[item.index].last!)).font(.meta)
                        }
                    }
                }
            }
        }
    }
}

extension ServicePattern {
    var prefix: String {
        switch kind {
        case .cutoff: "清客 · "
        case .extended: "延时 · "
        case .short: "区间 · "
        case .limited: "限停 · "
        case .express: "快车 · "
        case .fixed: "定点 · "
        case .loop: ""
        case .regular: "往 "
        }
    }
}

struct LinePanel: View {
    @Environment(MetroSession.self) var model
    @Environment(\.dynamicTypeSize) private var type
    let line: Line
    @State private var selection: Int?

    var body: some View {
        let g = model.graph
        let patterns = g.patterns.filter { $0.line == line.id && $0.operates(on: model.day.type) && !$0.kind.scheduled }
        let p = selection.map { g.patterns[$0] } ?? patterns.first
        let large = type.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) :
            AnyLayout(HStackLayout(spacing: 10))
        VStack(alignment: .leading, spacing: 10) {
            layout {
                HStack {
                    LineBadge(line)
                    Text("\(g.stops.filter { $0.line == line.id }.count) 站").font(.meta).foregroundStyle(Color.subInk)
                }
                if !large { Spacer() }
                CalendarButton()
            }
            ScrollView(.horizontal) {
                HStack {
                    ForEach(patterns) { item in
                        Button { selection = item.id } label: {
                            Text(item.prefix + item.direction).chip(active: p?.id == item.id)
                        }
                    }
                }
            }.scrollIndicators(.hidden)
            if let p {
                let calls = p.calls.prefix(p.loopSpan == 0 ? p.calls.count : p.loopSpan)
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(calls.enumerated()), id: \.offset) { _, call in
                        let station = g.stations[g.stops[call.stop].station]
                        HStack(spacing: 6) {
                            Button { model.show(.station(station.id)) } label: {
                                HStack(spacing: 10) {
                                    Circle().fill(Color.card).strokeBorder(Color(metroHex: line.background), lineWidth: 3)
                                        .frame(width: 13, height: 13)
                                    layout {
                                        Text(station.name).font(.step).multilineTextAlignment(.leading)
                                        if !large { Spacer() }
                                        if call.canBoard {
                                            VStack(alignment: large ? .leading : .trailing, spacing: 2) {
                                                if let first = call.first { Text("首 " + clock(first)) }
                                                if let last = call.last { Text("末 " + clock(last)) }
                                            }.foregroundStyle(Color.subInk).font(.meta)
                                        } else { Text("终点").font(.meta).foregroundStyle(Color.special) }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, large ? 8 : 0)
                                }.frame(minHeight: 46).contentShape(Rectangle())
                            }.accessibilityIdentifier("lineStop." + station.initials)
                            if model.activeField != nil {
                                SymbolButton("info.circle", "查看" + station.name + "详情") {
                                    model.showDetails(station.id)
                                }
                                .foregroundStyle(Color.action)
                                .accessibilityIdentifier("stationInfo." + station.key)
                            }
                        }
                    }
                }
                .background(alignment: .leading) {
                    Rectangle().fill(Color(metroHex: line.background)).frame(width: 3).padding(.leading, 5).padding(.vertical, 23)
                }.surface()
            }
        }
        .onChange(of: model.preview) { selection = nil }
    }
}
