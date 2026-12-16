import CryptoKit
import Foundation
import MetroCore
import MetroStore
import MetroUpdate
import Testing

@Suite struct StorageTests {
    @Test func graph() throws {
        let g = try shanghai.get()
        #expect(g.lines.count == 21)
        #expect(g.stops.count >= 532)
        #expect(g.stations.count >= 418)
        for stop in g.stops {
            #expect(g.stationStops[stop.station].contains(stop.id))
            #expect(!g.occurrences[stop.id].isEmpty)
        }
        let a = try g.stop("东方体育中心", "6"), b = try g.stop("东方体育中心", "11")
        #expect(g.transfer(from: a, to: b, arriving: -1, departing: -1)?.walk == 90)
        #expect(g.transfer(from: a, to: b, arriving: -1, departing: 1)?.kind == .inStation)
        #expect(g.transfer(from: b, to: a, arriving: 1, departing: 1)?.walk == 60)
        let h = try g.stop("虹桥2号航站楼", "2"), t = try g.stop("虹桥2号航站楼", "10")
        #expect(g.transfer(from: h, to: t, arriving: 1, departing: 1)?.kind == .crossPlatform)
        #expect(g.transfer(from: h, to: t, arriving: -1, departing: 1)?.kind == .outOfStation)
    }

    @Test(arguments: [("shhcz", "上海火车站"), ("shcjdx", "上海财经大学"), ("zkl", "中科路"),
                      ("Shanghai Railway Station", "上海火车站"), ("zhongkelu", "中科路"),
                      ("财大", "上海财经大学"), ("cql", "长清路"), ("minhangkaifaqu", "闵行开发区")])
    func search(query: String, expected: String) throws {
        let g = try shanghai.get()
        #expect(g.search(query).first?.name == expected)
    }

    @Test func nearestAndTags() throws {
        let g = try shanghai.get()
        let item = try #require(g.search("东方体育中心").first)
        let nearby = g.nearest(latitude: item.latitude, longitude: item.longitude)
        #expect(nearby.count == 5)
        #expect(nearby.first?.station.id == item.id)
        #expect(nearby.first?.meters == 0)
        var profile = UserProfile()
        profile.work = item.key
        #expect(g.search("工位", profile: profile).first?.id == item.id)
        #expect(g.searchLines("Line 18").first?.name == "18号线")
    }

    @Test func midnightAndHoliday() throws {
        let graph = try shanghai.get()
        let midnight = try #require(ISO8601DateFormatter().date(from: "2026-12-18T16:20:00Z"))
        let late = graph.serviceDay(at: midnight)
        #expect(late.key == "20261218")
        #expect(late.type == .extendedWeekday)
        #expect(late.time == 87600)
        #expect(ServiceDay.clock(late.time) == "次00:20")
        #expect(graph.serviceDay(at: midnight.addingTimeInterval(13200)).type == .extendedWeekend)
        #expect(graph.calendar["20260930"] == .extendedWeekday)
        #expect(graph.calendar["20261010"] == .weekday)
        #expect(graph.calendar["20270508"] == .weekday)
        #expect(graph.calendar["20270608"] == .extendedWeekday)
    }

    @Test func switchCityAndPreferences() async throws {
        let tmp = try TestDirectory()
        let tiny = try tmp.tinyCity()
        let archive = try tmp.package(file: tiny, city: "test-city", version: 2)
        let location = tmp.url.appending(path: "test-city.metro")
        try archive.write(to: location)
        _ = try await tmp.manager.install(file: location)
        #expect(try await tmp.manager.cities() == ["cn-shanghai", "test-city"])
        let first = try await tmp.manager.load(city: "cn-shanghai").graph
        var profile = UserProfile()
        profile.home = first.stations[0].key
        profile.favorites = [first.stations[12].key]
        profile.travel.personalWalks[first.transfers[0].key] = 390
        try tmp.user.save(profile, for: first.cityID)
        let other = try await tmp.manager.load(city: "test-city").graph
        let clean = try tmp.user.profile(for: other.cityID)
        #expect(other.search("shhcz").isEmpty)
        #expect(other.search("东岸").first?.key == "east")
        #expect(other.stops.count == 2)
        #expect(clean == UserProfile())
        let again = try await tmp.manager.load(city: first.cityID).graph
        let restored = try tmp.user.profile(for: again.cityID)
        #expect(again.stations.count == first.stations.count)
        #expect(restored == profile)
    }

