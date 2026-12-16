import SwiftUI
import MetroCore
import MetroMapUI
import MetroRouting

struct MeetupHeader: View {
    @Environment(MetroSession.self) var model
    let width: CGFloat

    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 7) {
                Button { model.mode = .last } label: {
                    Image(systemName: "chevron.left").font(.subheadline.bold()).frame(minWidth: 30, minHeight: 36)
                }.accessibilityLabel("返回末班车")
                if let meeting = model.meeting {
                    person("A", model.a, meeting.a)
                    person("B", model.b, meeting.b)
                }
                Button { model.stack.append(.dinner) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("聚会 \(model.duration)分", systemImage: "fork.knife")
                        Label("等待 ≤\(model.maximumWait)分", systemImage: "hourglass")
                    }.font(.meta).fixedSize().surface(padding: 6, radius: 9)
                }.accessibilityIdentifier("editDinner")
            }
            HStack(spacing: 8) {
                GoalBar()
                if let answer = model.solution, width > 830 {
                    let ms = Double(answer.elapsed.components.attoseconds)/1e15 + Double(answer.elapsed.components.seconds)*1000
                    Text("\(answer.evaluatedStops) 节点 · \(ms, specifier: "%.1f") ms")
                        .font(.meta).foregroundStyle(Color.confirmed).fixedSize()
                }
                CalendarButton()
                SymbolButton("slider.horizontal.3", "出行与离线设置") { model.stack.append(.settings) }
                    .accessibilityIdentifier("settings")
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 7)
        .overlay(alignment: .bottom) { Rule() }
    }

    private func person(_ id: String, _ schedule: Schedule, _ plan: PersonPlan) -> some View {
        let line = plan.outbound.rides.first.map { model.graph.lines[model.graph.stops[$0.from].line] }
        return Button { model.stack.append(.dinner) } label: {
            HStack(spacing: 6) {
                Text(id).font(.caption.bold()).frame(width: 21, height: 21)
                    .foregroundStyle(line.map { Color(metroHex: $0.foreground) } ?? .card)
                    .background(line.map { Color(metroHex: $0.background) } ?? .ink, in: .rect(cornerRadius: 6))
                let names = Text("工位 \(model.name(schedule.work, "")) → 住 \(model.name(schedule.home, ""))")
                let window = Text(schedule.window + (schedule.flexible ? " 灵活" : "")).foregroundStyle(Color.subInk)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { names; window }.fixedSize()
                    VStack(alignment: .leading, spacing: 3) { names; window }
                }
                .font(.meta).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }.frame(minHeight: 30).surface(padding: 7, radius: 9)
        }.accessibilityIdentifier("participant." + id)
    }
}

struct MeetupPanel: View {
    @Environment(MetroSession.self) var model
    @Environment(\.dynamicTypeSize) var type
    let width: CGFloat
    let dashboard: Bool

    var body: some View {
        let wide = !dashboard && width >= 590 && type <= .large
        if !dashboard {
            let layout = wide ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(spacing: 10))
            layout {
                ModeBar()
                HStack {
                    Button { model.stack.append(.dinner) } label: {
                        Label("聚会 \(model.duration)分 · 等待 ≤\(model.maximumWait)分", systemImage: "fork.knife")
                            .font(.caption.bold())
                    }.accessibilityIdentifier("editDinner")
                    if wide && model.meeting != nil { allCandidates }
                    if !wide { Spacer(minLength: 0) }
                    SymbolButton("slider.horizontal.3", "出行与离线设置") { model.stack.append(.settings) }
                }.fixedSize(horizontal: wide, vertical: false)
            }
            if model.meeting != nil { GoalBar() }
        }
        if let item = model.meeting {
            if !wide {
                HStack {
                    Text("推荐站点").font(.subheadline.bold())
                    Spacer()
                    allCandidates
                }
            }
            CandidateStrip(width: width)
            MeetupTimeline(item: item, width: width)
            let layout = width >= 434 && type <= .xxLarge ? AnyLayout(HStackLayout(alignment: .top, spacing: 9)) :
                AnyLayout(VStackLayout(spacing: 8))
            layout {
                PersonGuide(letter: "A", plan: item.a)
                PersonGuide(letter: "B", plan: item.b)
            }
        } else if model.computing {
            ProgressView("正在匹配约见站").font(.step).frame(maxWidth: .infinity)
        } else {
            if let solution = model.solution {
                VStack(alignment: .leading, spacing: 6) {
                    if let limit = solution.maximumDuration {
                        Tag(.bound, "聚会时间过长 · 最长 \(span(limit))")
                        if limit >= 60 {
                            Button("改为 \(limit/60) 分钟") { model.duration = limit/60 }
                                .font(.step).foregroundStyle(Color.action)
                        }
                    } else {
                        Tag(.insufficient, "当前条件下无法确认双方均可返程的约见站")
                    }
                }
            }
            DinnerEditor()
        }
    }

    private var allCandidates: some View {
        Button { model.stack.append(.candidates) } label: {
            HStack(spacing: 3) {
                Text("全部 \(model.meetings.count) 站")
                Image(systemName: "chevron.right")
            }.font(.meta).foregroundStyle(Color.action)
        }.accessibilityIdentifier("allCandidates")
    }
}

