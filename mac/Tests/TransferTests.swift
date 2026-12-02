import CryptoKit
import Darwin
import XCTest
@testable import cabledrop

class TemporaryFilesTest: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    @discardableResult
    func file(_ name: String, bytes: Data = Data("abc".utf8)) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try bytes.write(to: url)
        return url
    }
}

final class TransferTests: TemporaryFilesTest {
    private var store: TransferStore!
    private var data: Data!
    private var offer: Offer!
    private var saves = 0

    override func setUpWithError() throws {
        try super.setUpWithError()
        store = try TransferStore(temporary: folder.appendingPathComponent("parts"), receipts: folder.appendingPathComponent("receipts"))
        data = Data(repeating: 0x6d, count: Wire.chunk + 27)
        offer = Offer(name: "Demo.png", size: Int64(data.count), benchmark: false, sha256: SHA256.hash(data: data).hex)
    }

    private func pair() throws -> (CableDropSocket, CableDropSocket) {
        var fds = [Int32](repeating: -1, count: 2)
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0 else { throw POSIXError(.EIO) }
        let first = try CableDropSocket(taking: fds[0]), second = try CableDropSocket(taking: fds[1])
        try first.setTimeout(seconds: 5)
        try second.setTimeout(seconds: 5)
        return (first, second)
    }

    // Each call is a fresh connection. The phone's staging area survives reconnection.
    private func exchange<T>(save: Receiver.Save? = nil, _ body: (CableDropSocket) throws -> T) throws -> T {
        let (client, server) = try pair()
        let done = expectation(description: "Receiver released its connection")
        let receiver = Receiver(store: store, save: save ?? { url, _, commit in
            XCTAssertEqual(try Data(contentsOf: url), self.data)
            try commit()
            self.saves += 1
            return (.libraryAddOnly, 0)
        }, update: { _ in })
        DispatchQueue.global().async { receiver.serve(server); done.fulfill() }
        defer {
            shutdown(client.fd, SHUT_RDWR)
            wait(for: [done], timeout: 6)
        }
        return try body(client)
    }

    func testFragmentedControlFramesPreserveBinaryBoundary() throws {
        let (client, server) = try pair()
        let header = try Wire.frame(Hello())
        let payload = Data([0, 0xff, 0x7b, 10])
        for byte in header { try client.write(Data([byte])) }
        try client.write(payload + Wire.frame(End(id: offer.id, sha256: offer.sha256)))
        try server.readFrame(Hello.self).validate()
        XCTAssertEqual(try server.readExactly(payload.count), payload)
        XCTAssertEqual(try server.readFrame(End.self).id, offer.id)
    }

