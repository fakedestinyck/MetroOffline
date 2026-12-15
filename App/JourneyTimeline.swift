import SwiftUI
import MetroCore
import MetroRouting

struct Slack: View {
    let change: Change
    var body: some View {
        Text(change.slack == 0 ? "无额外余量" : "余量 +\(span(change.slack))")
            .font(.meta).foregroundStyle(change.slack < 120 ? Color.caution : .confirmed)
    }
}

struct JourneyTimeline: View {
    @Environment(MetroSession.self) var model
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ScaledMetric(relativeTo: .subheadline) private var timeSize: CGFloat = 14
    let router: MetroRouter
    let trip: Journey
    let width: CGFloat

    private var g: TransitGraphSnapshot { router.graph }
    private var latest: Bool { trip.confidence != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            event(trip.entry, tint: .ink, filled: true) {
                let approach = trip.outsideApproach(g)
                let entrance = g.stops[trip.rides[0].from]
                let line = approach == nil ? "" : " · " + g.lines[entrance.line].name
                Text(g.stations[trip.origin].name + line + " 进站").font(.step)
                let gate = trip.gate > 0 ? "提前\(span(trip.gate))停检 + " : ""
                let door = entrance.door
                Text(gate + "站厅至站台\(span(trip.entranceWalk))" + (door > 0 ? " + 提前\(span(door))关门" : ""))
                    .font(.meta).foregroundStyle(Color.subInk)
                if let edge = approach {
                    let source = g.lines[g.stops[edge.from].line].name
                    let security = edge.security > 0 ? " + 安检\(span(edge.security))" : ""
                    Text("从\(source)出站另走\(span(router.preferences.walkTime(edge)))" + security)
                        .font(.meta).foregroundStyle(Color.special)
                }
            }
            ForEach(trip.rides.indices, id: \.self) { i in
                let ride = trip.rides[i]
                rideStep(ride)
                if i < trip.changes.count {
                    transferStep(ride, trip.changes[i], index: i)
                }
            }
            event(trip.arrival, tint: .confirmed, filled: true) {
                Text(g.stations[trip.destination].name + " 抵达").font(.step)
                if let maxGap = trip.maximumGap {
                    Text("按最大间隔 \(span(maxGap)) 保守推算").font(.meta).foregroundStyle(Color.caution)
                } else if !latest {
                    Text("候车按典型间隔估算").font(.meta).foregroundStyle(Color.subInk)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline")
    }

    private func rideStep(_ ride: Ride) -> some View {
        let p = g.patterns[ride.pattern]
        let line = g.lines[p.line]
        let advice = router.advice(for: ride)
        let color = Color(metroHex: line.background)
        let station = g.stations[g.stops[ride.to].station].name
        let timeInk: Color = latest ? (ride.boarding.gap == nil ? .confirmed : .caution) : .ink
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3)) :
            AnyLayout(HStackLayout(alignment: .top, spacing: 6))
        return event(ride.boarding.platform, tint: color, bar: true, timeInk: timeInk) {
            layout {
                LineBadge(line, p.kind == .extended ? " 延时" : "")
                Text("\(p.direction)方向 · \(ride.stops)站 · \(minutes(ride.duration))")
                    .font(.system(.footnote, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            }
            switch ride.boarding {
            case .window(let safe, let limit):
                let separator = type.isAccessibilitySize ? "\n" : " · "
                Text(["候车截止", "搭 ≤\(clock(limit)) 发车", "间隔 ≤\(span(limit-safe))"].joined(separator: separator))
                    .foregroundStyle(Color.caution).font(.meta)
            case .anchored(let time):
                let end = time == p.calls[ride.start].last && !p.kind.scheduled
                Text((end ? "末班锚点 " : "公布时刻 ") + clock(time)).font(.meta).foregroundStyle(Color.confirmed)
            case .forecast:
                Text("到站台候车 · 预计").font(.meta).foregroundStyle(Color.subInk)
            }
            if p.kind == .cutoff {
                let last = p.calls.last!
                let terminal = g.stations[g.stops[last.stop].station]
                Tag(.cutoff, "终点清客 · \(terminal.name) \(clock(last.last!)) · 可达\(station)")
            } else if p.kind == .short {
                Tag(.cutoff, "区间车 · 终点 \(p.direction)")
            }
            if advice.allowed.count > 1 {
                Text("可乘 " + advice.allowed.joined(separator: "、")).font(.meta).foregroundStyle(Color.subInk)
            }
            if !advice.avoid.isEmpty {
                Text("勿乘 " + advice.avoid.joined(separator: "、") + " 方向").font(.meta).foregroundStyle(Color.special)
            }
        }
    }

    private func transferStep(_ ride: Ride, _ change: Change, index: Int) -> some View {
        let station = g.stations[g.stops[ride.to].station]
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3)) :
            AnyLayout(HStackLayout(spacing: 4))
        return event(ride.arrival, tint: .subInk) {
            Button {
                withAnimation(reduced ? nil : .spring(response: 0.38, dampingFraction: 0.94)) {
                    model.focus(station.id)
                }
            } label: {
                layout {
                    HStack(spacing: 4) {
                        Text(station.name + " 换乘").font(.step)
                        Image(systemName: "scope").font(.caption).foregroundStyle(Color.faint)
                    }
                    if !type.isAccessibilitySize { Spacer(minLength: 0) }
                    if latest { Slack(change: change) }
                }.multilineTextAlignment(.leading).contentShape(Rectangle())
            }
            .accessibilityIdentifier("transfer.\(index)")
            .accessibilityHint("在地图上定位")
            if change.transfer?.kind == .outOfStation {
                let security = change.security == 0 ? "免安检" : "安检" + span(change.security)
                Tag(.outside, "出站换乘 · " + security + (change.gate == 0 ? "" : " + 停检\(span(change.gate))"))
            }
            let separator = type.isAccessibilitySize ? "\n" : " + "
            Text("\(change.kind) \(span(change.walk))" + (change.personalized ? " · 个人" : "") +
                 separator + "安全余量 \(span(change.margin))")
                .font(.meta).foregroundStyle(Color.subInk)
            if change.uncertainty > 0 {
                Text("统一估算 · 另加\(span(change.uncertainty))换乘缓冲").font(.meta).foregroundStyle(Color.caution)
            }
            if let transfer = change.transfer, !transfer.note.isEmpty && (transfer.kind != .inStation || transfer.walk > 300) {
                Text(transfer.note).font(.meta).foregroundStyle(Color.subInk)
            }
            if let transfer = change.transfer, transfer.note.contains("联程") {
                Text(Transfer.linkedFare)
                    .font(.meta).foregroundStyle(Color.special)
            }
            if latest && change.slack < 300 {
                if let fallback = change.fallbackLine, let time = change.fallbackTime {
                    Text("错过可改搭\(g.lines[fallback].name) · \(clock(time)) 前到站台")
                        .font(.meta).foregroundStyle(Color.confirmed)
                } else {
                    Text(type.isAccessibilitySize ? "错过后无可靠备选" : "错过后无已确认的地铁兜底路线")
                        .font(.meta).foregroundStyle(Color.caution)
                }
            }
        }
    }

    private func event<Body: View>(_ time: Int, tint: Color, filled: Bool = false, bar: Bool = false, timeInk: Color? = nil,
                                   @ViewBuilder detail: () -> Body) -> some View {
        let inline = !type.isAccessibilitySize && width > 290
        let layout = inline ? AnyLayout(HStackLayout(alignment: .top, spacing: 9)) :
            AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
        let next = trip.arrival >= 86400
        return layout {
            Text(clock(time)).font(.system(size: timeSize, weight: .semibold)).monospacedDigit()
                .foregroundStyle(timeInk ?? tint)
                .fixedSize()
                .frame(width: inline ? timeSize*(next ? 4 : 3) : nil, alignment: .trailing)
            VStack(alignment: .leading, spacing: 3) {
                detail()
            }
            .padding(.leading, 18)
            .overlay(alignment: .topLeading) {
                if bar {
                    RoundedRectangle(cornerRadius: 1).fill(tint).frame(width: 3.5).padding(.leading, 3)
                } else {
                    Circle().fill(filled ? tint : Color.card).strokeBorder(tint, lineWidth: 1.6)
                        .frame(width: 9, height: 9).padding(.top, 5)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
    }
}
