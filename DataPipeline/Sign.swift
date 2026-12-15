import CryptoKit
import Foundation

// A .metro file is one JSON line plus the LZFSE body. Both forms bind the same SQLite digest.
func hash(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

enum SigningError: Error { case arguments, key, trust, roundTrip }

let args = CommandLine.arguments
let files = FileManager.default
if args.count == 4 && args[1] == "keygen" {
    let secret = Curve25519.Signing.PrivateKey()
    guard !files.fileExists(atPath: args[2]), !files.fileExists(atPath: args[3]) else {
        throw SigningError.key
    }
    guard files.createFile(atPath: args[2], contents: secret.rawRepresentation.base64EncodedData(),
                           attributes: [.posixPermissions: 0o600]) else { throw SigningError.key }
    try secret.publicKey.rawRepresentation.base64EncodedData().write(to: URL(filePath: args[3]))
} else if args.count == 7 && args[1] == "sign" {
    let db = try Data(contentsOf: URL(filePath: args[2]))
    let target = URL(filePath: args[3], directoryHint: .isDirectory)
    let city = args[4]
    guard let version = Int(args[5]),
          let bytes = Data(base64Encoded: ProcessInfo.processInfo.environment["METRO_SIGNING_KEY"] ?? "") else {
        throw SigningError.arguments
    }
    let secret = try Curve25519.Signing.PrivateKey(rawRepresentation: bytes)
    let trusted = try String(contentsOf: URL(filePath: args[6]), encoding: .utf8)
    guard trusted.split(whereSeparator: \.isWhitespace).contains(Substring(secret.publicKey.rawRepresentation.base64EncodedString())) else {
        throw SigningError.trust
    }
    let packed = try (db as NSData).compressed(using: .lzfse) as Data
    let digest = hash(db)
    let archiveDigest = hash(packed)
    let header = "metro-v1|\(city)|\(version)|\(db.count)|\(packed.count)|\(digest)|\(archiveDigest)"
    let signature = try secret.signature(for: Data(header.utf8))
    let manifest: [String: Any] = ["cityID": city, "version": version, "schema": 1, "size": db.count,
                                   "packedSize": packed.count, "sha256": digest, "packedSHA256": archiveDigest,
                                   "signature": signature.base64EncodedString()]
    let json = try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys, .withoutEscapingSlashes])
    guard secret.publicKey.isValidSignature(signature, for: Data(header.utf8)),
          try (packed as NSData).decompressed(using: .lzfse) as Data == db else { throw SigningError.roundTrip }
    try files.createDirectory(at: target, withIntermediateDirectories: true)
    try (json + Data([10])).write(to: target.appending(path: "manifest.json"), options: .atomic)
    try (json + Data([10]) + packed).write(to: target.appending(path: city + ".metro"), options: .atomic)
    print("\(city) v\(version) · \(db.count) → \(packed.count) · \(digest)")
} else {
    throw SigningError.arguments
}
