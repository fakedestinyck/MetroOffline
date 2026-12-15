import CryptoKit
import Foundation
import GRDB
import MetroCore
import MetroStore
import MetroUpdate
import Testing

let project = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let resources = project.appending(path: "App/Resources")
let shanghaiFile = ProcessInfo.processInfo.environment["METRO_CANDIDATE"].map { URL(filePath: $0) }
    ?? resources.appending(path: "city_cn-shanghai.sqlite")
let shanghai = Result { try CityStore.load(shanghaiFile, checkIntegrity: true) }

extension TransitGraphSnapshot {
    func id(_ name: String) throws -> Int {
        try #require(stations.first { $0.name == name }).id
    }

    func stop(_ name: String, _ line: String) throws -> Int {
        let id = try id(name)
        return try #require(stationStops[id].first { lines[stops[$0].line].code == line })
    }
}

func milliseconds(_ duration: Duration) -> Double {
    let seconds = duration.components
    return Double(seconds.seconds)*1000 + Double(seconds.attoseconds)/1e15
}

final class TestDirectory {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let key = Curve25519.Signing.PrivateKey()
    let user: UserStore
    let manager: PackManager

    init() throws {
        user = try UserStore(directory: url)
        let keys = try String(contentsOf: resources.appending(path: "trust.txt"), encoding: .utf8)
        manager = try PackManager(directory: url, baseline: resources,
                                  publicKeys: keys + "\n" + key.publicKey.rawRepresentation.base64EncodedString())
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func tinyCity() throws -> URL {
        let file = url.appending(path: "tiny.sqlite")
        let schema = try String(contentsOf: project.appending(path: "DataPipeline/schema.sql"), encoding: .utf8)
        let queue = try DatabaseQueue(path: file.path)
        try queue.writeWithoutTransaction { db in
            try db.execute(sql: schema)
            try db.execute(sql: """
            INSERT INTO metadata VALUES ('test-city','验证城','Asia/Shanghai',1,'2026-12-15','Swift Testing');
            INSERT INTO lines VALUES ('test-city',0,'A','河岸线','metro','102030','FFFFFF','102030');
            INSERT INTO stations VALUES
            ('test-city',0,'west','西岸','West','xian','xa','',30,120,'',0.2,0.5,90),
            ('test-city',1,'east','东岸','East','dongan','da','',30,120.03,'',0.8,0.5,90);
            INSERT INTO stops VALUES ('test-city',0,'A1',0,0,180,0),('test-city',1,'A2',1,0,180,0);
            INSERT INTO segments VALUES ('test-city',0,1,120,'test'),('test-city',1,0,120,'test');
            INSERT INTO service_patterns VALUES
            ('test-city',0,0,'东岸',1,'regular',15,0,0),('test-city',1,0,'西岸',-1,'regular',15,0,0);
            INSERT INTO pattern_stops VALUES
            ('test-city',0,0,0,18000,82800,0,1),('test-city',0,1,1,18120,82920,120,0),
            ('test-city',1,0,1,18000,82800,0,1),('test-city',1,1,0,18120,82920,120,0);
            INSERT INTO frequencies VALUES ('test-city',0,1,14400,100800,300,420);
            """)
        }
        return file
    }

    func package(file: URL = shanghaiFile, city: String = "cn-shanghai", version: Int,
                 alteration: String = "", signer: Curve25519.Signing.PrivateKey? = nil) throws -> Data {
        let path = url.appending(path: UUID().uuidString)
        try FileManager.default.copyItem(at: file, to: path)
        let q = try DatabaseQueue(path: path.path)
        try q.write { db in
            try db.execute(sql: "UPDATE metadata SET version=?", arguments: [version])
            if !alteration.isEmpty { try db.execute(sql: alteration) }
        }
        try q.close()
        let data = try Data(contentsOf: path)
        let packed = try (data as NSData).compressed(using: .lzfse) as Data
        func digest(_ input: Data) -> String {
            SHA256.hash(data: input).map { String(format: "%02x", $0) }.joined()
        }
        let a = digest(data), b = digest(packed)
        let message = "metro-v1|\(city)|\(version)|\(data.count)|\(packed.count)|\(a)|\(b)"
        let signature = try (signer ?? key).signature(for: Data(message.utf8))
        let manifest: [String: Any] = ["cityID": city, "version": version, "schema": 1, "size": data.count,
                                       "packedSize": packed.count, "sha256": a, "packedSHA256": b,
                                       "signature": signature.base64EncodedString()]
        return try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys) + Data([10]) + packed
    }
}