struct DinnerEditor: View {
    @Environment(MetroSession.self) var model

    var body: some View {
        @Bindable var m = model
        VStack(alignment: .leading, spacing: 10) {
            PersonEditor(letter: "A", schedule: $m.a, work: .workA, home: .homeA)
            PersonEditor(letter: "B", schedule: $m.b, work: .workB, home: .homeB)
            VStack(alignment: .leading, spacing: 7) {
                Stepper("聚会 \(model.duration) 分钟", value: $m.duration, in: 1...1440, step: 15)
                    .accessibilityIdentifier("duration")
                Stepper("最多等 \(model.maximumWait) 分钟", value: $m.maximumWait, in: 0...360, step: 5)
                    .accessibilityIdentifier("maximumWait")
                ScrollView(.horizontal) {
                    HStack {
                        ForEach([60, 90, 120, 180], id: \.self) { duration in
                            Button { model.duration = duration } label: {
                                Text("\(duration)分").chip(active: duration == model.duration)
                            }
                        }
                    }
                }.scrollIndicators(.hidden)
            }.font(.step).surface()
            if model.page == .dinner {
                Button { model.back() } label: {
                    Text("查看方案").font(.station).foregroundStyle(Color.card)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background(Color.selectedBorder, in: .rect(cornerRadius: 12))
                }
            }
        }
    }
}

private struct PersonEditor: View {
    @Environment(MetroSession.self) var model
    let letter: String
    @Binding var schedule: Schedule
    let work, home: Field

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("成员 " + letter).font(.station)
                Spacer()
                Toggle("灵活下班", isOn: $schedule.flexible).font(.caption.weight(.medium)).fixedSize()
                    .accessibilityIdentifier("flexible." + letter)
            }
            HStack(spacing: 6) {
                station(work, schedule.work, "选择工位")
                Image(systemName: "arrow.right").font(.caption.bold()).foregroundStyle(Color.faint)
                station(home, schedule.home, "选择住家")
            }
            Rule()
            ViewThatFits(in: .horizontal) {
                HStack { times }
                VStack(alignment: .leading) { times }
            }
        }
        .surface(padding: 10)
        .onChange(of: schedule.earliest) { schedule.latest = max(schedule.earliest, schedule.latest) }
        .onChange(of: schedule.latest) { schedule.latest = max(schedule.earliest, schedule.latest) }
    }

    @ViewBuilder private var times: some View {
        ServiceTimeField(label: schedule.flexible ? "最早" : "下班", seconds: $schedule.earliest)
        if schedule.flexible {
            Spacer(minLength: 0)
            ServiceTimeField(label: "最晚", seconds: $schedule.latest)
        }
    }

    private func station(_ field: Field, _ id: Int?, _ title: String) -> some View {
        Button { model.search(field) } label: {
            Text(model.name(id, title)).font(.step).foregroundStyle(id == nil ? Color.action : .ink)
                .frame(maxWidth: .infinity, minHeight: 33).contentShape(Rectangle())
        }
        .accessibilityLabel(field.rawValue + " " + model.name(id, title))
        .accessibilityIdentifier("field." + field.rawValue)
    }
}

private struct GoalBar: View {
    @Environment(MetroSession.self) var model
    @Environment(\.accessibilityReduceMotion) var reduced

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 5) {
                ForEach(MeetupGoal.allCases, id: \.self) { goal in
                    Button {
                        withAnimation(reduced ? .easeOut(duration: 0.18) : .spring(response: 0.28, dampingFraction: 1)) {
                            model.meetupGoal = goal
                            model.rank()
                        }
                    } label: {
                        Text(goal.rawValue).chip(active: model.meetupGoal == goal)
                    }
                    .accessibilityIdentifier("goal." + goal.rawValue)
                }
            }
        }
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("goals")
        .sensoryFeedback(.selection, trigger: model.meetupGoal)
    }
}

