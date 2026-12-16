import SwiftUI
import MetroCore
import MetroMapUI
import MetroStore
import MetroUpdate

struct Services {
    let packs: PackManager
    let users: UserStore

    init() throws {
        let folder = URL.applicationSupportDirectory
        let baseline = Bundle.main.resourceURL!
        let keys = try String(contentsOf: baseline.appending(path: "trust.txt"), encoding: .utf8)
        packs = try PackManager(directory: folder, baseline: baseline, publicKeys: keys)
        users = try UserStore(directory: folder)
    }
}

@main struct MetroOfflineApp: App {
    private let services = Result { try Services() }

    var body: some Scene {
        WindowGroup {
            WindowRoot(services: services)
        }
    }
}

@Observable final class CityLibrary {
    var session: MetroSession?
    var error: String?

    func start(_ result: Result<Services, Error>) async {
        do {
            let services = try result.get()
            let cities = try await services.packs.cities()
            let saved = UserDefaults.standard.string(forKey: "city")
            let city = cities.first { $0 == saved } ?? cities[0]
            let pack: ActivePack
            do { pack = try await services.packs.load(city: city) }
            catch where city != cities[0] { pack = try await services.packs.load(city: cities[0]) }
            try await activate(pack, services: services)
            if let session, session.automatic && !session.mirrorDirectories.isEmpty {
                await check(session)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func activate(_ pack: ActivePack, services: Services) async throws {
        let cities = try await services.packs.cities()
        let layout = await Task.detached { MapLayout(graph: pack.graph) }.value
        let next = try MetroSession(services: services, map: layout, source: pack.origin, cities: cities)
        if let old = session {
            if old.graph.cityID == next.graph.cityID {
                func migrated(_ id: Int?) -> Int? {
                    id.flatMap { next.graph.stationIDs[old.graph.stations[$0].key] }
                }
                next.mode = old.mode
                next.preview = old.preview
                next.goal = old.goal
                next.routeTime = old.routeTime
                next.chosenTime = old.chosenTime
                next.origin = migrated(old.origin)
                next.destination = migrated(old.destination)
                next.a = old.a
                next.b = old.b
                next.a.work = migrated(old.a.work)
                next.a.home = migrated(old.a.home)
                next.b.work = migrated(old.b.work)
                next.b.home = migrated(old.b.home)
                next.duration = old.duration
                next.maximumWait = old.maximumWait
                next.meetupGoal = old.meetupGoal
                next.merge = old.merge
            }
            if old.page == .settings { next.stack = [.settings] }
            next.updateStatus = "已载入 \(next.graph.name) · v\(next.graph.version)"
        }
        session = next
        UserDefaults.standard.set(next.graph.cityID, forKey: "city")
    }

    func open(_ model: MetroSession, city: String) async {
        await change(model) { try await model.services.packs.load(city: city) }
    }

    func install(_ model: MetroSession, file: URL) async {
        await change(model) {
            let granted = file.startAccessingSecurityScopedResource()
            defer { if granted { file.stopAccessingSecurityScopedResource() } }
            return try await model.services.packs.install(file: file)
        }
    }

    func check(_ model: MetroSession) async {
        await change(model) {
            let graph = model.graph
            let mirrors = try model.mirrorDirectories.map { address in
                guard let url = URL(string: address, encodingInvalidCharacters: false) else {
                    throw UpdateError.untrustedURL
                }
                return url
            }
            return try await model.services.packs.update(city: graph.cityID, mirrors: mirrors, version: graph.version)
        }
    }

    private func change(_ model: MetroSession, load: () async throws -> ActivePack?) async {
        model.updating = true
        defer { model.updating = false }
        do {
            if let pack = try await load() {
                try await activate(pack, services: model.services)
            } else { model.updateStatus = "未发现更高版本" }
        } catch URLError.notConnectedToInternet {
            model.updateStatus = "当前离线，继续使用已验证的离线包"
        } catch {
            model.updateStatus = error.localizedDescription
        }
    }
}

private struct WindowRoot: View {
    let services: Result<Services, Error>
    @State private var library = CityLibrary()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if let model = library.session {
                let input = model.plan
                Workspace()
                    .environment(model)
                    .environment(library)
                    .id(ObjectIdentifier(model))
                    .task(id: input) { await model.solve(input) }
                    .task(id: phase) {
                        #if DEBUG
                        if let instant = ProcessInfo.processInfo.environment["METRO_TEST_DATE"] {
                            model.now = try! Date(instant, strategy: .iso8601)
                            return
                        }
                        #endif
                        while phase == .active && !Task.isCancelled {
                            model.now = .now
                            let interval = 60 - Date.now.timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
                            do { try await Task.sleep(for: .seconds(interval)) }
                            catch { return }
                        }
                    }
            } else if let error = library.error {
                ContentUnavailableView("无法载入离线包", systemImage: "externaldrive.badge.exclamationmark",
                                       description: Text(error))
            } else {
                ProgressView("正在校验离线路网")
            }
        }
        .task { await library.start(services) }
        .monospacedDigit()
        .buttonStyle(PressStyle())
        .foregroundStyle(Color.ink)
        .tint(.action)
    }
}
