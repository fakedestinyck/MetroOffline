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
        let header = split ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
        VStack(alignment: .leading, spacing: 10) {
            header {
                VStack(alignment: .leading, spacing: 5) {
                    ScrollView(.horizontal) {
                        HStack(spacing: 5) {
                            ForEach(lines) { line in
                                Button { model.show(.line(line.id)) } label: { LineBadge(line) }
                                    .accessibilityIdentifier("line." + line.code)
                            }
                        }
                    }.scrollIndicators(.hidden)
                    Text(station.english).font(.caption.weight(.medium)).foregroundStyle(Color.subInk)
                }
                if split { Spacer(minLength: 0) }
                HStack(spacing: 6) {
                    SymbolButton(favorite ? "star.fill" : "star", favorite ? "取消收藏" : "收藏车站") {
                        if favorite { model.profile.favorites.removeAll { $0 == station.key } }
                        else { model.profile.favorites.append(station.key) }
                    }
                    .accessibilityIdentifier("favorite")
                    roles
                    Button { model.choose(station.id, for: .origin) } label: { Text("设为起点").chip() }
                        .accessibilityIdentifier("setOrigin")
                    Button { model.choose(station.id, for: .destination) } label: { Text("设为终点").chip(active: true) }
                        .accessibilityIdentifier("setDestination")
                }
            }
            if !edges.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("有向换乘步行耗时").font(.subheadline.bold())
                        Spacer(minLength: 0)
                        Text("点按耗时可校准").font(.meta).foregroundStyle(Color.action)
                    }
                    Rule()
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: split ? 2 : 1),
                              alignment: .leading, spacing: 3) {
                        ForEach(edges) { edge in
                            TransferCell(edge: edge, editing: $edit)
                        }
                    }
                }
                .surface()
            }
            VStack(alignment: .leading, spacing: 9) {
                Text("各方向首末班").font(.subheadline.bold())
                Rule()
                LazyVGrid(columns: [GridItem(.adaptive(minimum: type > .xLarge ? 280 : 180), alignment: .topLeading)],
                          alignment: .leading, spacing: 12) {
                    ForEach(Array(g.stationStops[station.id]), id: \.self) { id in
                        Timetable(stop: g.stops[id])
                    }
                }
            }.surface()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("detail." + station.initials)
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
            Image(systemName: "house").font(.subheadline.weight(.semibold)).frame(width: 32, height: 34)
        }
        .accessibilityLabel("设置工位与住家")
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
    private var descriptor: String {
        if custom != nil { return "个人 · " + kind }
        if edge.source == .upstreamUniformDefault {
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
                    Text(span(seconds)).font(.caption.bold()).fixedSize()
                        .foregroundStyle(custom == nil ? Color.confirmed : .action)
                }
                .frame(maxWidth: .infinity, minHeight: 35, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("\(from.name)换\(to.name)，\(descriptor)，\(span(seconds))")
            .accessibilityIdentifier("walk.\(from.code).\(to.code).\(edge.kind.rawValue)")
            if editing == edge.id {
                if !edge.note.isEmpty { Text(edge.note).font(.caption).foregroundStyle(Color.subInk) }
                if edge.note.contains("联程") { Tag(.outside, Transfer.linkedFare) }
                HStack {
                    Button("恢复 \(span(edge.walk))") { model.profile.travel.personalWalks[edge.key] = nil }
                        .font(.meta).foregroundStyle(Color.action).accessibilityIdentifier("restoreWalk")
                    Spacer()
                    SymbolButton("minus.circle", "缩短 30 秒") { adjust(-30) }
                        .disabled(seconds <= 30).accessibilityIdentifier("walkMinus")
                    SymbolButton("plus.circle", "增加 30 秒") { adjust(30) }
                        .disabled(seconds >= 3600).accessibilityIdentifier("walkPlus")
                }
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
    @State private var expanded = false

    var body: some View {
        let graph = model.graph
        let day = model.day
        let events = graph.occurrences[stop.id].filter {
            let p = graph.patterns[$0.pattern]
            return p.operates(on: day.type) && p.calls[$0.index].canBoard
        }
        let fixed = events.filter { graph.patterns[$0.pattern].kind.scheduled }
        VStack(alignment: .leading, spacing: 6) {
            LineBadge(graph.lines[stop.line])
            ForEach(events.filter { !graph.patterns[$0.pattern].kind.scheduled }, id: \.pattern) { item in
                let p = graph.patterns[item.pattern]
                let call = p.calls[item.index]
                let first = call.first.map { "首 " + clock($0) + "  " } ?? ""
                let last = call.last.map { "末 " + clock($0) } ?? "末班未公布"
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.prefix + p.direction).font(.caption.weight(.semibold))
                    Text(first + last).font(.meta)
                        .foregroundStyle(p.kind == .extended ? Color.gain : p.kind == .cutoff ? .special : .subInk)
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
    let line: Line
    @State private var selection: Int?

    var body: some View {
        let g = model.graph
        let patterns = g.patterns.filter { $0.line == line.id && $0.operates(on: model.day.type) && !$0.kind.scheduled }
        let p = selection.map { g.patterns[$0] } ?? patterns.first
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                LineBadge(line)
                Text("\(g.stops.filter { $0.line == line.id }.count) 站").font(.meta).foregroundStyle(Color.subInk)
                Spacer()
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
                        Button { model.show(.station(station.id)) } label: {
                            HStack(spacing: 10) {
                                Circle().fill(Color.card).strokeBorder(Color(metroHex: line.background), lineWidth: 3)
                                    .frame(width: 13, height: 13)
                                Text(station.name).font(.step).multilineTextAlignment(.leading)
                                Spacer()
                                if call.canBoard {
                                    VStack(alignment: .trailing) {
                                        if let first = call.first { Text("首 " + clock(first)) }
                                        if let last = call.last { Text("末 " + clock(last)) }
                                    }.foregroundStyle(Color.subInk).font(.meta)
                                } else { Text("终点").font(.meta).foregroundStyle(Color.special) }
                            }.frame(minHeight: 46).contentShape(Rectangle())
                        }.accessibilityIdentifier("lineStop." + station.initials)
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