    @Test func signedDelivery() async throws {
        let tmp = try TestDirectory()
        let release = ProcessInfo.processInfo.environment["METRO_RELEASE_DIRECTORY"].map { URL(filePath: $0) }
        let folder = release ?? resources
        let header = try Data(contentsOf: folder.appending(path: "manifest.json"))
        let manifest = try JSONDecoder().decode(Manifest.self, from: header)
        let active: ActivePack
        if release != nil {
            let file = folder.appending(path: manifest.cityID + ".metro")
            let archive = try Data(contentsOf: file)
            #expect(archive.starts(with: header))
            active = try await tmp.manager.install(file: file)
        } else {
            active = try await tmp.manager.load(city: manifest.cityID)
        }
        #expect(active.graph.version == manifest.version)
        #expect(active.graph.cityID == manifest.cityID)
        #expect(try Data(contentsOf: active.file) == Data(contentsOf: folder.appending(path: "city_" + manifest.cityID + ".sqlite")))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["METRO_MIRROR_DIRECTORY"] != nil))
    func mirrorDelivery() async throws {
        let tmp = try TestDirectory()
        let directory = URL(filePath: try #require(ProcessInfo.processInfo.environment["METRO_MIRROR_DIRECTORY"]))
        let header = try Data(contentsOf: directory.appending(path: "manifest.json"))
        let manifest = try JSONDecoder().decode(Manifest.self, from: header)
        let archive = try Data(contentsOf: directory.appending(path: "cn-shanghai.metro"))
        let keys = try String(contentsOf: resources.appending(path: "trust.txt"), encoding: .utf8)
        let installer = try PackManager(directory: tmp.url, baseline: tmp.url, publicKeys: keys)
        let installed = try await installer.install(archive, expected: manifest)
        #expect(installed.graph.cityID == "cn-shanghai")
        #expect(installed.graph.version >= (try shanghai.get()).version)
    }

    @Test func rejectTampering() async throws {
        let tmp = try TestDirectory()
        let current = try await tmp.manager.load(city: "cn-shanghai")
        #expect(current.origin == .bundled)
        let mirror = try #require(URL(string: "http://localhost/"))
        await #expect(throws: UpdateError.untrustedURL) {
            try await tmp.manager.update(city: current.graph.cityID, mirror: mirror, version: 0)
        }
        let next = current.graph.version + 1
        var archive = try tmp.package(version: next)
        archive[archive.count-1] ^= 1
        await #expect(throws: UpdateError.checksum) { try await tmp.manager.install(archive) }
        let wrong = try tmp.package(version: next, signer: Curve25519.Signing.PrivateKey())
        await #expect(throws: UpdateError.invalidSignature) { try await tmp.manager.install(wrong) }
        let bad = try tmp.package(version: next, alteration: "DELETE FROM directed_transfers WHERE id=0")
        await #expect(throws: CityError.invalidGraph) { try await tmp.manager.install(bad) }
        let stale = try tmp.package(version: next-1)
        await #expect(throws: UpdateError.oldVersion) { try await tmp.manager.install(stale) }
        #expect(try await tmp.manager.load(city: "cn-shanghai").origin == .bundled)
    }

    @Test func restoreAfterCorruption() async throws {
        let tmp = try TestDirectory()
        let city = "cn-shanghai"
        let g = try shanghai.get()
        var preferences = UserProfile()
        preferences.travel.personalWalks[g.transfers[0].key] = 540
        try tmp.user.save(preferences, for: city)
        for i in 1...3 {
            let active = try await tmp.manager.install(tmp.package(version: g.version + i))
            #expect(active.graph.version == g.version + i)
        }
        let db = try await tmp.manager.load(city: city).file
        try Data([0]).write(to: db)
        let rollback = try await tmp.manager.load(city: city)
        #expect(rollback.graph.version == g.version + 2)
        #expect(rollback.origin == .recovered)
        try Data([0]).write(to: rollback.file)
        let baseline = try await tmp.manager.load(city: city)
        #expect(baseline.graph.version == g.version)
        #expect(try tmp.user.profile(for: city) == preferences)
    }

    @Test func loadTiming() throws {
        var times: [Double] = []
        for _ in 0..<12 {
            let start = ContinuousClock.now
            let graph = try CityStore.load(shanghaiFile)
            times.append(milliseconds(start.duration(to: .now)))
            #expect(!graph.stations.isEmpty)
        }
        print("SQLite → CSR ms, median \(times.sorted()[6]), min \(times.min()!)")
    }
}
