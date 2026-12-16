import CryptoKit
import Foundation
import MetroCore
import MetroStore
import os

#if DEBUG
/// Enabled only by the offline acceptance runner. Record attempts, then fail before DNS.
private final class OfflineAudit: URLProtocol {
    static let attempts = OSAllocatedUnfairLock(initialState: 0)
    static let marker = ProcessInfo.processInfo.environment["METRO_OFFLINE_AUDIT"].map {
        URL.cachesDirectory.appending(path: "metro-offline-" + $0)
    }
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.scheme == "http" || request.url?.scheme == "https"
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let count = Self.attempts.withLock { $0 += 1; return $0 }
        FileManager.default.createFile(atPath: Self.marker!.appendingPathExtension("attempt").path,
                                       contents: Data(String(count).utf8))
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
    override func stopLoading() {}
}
#endif

public struct ActivePack: Sendable {
    public enum Origin: Sendable { case bundled, installed, recovered }
    public let graph: TransitGraphSnapshot
    public let file: URL
    public let origin: Origin
}

/// One signed directory per version keeps the manifest and SQLite bytes in a single atomic swap.
public actor PackManager {
    public static func mirror(for city: String, defaults: UserDefaults = .standard) -> String {
        let key = "mirror." + city
        if city == "cn-shanghai", defaults.object(forKey: key) == nil {
            return "https://github.com/fakedestinyck/MetroOffline/releases/latest/download"
        }
        return defaults.string(forKey: key) ?? ""
    }

    private let root: URL
    private let baseline: URL
    private let trust: [Curve25519.Signing.PublicKey]
    private let files = FileManager.default
    private let log = Logger(subsystem: "MetroOffline", category: "Packages")

    public init(directory: URL, baseline: URL, publicKeys: String) throws {
        #if DEBUG
        if let marker = OfflineAudit.marker {
            _ = URLProtocol.registerClass(OfflineAudit.self)
            try Data().write(to: marker.appendingPathExtension("armed"))
        }
        #endif
        root = directory.appending(path: "Packs")
        self.baseline = baseline
        trust = try publicKeys.split(whereSeparator: \.isWhitespace).map {
            guard let data = Data(base64Encoded: String($0)) else { throw UpdateError.invalidSignature }
            return try Curve25519.Signing.PublicKey(rawRepresentation: data)
        }
    }

    private func verified(_ data: Data, city: String? = nil) throws -> Manifest {
        let manifest = try JSONDecoder().decode(Manifest.self, from: data)
        try manifest.authenticate(trust: trust)
        if let city, manifest.cityID != city { throw UpdateError.wrongCity }
        return manifest
    }

    private func open(_ folder: URL, city: String, origin: ActivePack.Origin) throws -> ActivePack {
        let manifest = try verified(Data(contentsOf: folder.appending(path: "manifest.json")), city: city)
        let file = folder.appending(path: "city_\(city).sqlite")
        try manifest.verify(Data(contentsOf: file, options: .mappedIfSafe))
        let graph = try CityStore.load(file, checkIntegrity: true)
        guard graph.cityID == city, graph.version == manifest.version else { throw UpdateError.incompatible }
        return ActivePack(graph: graph, file: file, origin: origin)
    }

    public func cities() throws -> [String] {
        let bundled = try verified(Data(contentsOf: baseline.appending(path: "manifest.json")))
        var cities = [bundled.cityID]
        if files.fileExists(atPath: root.path) {
            for name in try files.contentsOfDirectory(atPath: root.path).sorted() where name != bundled.cityID {
                let folder = root.appending(path: name).appending(path: "current")
                if (try? verified(Data(contentsOf: folder.appending(path: "manifest.json")), city: name)) != nil {
                    cities.append(name)
                }
            }
        }
        return cities
    }

    public func load(city: String) throws -> ActivePack {
        let directory = root.appending(path: city)
        let current = directory.appending(path: "current")
        let previous = directory.appending(path: "previous")
        if files.fileExists(atPath: current.path) {
            do {
                let active = try open(current, city: city, origin: .installed)
                if let builtIn = try? verified(Data(contentsOf: baseline.appending(path: "manifest.json")), city: city),
                   active.graph.version < builtIn.version {
                    return try open(baseline, city: city, origin: .bundled)
                }
                return active
            } catch {
                log.error("Failed to verify installed city. Restoring a trusted copy. \(error.localizedDescription)")
            }
        }
        if files.fileExists(atPath: previous.path), let healthy = try? open(previous, city: city, origin: .recovered) {
            do {
                try replace(current, with: previous, backup: false)
                return try open(current, city: city, origin: .recovered)
            } catch {
                log.error("Rollback swap failed. Reading backup directly. \(error.localizedDescription)")
                return healthy
            }
        }
        return try open(baseline, city: city, origin: files.fileExists(atPath: current.path) ? .recovered : .bundled)
    }

    private func replace(_ destination: URL, with staged: URL, backup: Bool) throws {
        if files.fileExists(atPath: destination.path) {
            _ = try files.replaceItemAt(destination, withItemAt: staged, backupItemName: backup ? "previous" : nil,
                                        options: backup ? [.withoutDeletingBackupItem, .usingNewMetadataOnly] : [.usingNewMetadataOnly])
        } else {
            try files.moveItem(at: staged, to: destination)
        }
    }

    public func install(file: URL) throws -> ActivePack {
        try install(Data(contentsOf: file, options: .mappedIfSafe))
    }

    public func install(_ archive: Data, expected: Manifest? = nil) throws -> ActivePack {
        guard let end = archive.prefix(8192).firstIndex(of: 10) else { throw UpdateError.incompatible }
        let header = archive.prefix(upTo: end)
        let manifest = try verified(header)
        if let expected, manifest != expected { throw UpdateError.checksum }
        let city = manifest.cityID
        let directory = root.appending(path: city)
        let current = directory.appending(path: "current")
        if let old = try? load(city: city), old.graph.version >= manifest.version { throw UpdateError.oldVersion }
        let bytes = try manifest.unpack(Data(archive.dropFirst(header.count + 1)))
        let staged = directory.appending(path: UUID().uuidString)
        try files.createDirectory(at: staged, withIntermediateDirectories: true)
        defer { if files.fileExists(atPath: staged.path) { try? files.removeItem(at: staged) } }
        try header.write(to: staged.appending(path: "manifest.json"))
        try bytes.write(to: staged.appending(path: "city_\(city).sqlite"))
        _ = try open(staged, city: city, origin: .installed)
        try replace(current, with: staged, backup: true)
        do {
            return try open(current, city: city, origin: .installed)
        } catch {
            _ = try load(city: city)
            throw error
        }
    }

    public func update(city: String, mirror: URL, version: Int) async throws -> ActivePack? {
        try await update(city: city, mirrors: [mirror], version: version)
    }

    public func update(city: String, mirrors: [URL], version: Int) async throws -> ActivePack? {
        let configuration = URLSessionConfiguration.ephemeral
        #if DEBUG
        if OfflineAudit.marker != nil { configuration.protocolClasses = [OfflineAudit.self] }
        #endif
        return try await update(city: city, mirrors: mirrors, version: version, configuration: configuration)
    }

    func update(city: String, mirrors: [URL], version: Int,
                configuration: URLSessionConfiguration) async throws -> ActivePack? {
        guard !mirrors.isEmpty, mirrors.allSatisfy({
            $0.scheme?.lowercased() == "https" && $0.host?.isEmpty == false &&
            $0.user == nil && $0.password == nil && $0.query == nil && $0.fragment == nil
        }) else { throw UpdateError.untrustedURL }

        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 25
        let session = URLSession(configuration: configuration, delegate: HTTPSRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        func fetch(_ url: URL) async throws -> Data {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            return data
        }

        var seen = Set<URL>()
        var lastError: Error?
        var checked = false
        var newer = false
        for directory in mirrors {
            let index = directory.appending(path: "manifest.json")
            guard seen.insert(index).inserted else { continue }
            try Task.checkCancellation()
            do {
                let manifest = try verified(await fetch(index), city: city)
                checked = true
                // A lagging mirror must not hide an update available on a later one.
                guard manifest.version > version else { continue }
                newer = true
                let archive = try await fetch(directory.appending(path: city + ".metro"))
                try Task.checkCancellation()
                return try install(archive, expected: manifest)
            } catch {
                try Task.checkCancellation()
                if error is CancellationError || (error as? URLError)?.code == .cancelled { throw error }
                lastError = error
            }
        }
        if let lastError, !checked || newer { throw lastError }
        return nil
    }
}

private final class HTTPSRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        request.url?.scheme?.lowercased() == "https" ? request : nil
    }
}
