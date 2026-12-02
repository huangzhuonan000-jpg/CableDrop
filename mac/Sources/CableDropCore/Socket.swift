import Darwin
import Foundation

struct LinkError: LocalizedError {
    let message: String
    init(_ key: String, _ arguments: String...) { message = Strings.render(key, arguments) }
    var errorDescription: String? { message }
}

// 文件描述符只有一个所有者。控制帧只读指定长度，给同一条流中的视频留好边界。
final class CableDropSocket {
    let fd: Int32

    init(taking fd: Int32) throws {
        guard fd >= 0 else { throw LinkError("Could not open the connection (code %@).", String(errno)) }
        self.fd = fd
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
    }

    deinit { Darwin.close(fd) }

    func setTimeout(seconds: Int) throws {
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        for option in [SO_RCVTIMEO, SO_SNDTIMEO] {
            guard setsockopt(fd, SOL_SOCKET, option, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout))) == 0
            else { throw LinkError("Could not set the connection timeout.") }
        }
    }

    func write(_ data: Data) throws {
        try data.withUnsafeBytes { raw in
            guard let start = raw.baseAddress else { return }
            var position = 0
            while position < raw.count {
                let n = Darwin.send(fd, start.advanced(by: position), raw.count - position, 0)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw LinkError("Disconnected or timed out while writing (code %@).", String(errno)) }
                position += n
            }
        }
    }

    // MSG_WAITALL 在断线时也可能返回最后一小段，照实提交这部分进度。
    func read(upTo limit: Int) throws -> Data {
        precondition(limit > 0)
        var data = Data(count: limit)
        let n = data.withUnsafeMutableBytes { raw -> Int in
            while true {
                let count = recv(fd, raw.baseAddress, limit, MSG_WAITALL)
                if count < 0 && errno == EINTR { continue }
                return count
            }
        }
        guard n > 0 else {
            throw LinkError(n == 0 ? L("Disconnected.") : L("Disconnected or timed out while reading (code %@).", String(errno)))
        }
        data.count = n
        return data
    }

    func readExactly(_ count: Int) throws -> Data {
        var result = Data()
        while result.count < count { result.append(try read(upTo: count - result.count)) }
        return result
    }

    func sendFrame<T: Encodable>(_ value: T) throws { try write(Wire.frame(value)) }

    func readFrame<T: Decodable>(_ type: T.Type) throws -> T {
        let body = try readExactly(Wire.length(readExactly(4)))
        do { return try JSONDecoder().decode(type, from: body) }
        catch { throw CableDropError("Unrecognized transfer frame. Check that both apps use the same protocol.") }
    }
}
