import Darwin
import Foundation

struct Attempt {
    let receipt: Receipt
    let offset: Int64
    let seconds: Double
    let previouslySaved: Bool
}

struct Sender {
    var open: (String) throws -> CableDropSocket = { serial in
        try USBMux.connect(phone: USBMux.select(USBMux.devices(), serial: serial))
    }
    var beforeEnd: () throws -> Void = {}
    var checkUnplug = false
    var progress: (Int64, Int64, Double) -> Void = { _, _, _ in }
    var notice: (String) -> Void = { print($0) }

    private func reply(_ socket: CableDropSocket, offer: Offer) throws -> Reply {
        let result = try socket.readFrame(Reply.self)
        if result.status == .failed { throw CableDropError(detail: result.problem ?? DisplayMessage(key: "The iPhone could not process the file.")) }
        guard result.id == offer.id else { throw CableDropError("The iPhone replied to a different transfer.") }
        return result
    }

    func attempt(_ socket: CableDropSocket, input: FileHandle, offer: Offer) throws -> Attempt {
        try socket.sendFrame(offer)
        let answer = try reply(socket, offer: offer)
        if answer.status == .done, let receipt = answer.receipt, !offer.benchmark {
            try receipt.check(offer)
            return Attempt(receipt: receipt, offset: offer.size, seconds: 0, previouslySaved: true)
        }
        guard answer.status == .ready, let start = answer.offset else { throw CableDropError("The iPhone did not return a resume offset.") }
        let offset = try Wire.offset(start, in: offer.size)
        guard !offer.benchmark || offset == 0 else { throw CableDropError("A benchmark must start at byte zero.") }
        if offset > 0 { notice(L("Resuming from byte %@.", String(offset))) }
        try input.seek(toOffset: UInt64(offset))
        let slowFirstPass = checkUnplug && offset == 0 && !offer.benchmark
        let chunk = slowFirstPass ? Int(min(Int64(Wire.chunk), max(1, offer.size / 80))) : Wire.chunk
        if slowFirstPass { notice(L("Unplug after progress starts, then reconnect after the Mac reports the interruption.")) }
        var sent = offset
        let begin = monotonicTime()
        var previous = begin
        var previousBytes = offset
        while sent < offer.size {
            let limit = Int(min(Int64(chunk), offer.size - sent))
            let bytes: Int
            do {
                bytes = try autoreleasepool {
                    guard let block = try input.read(upToCount: limit), !block.isEmpty else {
                        throw CableDropError("The source file shrank during transfer. Wait for the export to finish.")
                    }
                    try socket.write(block)
                    return block.count
                }
            } catch let lost as LinkError {
                // 例如手机写满时，错误回报可能在 Mac 发完剩余字节前已经到达。
                try? socket.setTimeout(seconds: 2)
                if let pending = try? socket.readFrame(Reply.self), pending.status == .failed, pending.id == offer.id {
                    throw CableDropError(detail: pending.problem ?? DisplayMessage(key: "The iPhone could not receive the file."))
                }
                throw lost
            }
            sent += Int64(bytes)
            if slowFirstPass && sent < offer.size { Thread.sleep(forTimeInterval: 0.5) }
            let now = monotonicTime()
            if now - previous >= 0.5 || sent == offer.size {
                progress(sent, offer.size, Double(sent - previousBytes) / max(now - previous, 0.000001) / 1e6)
                previous = now
                previousBytes = sent
            }
        }
        try beforeEnd()
        try socket.sendFrame(End(id: offer.id, sha256: offer.sha256))
        // 大视频落盘复核、首次照片授权和 PhotoKit 导入可能比传输本身耗时更久。
        if !offer.benchmark {
            notice(L("Sent. Waiting for the iPhone to verify and save to Photos."))
            try socket.setTimeout(seconds: 600)
        }
        let final = try reply(socket, offer: offer)
        let elapsed = monotonicTime() - begin
        guard final.status == .done, let receipt = final.receipt else { throw CableDropError("No completion receipt from the iPhone.") }
        try receipt.check(offer)
        return Attempt(receipt: receipt, offset: offset, seconds: elapsed, previouslySaved: false)
    }

    func send(input: FileHandle, offer: Offer, serial: String) throws -> (Attempt, Int) {
        var drops = 0
        var socket = try open(serial)
        while true {
            do { return (try attempt(socket, input: input, offer: offer), drops) }
            catch let failure as LinkError {
                drops += 1
                guard !offer.benchmark else { throw failure }
                notice(L("Disconnected. Reconnect the same iPhone and open CableDrop within three minutes to resume."))
                // 立即关闭旧端点，使手机从阻塞读取中返回，释放串行接收器。
                Darwin.shutdown(socket.fd, SHUT_RDWR)
                let deadline = monotonicTime() + 180
                while true {
                    Thread.sleep(forTimeInterval: 1)
                    do { socket = try open(serial); break }
                    catch is LinkError {
                        if monotonicTime() < deadline { continue }
                        throw CableDropError("Still disconnected. Resend the same file after reconnecting to resume.")
                    }
                }
            }
        }
    }
}
