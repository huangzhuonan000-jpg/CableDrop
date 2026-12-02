import CryptoKit
import Foundation

struct CableDropError: LocalizedError {
    let detail: DisplayMessage
    var message: String { detail.text }
    init(_ key: String, _ arguments: String...) { detail = DisplayMessage(key: key, arguments: arguments) }
    init(detail: DisplayMessage) { self.detail = detail }
    var errorDescription: String? { message }
}

enum Wire {
    static let service = "CableDrop"
    static let version = 1
    static let port: UInt16 = 49321
    static let maxHeader = 64 * 1024
    static let chunk = 1024 * 1024

    static func frame<T: Encodable>(_ value: T) throws -> Data {
        let body = try JSONEncoder().encode(value)
        guard (1...maxHeader).contains(body.count) else { throw CableDropError("The transfer header is too large.") }
        var length = UInt32(body.count).bigEndian
        var packet = withUnsafeBytes(of: &length) { Data($0) }
        packet.append(body)
        return packet
    }

    static func length(_ prefix: Data) throws -> Int {
        guard prefix.count == 4 else { throw CableDropError("Incomplete frame length.") }
        let n = prefix.reduce(0) { ($0 << 8) | Int($1) }
        guard (1...maxHeader).contains(n) else { throw CableDropError("Invalid frame length.") }
        return n
    }

    static func offset(_ received: Int64, in size: Int64) throws -> Int64 {
        guard received >= 0, received <= size else { throw CableDropError("The resume offset is outside the file.") }
        return received
    }

    static func validateHash(bytes: Int64, actual: String, offer: Offer, end: End) throws {
        guard bytes == offer.size, end.kind == "end", end.id == offer.id,
              end.sha256 == offer.sha256, actual == end.sha256 else {
            throw CableDropError("Size or SHA-256 mismatch. Resend the original file.")
        }
    }
}

extension SHA256.Digest {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

func hashFile(_ url: URL) throws -> (bytes: Int64, digest: String) {
    try hashFile(url, checking: {})
}

func hashFile(_ url: URL, checking: () throws -> Void) throws -> (bytes: Int64, digest: String) {
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    var hash = SHA256()
    var count: Int64 = 0
    while true {
        try checking()
        let bytes = try autoreleasepool { () -> Int in
            guard let block = try file.read(upToCount: Wire.chunk), !block.isEmpty else { return 0 }
            hash.update(data: block)
            return block.count
        }
        if bytes == 0 { break }
        count += Int64(bytes)
    }
    return (count, hash.finalize().hex)
}

struct Offer: Codable, Equatable {
    let version: Int
    let id: String
    let name: String
    let size: Int64
    let benchmark: Bool
    let sha256: String

    init(name: String, size: Int64, benchmark: Bool, sha256: String) {
        version = Wire.version
        self.name = name
        self.size = size
        self.benchmark = benchmark
        self.sha256 = sha256
        // 同一份文件重开命令也能续传。测速的每轮必须重新发送所有字节。
        let key = benchmark ? UUID().uuidString : "\(sha256)/\(size)/\(name)"
        id = SHA256.hash(data: Data(key.utf8)).hex
    }

    func validate() throws {
        func isDigest(_ s: String) -> Bool {
            s.utf8.count == 64 && s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        guard version == Wire.version, isDigest(id), isDigest(sha256), size > 0,
              !name.isEmpty, name.utf8.count <= 255, name != ".", name != "..",
              !name.contains("/"), !name.contains("\\"), name.rangeOfCharacter(from: .controlCharacters) == nil
        else { throw CableDropError("Invalid file offer or incompatible protocol version.") }
    }
}

struct End: Codable {
    var kind = "end"
    let id: String
    let sha256: String
}

enum Destination: String, Codable {
    case libraryAddOnly, benchmark
    var description: String {
        switch self {
        case .libraryAddOnly: return L("Saved to iPhone Photos › Recently Saved")
        case .benchmark: return L("Benchmark verified and discarded")
        }
    }
}

struct Receipt: Codable, Equatable {
    let id: String
    let bytes: Int64
    let sha256: String
    let destination: Destination
    let photoSeconds: Double

    func check(_ offer: Offer) throws {
        guard id == offer.id, bytes == offer.size, sha256 == offer.sha256,
              (destination == .benchmark) == offer.benchmark,
              photoSeconds.isFinite, photoSeconds >= 0 else { throw CableDropError("The iPhone receipt does not match the file.") }
    }
}

struct Reply: Codable {
    enum Status: String, Codable { case ready, done, failed }
    let status: Status
    let id: String
    var offset: Int64?
    var receipt: Receipt?
    var problem: DisplayMessage?
}

func monotonicTime() -> Double { ProcessInfo.processInfo.systemUptime }

struct Hello: Codable {
    var command = "hello"
    var service = Wire.service
    var version = Wire.version

    func validate() throws {
        guard command == "hello", service == Wire.service, version == Wire.version else {
            throw CableDropError("The two apps use different protocol versions.")
        }
    }
}

struct PhoneStatus: Codable {
    var service = Wire.service
    var version = Wire.version
    let name: String
    let expiry: Date?

    func validate() throws {
        guard service == Wire.service, version == Wire.version else {
            throw CableDropError("The two apps use different protocol versions.")
        }
    }
}
