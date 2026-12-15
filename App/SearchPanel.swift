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

struct SearchPanel: View {
    @Environment(MetroSession.self) var model
    let field: Field
    @FocusState private var editing: Bool
    @State private var nearby = Nearby()

    var body: some View {
        @Bindable var m = model
        let query = model.draft
        let stations = model.graph.search(query, profile: model.profile)
        let lines = model.graph.searchLines(query)
        VStack(spacing: 6) {
            HStack(spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Color.subInk)
                    TextField("搜索\(field.rawValue) · 中文 / 拼音 / 英文", text: $m.draft)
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
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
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
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("searchResults")
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .onAppear { editing = true }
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