    func testHashMatchesKnownSHA256Vector() throws {
        let result = try hashFile(file("Demo.png"))
        XCTAssertEqual(result.bytes, 3)
        XCTAssertEqual(result.digest, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testHashCanBeCancelled() throws {
        let source = try file("Demo.mov", bytes: data)
        var blocks = 0
        XCTAssertThrowsError(try hashFile(source) {
            blocks += 1
            if blocks == 2 { throw CancellationError() }
        })
        XCTAssertEqual(blocks, 2)
    }

    func testDisconnectResumesExactOffsetAndLostReceiptNeverSavesTwice() throws {
        let part = 7919
        try exchange { peer in
            try peer.sendFrame(offer)
            XCTAssertEqual(try peer.readFrame(Reply.self).offset, 0)
            try peer.write(data.prefix(part))
        }
        XCTAssertEqual(try store.prepare(offer).offset, Int64(part))
        let input = try FileHandle(forReadingFrom: file("Demo.png", bytes: data))
        defer { try? input.close() }
        let sender = Sender(notice: { _ in })
        let result = try exchange { try sender.attempt($0, input: input, offer: self.offer) }
        XCTAssertEqual(result.offset, Int64(part))
        XCTAssertEqual(result.receipt.sha256, offer.sha256)
        let retry = try exchange { try sender.attempt($0, input: input, offer: self.offer) }
        XCTAssertTrue(retry.previouslySaved)
        XCTAssertEqual(saves, 1)
        XCTAssertEqual(try store.recent().map(\.name), ["Demo.png"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.temporary.path), [])
    }

    func testWrongPayloadHashRejectsAndClearsPartial() throws {
        try exchange { peer in
            try peer.sendFrame(offer)
            XCTAssertEqual(try peer.readFrame(Reply.self).status, .ready)
            try peer.write(Data(repeating: 0, count: data.count))
            try peer.sendFrame(End(id: offer.id, sha256: offer.sha256))
            let result = try peer.readFrame(Reply.self)
            XCTAssertEqual(result.status, .failed)
            XCTAssertNotNil(result.problem)
        }
        XCTAssertEqual(try store.prepare(offer).offset, 0)
        XCTAssertEqual(saves, 0)
        XCTAssertTrue(try store.recent().isEmpty)
    }

    func testUnconfirmedPhotoCommitBlocksDuplicateImport() throws {
        try store.record(offer, nil)
        XCTAssertThrowsError(try store.result(for: offer))
        try exchange { peer in
            try peer.sendFrame(offer)
            XCTAssertEqual(try peer.readFrame(Reply.self).status, .failed)
        }
        XCTAssertEqual(saves, 0)
    }

    func testUncertainPhotoSaveSendsALocalizableKeyToTheMac() throws {
        try exchange(save: { _, _, commit in
            try commit()
            throw UncertainSave()
        }) { peer in
            try peer.sendFrame(offer)
            XCTAssertEqual(try peer.readFrame(Reply.self).status, .ready)
            try peer.write(data)
            try peer.sendFrame(End(id: offer.id, sha256: offer.sha256))
            let reply = try peer.readFrame(Reply.self)
            XCTAssertEqual(reply.status, .failed)
            let key = "Photos has not confirmed the save. Check Recently Saved before trying again."
            XCTAssertEqual(reply.problem?.key, key)
            XCTAssertEqual(reply.problem?.text, L(key))
        }
    }

    func testBenchmarkHashesAndDiscardsWithoutPhotosOrHistory() throws {
        let bench = Offer(name: "Sample", size: offer.size, benchmark: true, sha256: offer.sha256)
        let input = try FileHandle(forReadingFrom: file("Sample", bytes: data))
        defer { try? input.close() }
        let result = try exchange { try Sender().attempt($0, input: input, offer: bench) }
        XCTAssertEqual(result.receipt.destination, .benchmark)
        XCTAssertEqual(result.receipt.sha256, bench.sha256)
        XCTAssertEqual(saves, 0)
        XCTAssertTrue(try store.recent().isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: store.temporary.path).isEmpty)
    }

    func testBadOffsetAndMismatchedReceiptFail() {
        XCTAssertThrowsError(try Wire.offset(-1, in: 20))
        XCTAssertThrowsError(try Wire.offset(21, in: 20))
        XCTAssertEqual(try Wire.offset(20, in: 20), 20)
        let bad = Receipt(id: offer.id, bytes: offer.size, sha256: offer.sha256, destination: .benchmark, photoSeconds: 0)
        XCTAssertThrowsError(try bad.check(offer))
        XCTAssertThrowsError(try Wire.validateHash(bytes: offer.size - 1, actual: offer.sha256, offer: offer, end: End(id: offer.id, sha256: offer.sha256)))
    }

    func testOfferRejectsInvalidNamesAndEmptyFiles() {
        for name in ["../Demo.png", "a\\b.png", ".", "\n.png", String(repeating: "x", count: 256)] {
            XCTAssertThrowsError(try Offer(name: name, size: 3, benchmark: false, sha256: offer.sha256).validate())
        }
        XCTAssertThrowsError(try Offer(name: "Demo.png", size: 0, benchmark: false, sha256: offer.sha256).validate())
    }
}
