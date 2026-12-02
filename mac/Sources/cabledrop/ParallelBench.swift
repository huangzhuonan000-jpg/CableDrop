import CryptoKit
import Darwin
import Foundation

func randomSample(size: Int64) throws -> (FileHandle, String) {
    var path = Array("/tmp/cabledrop-bench.XXXXXX".utf8CString)
    let fd = mkstemp(&path)
    guard fd >= 0 else { throw CableDropError("Could not create a temporary benchmark file.") }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    guard unlink(path) == 0 else { throw CableDropError("Could not remove the temporary benchmark file.") }
    var remaining = size
    var hash = SHA256()
    while remaining > 0 {
        let bytes = Int(min(Int64(Wire.chunk), remaining))
        try autoreleasepool {
            var block = Data(count: bytes)
            block.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
            try file.write(contentsOf: block)
            hash.update(data: block)
        }
        remaining -= Int64(bytes)
    }
    return (file, hash.finalize().hex)
}

private final class BenchBatch {
    private let lock = NSLock()
    private(set) var successes = 0
    private(set) var failure: Error?
    func add(_ error: Error?) {
        lock.lock(); defer { lock.unlock() }
        if let error { failure = error } else { successes += 1 }
    }
}

// 总量固定，样本准备和打开 USB 端口均在计时前完成，各路均确认散列后停表。
func compareStreams(size: Int64, runs: Int, streams: Int, connect: () throws -> CableDropSocket) throws {
    guard (1...4).contains(streams), size >= Int64(streams) else { throw CableDropError("Choose between one and four benchmark streams.") }
    let samples = try (0..<streams).map { lane -> (FileHandle, Int64, String) in
        let n = size / Int64(streams) + (Int64(lane) < size % Int64(streams) ? 1 : 0)
        let (file, hash) = try randomSample(size: n)
        return (file, n, hash)
    }
    defer { for sample in samples { try? sample.0.close() } }
    for round in 1...runs {
        let sockets = try samples.map { _ in try connect() }
        let offers = samples.map { Offer(name: L("Benchmark"), size: $0.1, benchmark: true, sha256: $0.2) }
        let batch = BenchBatch()
        let start = monotonicTime()
        DispatchQueue.concurrentPerform(iterations: streams) { index in
            do {
                _ = try Sender().attempt(sockets[index], input: samples[index].0, offer: offers[index])
                batch.add(nil)
            } catch { batch.add(error) }
        }
        let seconds = monotonicTime() - start
        if let error = batch.failure { throw error }
        guard batch.successes == streams else { throw CableDropError("A stream did not return a receipt.") }
        print(String(format: L("Streams %d, run %d: %lld bytes in %.3f s, %.2f MB/s. All hashes verified."), streams,round,size,seconds,Double(size)/1e6/seconds))
    }
}
