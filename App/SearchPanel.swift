import SwiftUI
import CoreLocation
import MetroCore
import MetroMapUI

@Observable private final class Nearby: NSObject, @preconcurrency CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    var coordinate: CLLocationCoordinate2D?
    var pending = false

    func request() {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        pending = true
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else { locate() }
    }

    private func locate() {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
        case .notDetermined: break
        default: pending = false
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if pending { locate() }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        coordinate = locations.last?.coordinate
        pending = false
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        pending = false
    }
}

struct PickerHint: View {
    let field: Field
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) :
            AnyLayout(HStackLayout(spacing: 8))
        layout {
            Text("正在选择 " + field.rawValue).font(.subheadline.bold()).foregroundStyle(Color.action)
            Text(type.isAccessibilitySize ? "点站名或地图填入" : "点按列表或地图站点即可填入")
                .font(.caption).foregroundStyle(Color.subInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pickerTarget")
    }
}

struct SearchPanel: View {
    @Environment(MetroSession.self) var model
    let field: Field
    let width: CGFloat
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .caption) private var hubWidth: CGFloat = 90
    @FocusState private var editing: Bool
    @State private var nearby = Nearby()

    var body: some View {
        @Bindable var m = model
        let query = model.draft
        let stations = model.graph.search(query, profile: model.profile)
        let lines = model.graph.searchLines(query)
        VStack(spacing: 6) {
            if let target = model.activeField { PickerHint(field: target) }
            HStack(spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Color.subInk)
                    TextField(type.isAccessibilitySize ? "搜索车站" : "搜索\(field.rawValue) · 中文 / 拼音 / 英文", text: $m.draft)
                        .focused($editing).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().submitLabel(.search)
                        .onSubmit {
                            if let result = stations.first { model.choose(result.id, for: field) }
                            else if let line = lines.first { model.show(.line(line.id)) }
                        }
                        .accessibilityIdentifier("stationQuery")
                    if !query.isEmpty {
                        SymbolButton("xmark.circle.fill", "清除") { model.draft = "" }
                            .foregroundStyle(Color.subInk)
                    }
                }
                .font(.subheadline).padding(.leading, 8).frame(minHeight: 38).surface(padding: 0, radius: 11)
                Button("取消") { model.back() }.font(.step).foregroundStyle(Color.action)
                    .accessibilityIdentifier("cancelSearch")
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if query.isEmpty {
                        HStack {
                            Button {
                                editing = false
                                nearby.request()
                            } label: {
                                Label("附近车站", systemImage: "location.fill").font(.caption.bold())
                                    .foregroundStyle(Color.action).padding(.vertical, 7)
                            }
                            .accessibilityIdentifier("nearby")
                            if nearby.pending { ProgressView().controlSize(.small) }
                            Spacer()
                        }
                    }
                    if query.isEmpty, let point = nearby.coordinate {
                        ForEach(model.graph.nearest(latitude: point.latitude, longitude: point.longitude), id: \.station.id) { item in
                            result(item.station, distance: item.meters)
                        }
                    }
                    if query.isEmpty && !stations.isEmpty {
                        Text("常用").font(.meta).foregroundStyle(Color.subInk)
                    }
                    ForEach(stations) { station in result(station) }
                    if stations.isEmpty && lines.isEmpty {
                        Text("没有匹配的车站或线路").font(.step).foregroundStyle(Color.subInk).padding(.vertical)
                    }
                    if query.isEmpty && model.activeField != nil {
                        let hubs = model.map.transferHubs
                        if stations.isEmpty && !hubs.isEmpty {
                            let columns = max(1, Int(width / hubWidth))
                            Text("换乘枢纽").font(.step)
                            ScrollView(.horizontal) {
                                LazyHGrid(rows: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                                    ForEach(hubs) { station in
                                        Button { model.show(.station(station.id)) } label: {
                                            Text(station.name).font(.caption.weight(.semibold))
                                                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                                                .padding(.horizontal, 4).frame(minHeight: 36)
                                                .containerRelativeFrame(.horizontal, count: columns, spacing: 6)
                                                .surface(padding: 0, radius: 9)
                                        }
                                        .accessibilityIdentifier("hub." + station.key)
                                    }
                                }
                                .scrollTargetLayout()
                                .padding(.vertical, 6)
                            }
                            .scrollTargetBehavior(.viewAligned)
                            .accessibilityIdentifier("transferHubs")
                        }
                        Text("按线路选站").font(.step).padding(.vertical, 6)
                        LineGrid(lines: lines, width: width)
                    } else {
                        ForEach(lines) { line in
                            Button { model.show(.line(line.id)) } label: {
                                HStack {
                                    LineBadge(line)
                                    Spacer()
                                    Text("\(model.graph.stops.filter { $0.line == line.id }.count) 站")
                                        .font(.caption).foregroundStyle(Color.subInk)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.faint)
                                }
                                .frame(minHeight: 42).contentShape(Rectangle())
                            }
                            .accessibilityIdentifier("searchLine." + line.code)
                            Rule()
                        }
                    }
                }
            }
            .modifier(RememberScroll(key: field))
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("searchResults")
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .onAppear { editing = field == .explore }
    }

    private func result(_ station: Station, distance: Int? = nil) -> some View {
        VStack(spacing: 0) {
            Button { model.choose(station.id, for: field) } label: {
                StationRow(station: station, distance: distance)
            }
            .accessibilityIdentifier("station." + station.key)
            Rule()
        }
    }
}

struct StationRow: View {
    @Environment(MetroSession.self) var model
    let station: Station
    var distance: Int?
    @Environment(\.dynamicTypeSize) var type

    var body: some View {
        let lines = model.graph.lines(at: station.id)
        let horizontal = !type.isAccessibilitySize && lines.count < 4
        let group = horizontal ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
        group {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    if station.key == model.profile.home { Image(systemName: "house.fill").font(.caption) }
                    if station.key == model.profile.work { Image(systemName: "briefcase.fill").font(.caption) }
                    Text(station.name).font(.station)
                    if let distance { Text("\(distance) 米").font(.meta).foregroundStyle(Color.action) }
                }
                Text(station.english).font(.caption2).foregroundStyle(Color.subInk)
            }
            .multilineTextAlignment(.leading)
            if horizontal { Spacer(minLength: 0) }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) { ForEach(lines) { LineBadge($0) } }.fixedSize()
                Text(lines.map(\.name).joined(separator: " / ")).font(.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
