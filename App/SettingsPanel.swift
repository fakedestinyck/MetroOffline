import SwiftUI
import UniformTypeIdentifiers
import MetroCore
import MetroUpdate

struct SettingsPanel: View {
    @Environment(MetroSession.self) var model
    @Environment(CityLibrary.self) var library
    @State private var importing = false
    @FocusState private var editingMirrors: Bool

    var body: some View {
        @Bindable var m = model
        let graph = model.graph
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("运营日历").font(.station)
                    Spacer()
                    CalendarButton()
                }
                if model.preview == .auto {
                    Text("运营日 \(model.day.key) · 次日 04:00 换日").font(.meta).foregroundStyle(Color.subInk)
                }
                Rule()
                Toggle("允许出站换乘", isOn: $m.profile.travel.allowOutside).accessibilityIdentifier("allowOutside")
                if graph.lines.contains(where: { $0.mode == .airport }) {
                    Toggle("纳入市域机场线", isOn: $m.profile.travel.includeAirport).accessibilityIdentifier("airport")
                }
                if graph.lines.contains(where: { $0.mode == .maglev }) {
                    Toggle("纳入磁浮线", isOn: $m.profile.travel.includeMaglev).accessibilityIdentifier("maglev")
                }
                Rule()
                HStack {
                    Text("步行速度")
                    Spacer()
                    Menu {
                        ForEach(WalkPace.allCases, id: \.self) { pace in
                            Button(pace.rawValue) { model.profile.travel.pace = pace }
                        }
                    } label: {
                        Label(model.profile.travel.pace.rawValue, systemImage: "figure.walk")
                            .foregroundStyle(Color.action)
                    }
                }
                Stepper("换乘安全余量  \(span(model.profile.travel.margin))",
                        value: $m.profile.travel.margin, in: 0...1800, step: 30)
                    .accessibilityIdentifier("safety")
            }
            .surface()
            VStack(alignment: .leading, spacing: 4) {
                savedPlace(.work, key: model.profile.work, icon: "briefcase")
                Rule()
                savedPlace(.home, key: model.profile.home, icon: "house")
            }.surface()
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("\(graph.name)离线包").font(.station)
                    Spacer()
                    Tag(.exact, "签名已验证")
                }
                Text("v\(String(graph.version)) · \(graph.sourceDate) · \(graph.stops.count) 个线路站点")
                    .font(.meta).foregroundStyle(Color.subInk)
                if case .recovered = model.source { Tag(.bound, "已自动恢复到健康版本") }
                if model.cities.count > 1 {
                    Menu {
                        ForEach(model.cities, id: \.self) { city in
                            Button(city) { Task { await library.open(model, city: city) } }
                        }
                    } label: {
                        Label("切换城市 · " + graph.cityID, systemImage: "arrow.triangle.2.circlepath")
                            .foregroundStyle(Color.action)
                    }
                }
                Rule()
                HStack {
                    Text("HTTPS 镜像目录 · 每行一个，依次尝试").font(.caption.weight(.medium))
                    Spacer()
                    if editingMirrors {
                        Button("完成") { editingMirrors = false }.foregroundStyle(Color.action)
                            .accessibilityIdentifier("finishMirrors")
                    }
                }
                TextField("输入或粘贴镜像地址", text: $m.mirror, axis: .vertical)
                    .focused($editingMirrors)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .keyboardType(.URL).lineLimit(2...4).font(.subheadline)
                    .padding(8).background(Color.panel, in: .rect(cornerRadius: 8))
                    .accessibilityIdentifier("mirrorURL")
                if model.updating { ProgressView("正在校验版本") }
                else if !model.updateStatus.isEmpty {
                    Text(model.updateStatus).font(.caption).foregroundStyle(Color.subInk)
                        .accessibilityIdentifier("updateStatus")
                }
                HStack {
                    Button {
                        Task { await library.check(model) }
                    } label: {
                        Label("检查更新", systemImage: "arrow.clockwise")
                            .foregroundStyle(model.mirrorDirectories.isEmpty ? Color.faint : .action)
                    }
                    .disabled(model.mirrorDirectories.isEmpty)
                    .accessibilityIdentifier("checkUpdate")
                    Spacer()
                    Button { importing = true } label: {
                        Label("本地导入", systemImage: "square.and.arrow.down")
                            .foregroundStyle(Color.action)
                    }.accessibilityIdentifier("importPack")
                }.frame(minHeight: 36)
                Rule()
                Toggle("启动时自动检查更新", isOn: $m.automatic)
                    .disabled(model.mirrorDirectories.isEmpty && !model.automatic)
                    .accessibilityIdentifier("autoUpdate")
            }
            .disabled(model.updating)
            .surface()
            if !graph.notices.isEmpty {
                DisclosureGroup("运营公告") {
                    NoticeArchive(graph: graph)
                }.accessibilityIdentifier("notices").surface()
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("关于与数据致谢").font(.station)
                Text("MetroOffline 1.0 · 本机计算")
                Text(graph.attribution)
                Text("OpenMetro · github.com/Naptie/openmetro\n© OpenStreetMap contributors · openstreetmap.org/copyright\nOSM 数据遵循 ODbL 1.0")
                    .textSelection(.enabled)
                Text("日间加密时段只公布平均间隔时，按同线路、同日型的低谷上界保守推算。延时服务单独核验。")
                Text("时刻以发布日资料为准。换乘步行及区间运行时长为估计，临时运营调整以现场为准。")
            }.font(.caption).foregroundStyle(Color.subInk).padding(.horizontal, 4)
        }
        .font(.step)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): Task { await library.install(model, file: url) }
            case .failure(let error): model.updateStatus = error.localizedDescription
            }
        }
    }

    private func savedPlace(_ field: Field, key: String?, icon: String) -> some View {
        Button { model.search(field) } label: {
            HStack {
                Label(field.rawValue, systemImage: icon)
                Spacer()
                Text(model.name(key.flatMap { model.graph.stationIDs[$0] }, "选择车站")).foregroundStyle(Color.action)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.faint)
            }.frame(minHeight: 35).contentShape(Rectangle())
        }.accessibilityIdentifier("set." + field.rawValue)
    }
}

