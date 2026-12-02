import CryptoKit
import Foundation
import UniformTypeIdentifiers

enum MediaKind {
    case image, video

    static func of(_ name: String) throws -> Self {
        guard let type = UTType(filenameExtension: (name as NSString).pathExtension) else {
            throw CableDropError("This file has no recognized image or video extension.")
        }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .movie) { return .video }
        throw CableDropError("CableDrop accepts images and videos.")
    }
}

struct UncertainSave: Error {}

struct ReceivedItem: Identifiable, Hashable {
    let id: String
    let name: String
    let bytes: Int64
    let date: Date
}

enum ReceiveEvent {
    case debugBenchmark(Bool)
    case connected
    case receiving(Offer, Int64, Double)
    case checking
    case saving
    case finished(Receipt)
    case stopped(String)
}

struct TransferStore {
    let temporary: URL
    let receipts: URL
    private let files = FileManager.default

    private struct Journal: Codable {
        let offer: Offer
        // 空回执表示已经开始存照片，崩溃后不盲目重复导入。
        let receipt: Receipt?
        var savedAt: Date?
    }

    init(temporary: URL, receipts: URL) throws {
        self.temporary = temporary
        self.receipts = receipts
        for url in [temporary, receipts] {
            try files.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    private func directory(_ offer: Offer) -> URL { temporary.appendingPathComponent(offer.id) }
    private func journal(_ offer: Offer) -> URL { receipts.appendingPathComponent(offer.id + ".json") }

    private func stagedFile(_ offer: Offer) -> URL {
        let suffix = (offer.name as NSString).pathExtension.lowercased()
        return directory(offer).appendingPathComponent("media").appendingPathExtension(suffix)
    }

    func result(for offer: Offer, beforeCleanup: ((URL, Offer) -> Void)? = nil) throws -> Receipt? {
        let path = journal(offer)
        guard files.fileExists(atPath: path.path) else { return nil }
        let record = try JSONDecoder().decode(Journal.self, from: Data(contentsOf: path))
        guard record.offer == offer else { throw CableDropError("Another file already uses this transfer ID.") }
        guard let receipt = record.receipt else {
            throw CableDropError("The previous save was interrupted. Check Photos before trying again to avoid a duplicate.")
        }
        try receipt.check(offer)
        let file = stagedFile(offer)
        if files.fileExists(atPath: file.path) { beforeCleanup?(file, offer) }
        try discardFile(offer)
        return receipt
    }

    func prepare(_ offer: Offer) throws -> (url: URL, offset: Int64) {
        try offer.validate()
        _ = try MediaKind.of(offer.name)
        let folder = directory(offer)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let meta = folder.appendingPathComponent("offer.json")
        if files.fileExists(atPath: meta.path) {
            let saved = try JSONDecoder().decode(Offer.self, from: Data(contentsOf: meta))
            guard saved == offer else { throw CableDropError("The file does not match the previous transfer.") }
        } else {
            try JSONEncoder().encode(offer).write(to: meta, options: .atomic)
        }
        let url = stagedFile(offer)
        if !files.fileExists(atPath: url.path), !files.createFile(atPath: url.path, contents: nil) {
            throw CableDropError("Could not create a staging file. Check free space on the iPhone.")
        }
        let attributes = try files.attributesOfItem(atPath: url.path)
        guard let size = attributes[.size] as? NSNumber else { throw CableDropError("Could not read the file size.") }
        return (url, try Wire.offset(size.int64Value, in: offer.size))
    }

    func record(_ offer: Offer, _ receipt: Receipt?) throws {
        try JSONEncoder().encode(Journal(offer: offer, receipt: receipt, savedAt: receipt == nil ? nil : Date())).write(to: journal(offer), options: .atomic)
    }

    func recent(limit: Int = 10) throws -> [ReceivedItem] {
        guard limit > 0 else { return [] }
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let entries = try files.contentsOfDirectory(at: receipts, includingPropertiesForKeys: keys)
            .filter { $0.pathExtension == "json" }
            .map { ($0, (try? $0.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
        var rows = [ReceivedItem]()
        for (url, modified) in entries {
            guard let data = try? Data(contentsOf: url),
                  let entry = try? JSONDecoder().decode(Journal.self, from: data),
                  let receipt = entry.receipt, !entry.offer.benchmark,
                  entry.offer.id == receipt.id, url.lastPathComponent == receipt.id + ".json" else { continue }
            rows.append(ReceivedItem(id: receipt.id, name: entry.offer.name, bytes: receipt.bytes, date: entry.savedAt ?? modified))
            if rows.count == limit { break }
        }
        return rows
    }

    func clearPending(_ offer: Offer) throws {
        let path = journal(offer)
        if files.fileExists(atPath: path.path) { try files.removeItem(at: path) }
    }

    func discardFile(_ offer: Offer) throws {
        let folder = directory(offer)
        if files.fileExists(atPath: folder.path) { try files.removeItem(at: folder) }
    }
}

final class Receiver {
    typealias Save = (URL, Offer, () throws -> Void) throws -> (Destination, Double)
    let store: TransferStore
    let save: Save
    let beforeCleanup: ((URL, Offer) -> Void)?
    let update: (ReceiveEvent) -> Void

    init(store: TransferStore, save: @escaping Save, beforeCleanup: ((URL, Offer) -> Void)? = nil,
         update: @escaping (ReceiveEvent) -> Void) {
        self.store = store
        self.save = save
        self.beforeCleanup = beforeCleanup
        self.update = update
    }

    private func finish(_ receipt: Receipt, on socket: CableDropSocket) throws {
        update(.finished(receipt))
        do { try socket.sendFrame(Reply(status: .done, id: receipt.id, receipt: receipt)) }
        catch is LinkError {
            // 保存已完成。即便确认包丢失，手机仍显示实际保存结果。
            return
        }
    }

    // 调用方串行接待连接，任何时候一个传输编号都只有一个写入者。
    func serve(_ socket: CableDropSocket, offered: Offer? = nil) {
        var id = ""
        do {
            try socket.setTimeout(seconds: 30)
            update(.connected)
            let offer = try offered ?? socket.readFrame(Offer.self)
            try offer.validate()
            id = offer.id
            if !offer.benchmark, let saved = try store.result(for: offer, beforeCleanup: beforeCleanup) {
                try finish(saved, on: socket)
                return
            }
            var path: URL?
            var writer: FileHandle?
            var offset: Int64 = 0
            if !offer.benchmark {
                let stage = try store.prepare(offer)
                path = stage.url
                offset = stage.offset
                writer = try FileHandle(forWritingTo: stage.url)
                try writer?.seek(toOffset: UInt64(offset))
            }
            defer { try? writer?.close() }
            update(.receiving(offer, offset, 0))
            try socket.sendFrame(Reply(status: .ready, id: id, offset: offset))

            var hash = SHA256()
            var received = offset
            var lastTime = monotonicTime()
            var lastBytes = received
            while received < offer.size {
                let limit = Int(min(Int64(Wire.chunk), offer.size - received))
                let bytes = try autoreleasepool {
                    let block = try socket.read(upTo: limit)
                    if let writer { try writer.write(contentsOf: block) } else { hash.update(data: block) }
                    return block.count
                }
                received += Int64(bytes)
                let now = monotonicTime()
                if now - lastTime >= 0.25 || received == offer.size {
                    let rate = Double(received - lastBytes) / max(now - lastTime, 0.000001) / 1e6
                    update(.receiving(offer, received, rate))
                    lastTime = now
                    lastBytes = received
                }
            }
            try writer?.close()
            writer = nil
            let end = try socket.readFrame(End.self)
            update(.checking)
            let check = try path.map(hashFile) ?? (received, hash.finalize().hex)
            do { try Wire.validateHash(bytes: check.0, actual: check.1, offer: offer, end: end) }
            catch {
                if path != nil { try store.discardFile(offer) }
                throw error
            }
            var destination = Destination.benchmark
            var photoSeconds = 0.0
            if let path {
                update(.saving)
                do {
                    (destination, photoSeconds) = try save(path, offer) { try self.store.record(offer, nil) }
                }
                catch is UncertainSave {
                    throw CableDropError("Photos has not confirmed the save. Check Recently Saved before trying again.")
                }
                catch {
                    try store.clearPending(offer)
                    throw error
                }
            }
            let receipt = Receipt(id: id, bytes: check.0, sha256: check.1, destination: destination, photoSeconds: photoSeconds)
            if let path {
                try store.record(offer, receipt)
                beforeCleanup?(path, offer)
                try store.discardFile(offer)
            }
            try finish(receipt, on: socket)
        } catch let error as LinkError {
            update(.stopped(error.localizedDescription + L(" Reconnect the cable to resume from the last byte stored on the iPhone.")))
        } catch {
            let problem = (error as? CableDropError)?.detail ?? DisplayMessage(
                key: "The iPhone could not process the file. Check free space and retry (code %@).",
                arguments: [String((error as NSError).code)])
            try? socket.sendFrame(Reply(status: .failed, id: id, problem: problem))
            update(.stopped(problem.text))
        }
    }
}