private struct CandidateStrip: View {
    @Environment(MetroSession.self) var model
    @Environment(\.accessibilityReduceMotion) var reduced
    @Environment(\.dynamicTypeSize) var type
    let width: CGFloat

    var body: some View {
        let count: CGFloat = type.isAccessibilitySize ? 1 : width >= 504 && type <= .large ? 3 : 2
        let card = max(min(155, width), (width-8*(count-1))/count)
        let ranked = Array(model.meetings.enumerated())
        let ordered = ranked.filter { $0.offset == model.meetingIndex } + ranked.filter { $0.offset != model.meetingIndex }
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 8) {
                    ForEach(ordered, id: \.element.id) { rank, item in
                        Button {
                            model.meetingIndex = rank
                            model.camera = MapCamera()
                        } label: {
                            Candidate(item: item, rank: rank, width: card)
                        }
                        .accessibilityIdentifier("meet." + model.graph.stations[item.id].key)
                        .accessibilityAddTraits(model.meetingIndex == rank ? .isSelected : [])
                        .id(item.id)
                    }
                }.scrollTargetLayout()
            }
            .scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
            .accessibilityIdentifier("candidates")
            .onChange(of: model.meeting?.id, initial: true) {
                if let item = model.meeting {
                    withAnimation(reduced ? nil : .spring(response: 0.28, dampingFraction: 1)) {
                        proxy.scrollTo(item.id, anchor: .leading)
                    }
                }
            }
        }
    }
}

private struct Candidate: View {
    @Environment(MetroSession.self) var model
    let item: Meeting
    let rank: Int
    let width: CGFloat

    var body: some View {
        let g = model.graph
        let active = rank == model.meetingIndex
        let lines = g.lines(at: item.id)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 3) {
                Text("#\(rank+1)").font(.meta).foregroundStyle(active ? Color.confirmed : .subInk)
                Spacer(minLength: 0)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 3) { ForEach(lines) { LineBadge($0) } }.fixedSize()
                    HStack(spacing: 3) { ForEach(lines) { LineBadge($0, compact: true) } }.fixedSize()
                    Text(lines.map(\.name).joined(separator: "/")).font(.meta)
                }
            }
            .frame(minHeight: 20)
            Text(g.stations[item.id].name).font(.station)
            Text("\(clock(item.meet)) 汇合 · 等\(span(item.wait))").font(.meta)
            Text("绕路 A +\(minutes(item.a.extra)) / B +\(minutes(item.b.extra))")
                .font(.meta).foregroundStyle(Color.subInk)
            Text("返程 A \(item.a.afterDinner.transferCount) 换 / B \(item.b.afterDinner.transferCount) 换")
                .font(.meta).foregroundStyle(active ? Color.confirmed : .subInk)
        }
        .multilineTextAlignment(.leading)
        .frame(width: width-20, alignment: .leading)
        .surface(selected: active, padding: 10, radius: 12)
    }
}

struct CandidateList: View {
    @Environment(MetroSession.self) var model
    @State private var query = ""

    var body: some View {
        @Bindable var m = model
        let hits = Set(model.graph.search(query).map(\.id))
        let rows = model.meetings.enumerated().filter { query.isEmpty || hits.contains($0.element.id) }
        LazyVStack(alignment: .leading, spacing: 6) {
            Toggle("合并同走廊相似站点", isOn: $m.merge)
                .onChange(of: model.merge) { model.rank() }
                .font(.step).accessibilityIdentifier("merge")
            TextField("筛选站名或拼音", text: $query)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityIdentifier("filterCandidates").surface(padding: 10)
            ForEach(rows, id: \.element.id) { rank, item in
                let station = model.graph.stations[item.id]
                Button {
                    model.meetingIndex = rank
                    model.camera = MapCamera()
                    model.back()
                } label: {
                    HStack {
                        Text("#\(rank+1)").font(.meta).foregroundStyle(Color.confirmed)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(station.name).font(.station)
                            Text("绕路 A +\(minutes(item.a.extra)) / B +\(minutes(item.b.extra)) · \(item.changes) 次换乘")
                                .font(.meta).foregroundStyle(Color.subInk)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(clock(item.meet) + " 汇合")
                            Text(clock(item.deadline) + " 散场").foregroundStyle(Color.danger)
                        }.font(.meta)
                    }.multilineTextAlignment(.leading).padding(.vertical, 6).contentShape(Rectangle())
                }
                .accessibilityIdentifier("candidate." + station.key)
                Rule()
            }
        }
    }
}