struct AdvisoryBar: View {
    let notices: [ServiceNotice]

    var body: some View {
        DisclosureGroup {
            ForEach(notices, id: \.source) { notice in
                NoticeDetail(notice: notice, showTitle: notices.count > 1)
            }
        } label: {
            Label {
                Text(notices.count == 1 ? notices[0].title : "\(notices[0].title) 等 \(notices.count) 条运营提醒")
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .font(.caption.weight(.semibold)).foregroundStyle(Color.caution)
        }
        .tint(.caution)
        .padding(10)
        .background(.orange.opacity(0.13), in: .rect(cornerRadius: 10))
        .accessibilityIdentifier("routeAdvisory")
    }
}

private struct NoticeArchive: View {
    let graph: TransitGraphSnapshot

    var body: some View {
        let groups = Dictionary(grouping: graph.notices, by: \.source)
        let articles = groups.values.map { $0[0] }.sorted { ($0.published, $0.source) > ($1.published, $1.source) }
        ForEach(articles, id: \.source) { notice in
            Rule()
            DisclosureGroup {
                let records = groups[notice.source]!
                if notice.action.restrictsTravel {
                    ForEach(records.indices, id: \.self) { index in
                        let rule = records[index]
                        let station = rule.station.map { graph.stations[$0].name } ?? "全线"
                        let end = rule.end == 100800 ? "运营结束" : clock(rule.end)
                        HStack {
                            LineBadge(graph.lines[rule.line!])
                            Text("\(station) · \(rule.fromDate)–\(rule.toDate) · \(clock(rule.start))–\(end)")
                                .font(.meta)
                            Spacer(minLength: 0)
                        }
                    }
                }
                NoticeDetail(notice: notice, showTitle: false)
            } label: {
                Text(notice.title).font(.step).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 5)
        }
    }
}

private struct NoticeDetail: View {
    let notice: ServiceNotice
    let showTitle: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showTitle { Text(notice.title).font(.step) }
            if !notice.summary.isEmpty && notice.summary != notice.title {
                Text(notice.summary).font(.caption).foregroundStyle(Color.subInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if !notice.published.isEmpty {
                    let date = notice.published
                    Text("\(date.prefix(4))-\(date.dropFirst(4).prefix(2))-\(date.suffix(2))")
                        .foregroundStyle(Color.subInk)
                }
                Spacer()
                if let url = URL(string: notice.source), url.scheme == "https" {
                    Link(destination: url) {
                        Label("官网原文", systemImage: "arrow.up.right.square").foregroundStyle(Color.action)
                    }
                }
            }
            .font(.meta)
        }
        .padding(.vertical, 6)
    }
}
