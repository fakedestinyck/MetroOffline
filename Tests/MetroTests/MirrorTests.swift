import CryptoKit
import Foundation
import os
@testable import MetroUpdate
import Testing

/// Feed HTTP responses to the real URLSession, signature verifier and atomic installer.
private final class MirrorResponses: URLProtocol {
    struct Trace: Sendable {
        var replies: [String: Result<Data, URLError>] = [:]
        var requests: [String] = []
    }
    static let trace = OSAllocatedUnfairLock(initialState: Trace())

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let response = Self.trace.withLock { state in
            state.requests.append(url.path)
            return state.replies[url.path]
        }
        if case .failure(let error) = response {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        let http = HTTPURLResponse(url: url, statusCode: response == nil ? 404 : 200,
                                   httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        if case .success(let bytes) = response { client?.urlProtocol(self, didLoad: bytes) }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite(.serialized) struct MirrorTests {
    @Test func defaultMirrorRespectsExplicitRemoval() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "mirror.cn-shanghai"
        #expect(PackManager.mirror(for: "cn-shanghai", defaults: defaults) ==
                "https://github.com/fakedestinyck/MetroOffline/releases/latest/download")
        #expect(defaults.object(forKey: key) == nil)
        #expect(!defaults.bool(forKey: "auto.cn-shanghai"))
        #expect(PackManager.mirror(for: "test-city", defaults: defaults).isEmpty)
        for saved in ["https://metro.invalid", ""] {
            defaults.set(saved, forKey: key)
            #expect(PackManager.mirror(for: "cn-shanghai", defaults: defaults) == saved)
        }
    }

    private func fetch(_ tmp: TestDirectory, from names: [String], version: Int) async throws -> ActivePack? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MirrorResponses.self]
        let urls = names.map { URL(string: "https://metro.invalid/" + $0)! }
        return try await tmp.manager.update(city: "cn-shanghai", mirrors: urls, version: version,
                                            configuration: configuration)
    }

    @Test func orderedFallback() async throws {
        let tmp = try TestDirectory()
        let version = try shanghai.get().version
        let archive = try tmp.package(version: version + 1)
        let invalid = try tmp.package(version: version + 1, signer: Curve25519.Signing.PrivateKey())
        let current = try Data(contentsOf: resources.appending(path: "manifest.json"))
        let header = archive.prefix(while: { $0 != 10 })
        var damaged = archive
        damaged[damaged.count - 1] ^= 1
        MirrorResponses.trace.withLock { [damaged] state in
            state = MirrorResponses.Trace(replies: [
                "/slow/manifest.json": .failure(URLError(.timedOut)),
                "/stale/manifest.json": .success(current),
                "/invalid/manifest.json": .success(invalid.prefix(while: { $0 != 10 })),
                "/damaged/manifest.json": .success(header),
                "/damaged/cn-shanghai.metro": .success(damaged),
                "/ready/manifest.json": .success(header),
                "/ready/cn-shanghai.metro": .success(archive)
            ])
        }
        let pack = try await fetch(tmp, from: ["slow", "slow/", "absent", "stale", "invalid", "damaged", "ready", "unused"],
                                   version: version)
        #expect(pack?.graph.version == version + 1)
        #expect(try await tmp.manager.load(city: "cn-shanghai").graph.version == version + 1)
        let requests = MirrorResponses.trace.withLock { $0.requests }
        #expect(requests == ["/slow/manifest.json", "/absent/manifest.json", "/stale/manifest.json",
                             "/invalid/manifest.json", "/damaged/manifest.json", "/damaged/cn-shanghai.metro",
                             "/ready/manifest.json", "/ready/cn-shanghai.metro"])
    }

    @Test func exhaustedMirrorsKeepTheBaseline() async throws {
        let tmp = try TestDirectory()
        let version = try shanghai.get().version
        let header = try tmp.package(version: version + 1).prefix(while: { $0 != 10 })
        let current = try Data(contentsOf: resources.appending(path: "manifest.json"))
        MirrorResponses.trace.withLock {
            $0 = MirrorResponses.Trace(replies: [
                "/current/manifest.json": .success(current),
                "/partial/manifest.json": .success(header),
                "/offline/manifest.json": .failure(URLError(.notConnectedToInternet)),
                "/cancel/manifest.json": .failure(URLError(.cancelled))
            ])
        }
        let unchanged = try await fetch(tmp, from: ["current", "offline"], version: version)
        #expect(unchanged == nil)
        await #expect(throws: URLError(.badServerResponse)) {
            try await fetch(tmp, from: ["partial", "current"], version: version)
        }
        let cancellation = await #expect(throws: URLError.self) {
            try await fetch(tmp, from: ["cancel", "current"], version: version)
        }
        #expect(cancellation?.code == .cancelled)
        #expect(MirrorResponses.trace.withLock { $0.requests.last } == "/cancel/manifest.json")
        #expect(try await tmp.manager.load(city: "cn-shanghai").origin == .bundled)
    }

    @Test func onlyHTTPSDirectories() async throws {
        let tmp = try TestDirectory()
        for value in ["http://unsafe.invalid", "https://user@metro.invalid", "https://metro.invalid/?key=1",
                      "https://metro.invalid/path#fragment", "file:///archive"] {
            let url = try #require(URL(string: value))
            await #expect(throws: UpdateError.untrustedURL) {
                try await tmp.manager.update(city: "cn-shanghai", mirrors: [url], version: 0)
            }
        }
    }
}
