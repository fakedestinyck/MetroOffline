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
                    ForEach(graph.notices.indices, id: \.self) { index in
                        let notice = graph.notices[index]
                        VStack(alignment: .leading, spacing: 4) {
                            Rule()
                            HStack {
                                LineBadge(graph.lines[notice.line])
                                Text(notice.fromDate + "–" + notice.toDate).font(.meta)
                            }
                            Text(notice.summary).font(.caption).foregroundStyle(Color.subInk)
                        }
                    }
                }.surface()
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
