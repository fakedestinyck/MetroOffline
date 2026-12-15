import SwiftUI
import MetroCore
import MetroMapUI
import MetroRouting

struct MeetupTimeline: View {
    @Environment(MetroSession.self) var model
    @Environment(\.dynamicTypeSize) var type
    let item: Meeting
    let width: CGFloat
    private var g: TransitGraphSnapshot { model.graph }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            ViewThatFits(in: .horizontal) {
                HStack { heading; Spacer(); badge }
                VStack(alignment: .leading, spacing: 5) { heading; badge }
            }
            let chartWidth = width - 24
            if chartWidth >= 330 && type <= .xxLarge {
                chart(width: chartWidth)
            } else {
                ScrollView(.horizontal) {
                    chart(width: type.isAccessibilitySize ? 960 : 448)
                }.scrollIndicators(.hidden)
            }
            Rule()
            let wide = width >= 496 && type <= .large
            let count = type.isAccessibilitySize ? 1 : wide ? 4 : 2
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .topLeading), count: count),
                      alignment: .leading, spacing: 10) {
                detail("协同下班", "A \(clock(item.a.outbound.entry)) / B \(clock(item.b.outbound.entry))", waiting)
                detail("额外绕路", "A +\(minutes(item.a.extra)) / B +\(minutes(item.b.extra))",
                       "直回 \(minutes(item.a.directDuration)) / \(minutes(item.b.directDuration))")
                detail("最晚散场", clock(item.deadline) + " 前进站", limiter, tint: .danger)
                    .accessibilityIdentifier("redline")
                detail("饭后返程", "A \(item.a.afterDinner.transferCount) 换 / B \(item.b.afterDinner.transferCount) 换",
                       "可再留 \(span(item.slack))")
            }
        }
        .surface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("meetupTimeline")
    }

    private var heading: some View {
        Text(g.stations[item.id].name + " · 双人时间轴").font(.station)
    }
    private var badge: some View {
        Tag(.exact, "双方均可返程")
    }

    private var waiting: String {
        if item.wait == 0 { return "同时抵达" }
        let who = item.a.outbound.arrival < item.b.outbound.arrival ? "A" : "B"
        return "\(who) 等待 \(span(item.wait))"
    }

    private var limiter: String {
        guard let ride = item.limitingRide else { return "双方已在住家站" }
        let who = item.limitingA ? "A" : "B"
        return "\(who) · \(g.lines[g.stops[ride.from].line].name) \(clock(ride.boarding.platform)) 站台截止"
    }

    private func detail(_ label: String, _ value: String, _ note: String, tint: Color = .ink) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.meta).foregroundStyle(Color.subInk)
            Text(value).font(.caption.bold()).foregroundStyle(tint)
            Text(note).font(.caption2).foregroundStyle(Color.subInk)
        }.fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
    }

    @ScaledMetric(relativeTo: .caption2) private var labelWidth: CGFloat = 55
    @ScaledMetric(relativeTo: .caption2) private var lane: CGFloat = 31

    private func chart(width: CGFloat) -> some View {
        let scale = TimeAxis(item: item, width: width-labelWidth)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(clock(item.meet) + " 见面").foregroundStyle(Color.confirmed)
                Spacer(minLength: 0)
                Text(clock(item.end) + " 结束").foregroundStyle(Color.subInk)
                Spacer(minLength: 0)
                Text(clock(item.deadline) + " 散场红线").foregroundStyle(Color.danger)
            }.font(.meta)
            VStack(spacing: 10) {
                row("A", item.a, scale)
                row("B", item.b, scale)
            }
            .overlay(alignment: .topLeading) {
                Rectangle().fill(Color.danger)
                    .frame(width: 2).offset(x: labelWidth + scale.x(item.deadline)-1)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 4) {
                Text("赴约实线 · 右端为末班返程")
                Spacer()
                Text(clock(scale.upper) + " 到家")
            }.font(.caption2).foregroundStyle(Color.subInk)
        }.frame(width: width)
    }

    private func row(_ name: String, _ plan: PersonPlan, _ scale: TimeAxis) -> some View {
        let outbound = plan.outbound, home = plan.homeward
        let extra = item.slack/60
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("成员 " + name).font(.caption.bold())
                Text(clock(outbound.entry)).font(.meta).foregroundStyle(Color.subInk)
            }.frame(width: labelWidth, alignment: .leading)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 6).fill(Color.faint.opacity(0.07))
                journey(outbound, from: outbound.entry, to: outbound.arrival, scale: scale)
                block(outbound.arrival, item.meet, "等\(minutes(item.meet-outbound.arrival))", .caution.opacity(0.2), .caution, scale)
                block(item.meet, item.end, "聚会 \(model.duration)分", Color.confirmed.opacity(0.13), .confirmed, scale)
                block(item.end, item.deadline, "弹性 +\(extra)分", .faint.opacity(0.10), .subInk, scale)
                journey(home, from: home.entry, to: home.arrival, scale: scale)
            }
            .frame(width: scale.width, height: lane)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("成员 \(name)，\(clock(outbound.entry)) 出发，\(clock(outbound.arrival)) 抵达，\(clock(item.meet)) 汇合，\(clock(item.end)) 聚会结束，最晚 \(clock(item.deadline)) 散场，末班到家 \(clock(home.arrival))")
    }

    @ViewBuilder private func journey(_ trip: Journey, from: Int, to: Int, scale: TimeAxis) -> some View {
        if let ride = trip.rides.first {
            let line = g.lines[g.stops[ride.from].line]
            let names = trip.lineCodes(g).joined(separator: "→")
            block(from, to, names, Color(metroHex: line.background), Color(metroHex: line.foreground), scale)
        }
    }

    @ViewBuilder private func block(_ start: Int, _ end: Int, _ title: String, _ fill: Color,
                                    _ ink: Color, _ scale: TimeAxis) -> some View {
        if end > start {
            let width = max(1, scale.x(end)-scale.x(start)-1.5)
            RoundedRectangle(cornerRadius: 5).fill(fill)
                .frame(width: width, height: lane)
                .overlay {
                    ViewThatFits(in: .horizontal) {
                        Text(title).font(.meta).foregroundStyle(ink).padding(.horizontal, 3).fixedSize()
                        Color.clear.frame(width: 0)
                    }
                }
                .offset(x: scale.x(start)+0.75)
        }
    }
}

