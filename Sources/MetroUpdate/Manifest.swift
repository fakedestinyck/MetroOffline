import Compression
import CryptoKit
import Foundation

public enum UpdateError: Error, LocalizedError, Equatable {
    case invalidSignature, wrongCity, incompatible, checksum, unpack, untrustedURL, oldVersion

    public var errorDescription: String {
        switch self {
        case .invalidSignature: "数据包签名不可信"
        case .wrongCity: "城市与数据包不符"
        case .incompatible: "数据包格式或版本不兼容"
        case .checksum: "数据包校验失败"
        case .unpack: "数据包解压失败"
        case .untrustedURL: "请使用 HTTPS 镜像地址"
        case .oldVersion: "当前版本已是最新"
        }
    }
}

public struct Manifest: Codable, Sendable, Equatable {
    public let cityID: String
    public let version, schema, size, packedSize: Int
    public let sha256, packedSHA256, signature: String

    public var message: Data {
        Data("metro-v1|\(cityID)|\(version)|\(size)|\(packedSize)|\(sha256)|\(packedSHA256)".utf8)
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func authenticate(trust: [Curve25519.Signing.PublicKey]) throws {
        guard schema == 1, (1...128*1024*1024).contains(size), (1...128*1024*1024).contains(packedSize),
              !cityID.isEmpty, cityID.utf8.allSatisfy({ $0 == 45 || (97...122).contains($0) || (48...57).contains($0) })
        else { throw UpdateError.incompatible }
        guard let bytes = Data(base64Encoded: signature),
              trust.contains(where: { $0.isValidSignature(bytes, for: message) })
        else { throw UpdateError.invalidSignature }
    }

    func verify(_ file: Data) throws {
        guard file.count == size, Self.digest(file) == sha256 else { throw UpdateError.checksum }
    }

    func unpack(_ body: Data) throws -> Data {
        guard body.count == packedSize, Self.digest(body) == packedSHA256 else { throw UpdateError.checksum }
        var data = Data(count: size)
        let count = data.withUnsafeMutableBytes { out in
            body.withUnsafeBytes { input in
                compression_decode_buffer(out.bindMemory(to: UInt8.self).baseAddress!, size,
                                          input.bindMemory(to: UInt8.self).baseAddress!, packedSize,
                                          nil, COMPRESSION_LZFSE)
            }
        }
        guard count == size else { throw UpdateError.unpack }
        try verify(data)
        return data
    }
}