private struct TimeAxis {
    let lower, upper: Int
    let width: CGFloat

    init(item: Meeting, width: CGFloat) {
        lower = min(item.a.outbound.entry, item.b.outbound.entry)
        upper = max(item.a.homeward.arrival, item.b.homeward.arrival, item.deadline)
        self.width = width
    }

    func x(_ time: Int) -> CGFloat { CGFloat(time-lower) / CGFloat(upper-lower) * width }
}

struct PersonGuide: View {
    @Environment(MetroSession.self) var model
    let letter: String
    let plan: PersonPlan
    @State private var showProof = false
    private var g: TransitGraphSnapshot { model.graph }

    var body: some View {
        let origin = g.stations[plan.outbound.origin].name
        let destination = g.stations[plan.homeward.destination].name
        VStack(alignment: .leading, spacing: 7) {
            Text("\(letter) · \(origin) → \(destination)").font(.subheadline.bold())
            guide("赴约", plan.outbound)
            guide("返程", plan.afterDinner)
            Rule()
            if !plan.homeward.rides.isEmpty {
                Text(clock(plan.homeward.entry) + " 最晚进站").font(.caption.bold())
                Evidence(trip: plan.homeward)
                Button {
                    showProof.toggle()
                } label: {
                    Label(showProof ? "收起末班" : "末班明细", systemImage: showProof ? "chevron.up" : "chevron.down")
                        .font(.meta).foregroundStyle(Color.action)
                }
                if showProof {
                    guide("末班", plan.homeward)
                    ForEach(plan.homeward.rides.indices, id: \.self) { i in
                        let ride = plan.homeward.rides[i]
                        let line = g.lines[g.stops[ride.from].line]
                        Text(line.name + " " + ride.boarding.summary).font(.meta)
                    }
                }
            } else { Text("住家在约见站").font(.meta).foregroundStyle(Color.confirmed) }
        }.frame(maxWidth: .infinity, alignment: .leading).surface(padding: 10, radius: 12)
    }

    private func guide(_ label: String, _ trip: Journey) -> some View {
        let parts = trip.rides.map { ride in
            let p = g.patterns[ride.pattern], name = g.stations[g.stops[ride.to].station].name
            return "\(g.lines[p.line].name)往\(p.direction) \(ride.stops)站至\(name)"
        }
        let text = parts.isEmpty ? "同站" : "\(clock(trip.entry)) " + parts.joined(separator: " → ") + " · \(clock(trip.arrival)) 到"
        return Text(label + "  " + text).font(.caption.weight(.medium))
            .foregroundStyle(Color.subInk).fixedSize(horizontal: false, vertical: true)
    }
}
