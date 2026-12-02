import CryptoKit
import XCTest
@testable import cabledrop

final class AppCoreTests: TemporaryFilesTest {
    func testQueueIsFIFOAndDeduplicatesRegularMedia() throws {
        let one = try file("Demo.png"), two = try file("Demo.mov"), text = try file("Notes.txt")
        var queue = QueueBook()
        XCTAssertNotNil(queue.add([one, two, one, text, folder]))
        XCTAssertEqual(queue.items.map(\.url), [one, two])
        XCTAssertEqual(queue.next(for: "left")?.url, one)
        queue.remove(queue.items[0].id)
        XCTAssertEqual(queue.next(for: "left")?.url, two)
    }

    func testDeviceBindingAndCommitSurviveRelaunch() throws {
        var queue = QueueBook()
        _ = queue.add([try file("Demo.png")], device: "left")
        let id = queue.items[0].id
        queue.markSubmitted(id)
        let restored = try JSONDecoder().decode(QueueBook.self, from: JSONEncoder().encode(queue))
        XCTAssertFalse(restored.canCancel(id))
        XCTAssertNil(restored.next(for: "right"))
        XCTAssertEqual(restored.next(for: "left")?.id, id)
    }

    func testQueueMovesOnlyConfirmedFilesIntoHistory() throws {
        let photo = try file("Demo.png")
        var queue = QueueBook()
        let receipt = Receipt(id: "receipt", bytes: 3, sha256: "", destination: .libraryAddOnly, photoSeconds: 0)
        for _ in 1...2 {
            _ = queue.add([photo])
            queue.finish(queue.items[0].id, receipt: receipt, name: photo.lastPathComponent, serial: "left")
        }
        XCTAssertEqual(queue.history.map(\.name), ["Demo.png"])
        XCTAssertTrue(queue.items.isEmpty)
    }

    func testFormatRouting() {
        for ext in ["MP4", "mov", "m4v", "HEIC", "jpg", "PNG"] {
            XCTAssertEqual(FileRoute(folder.appendingPathComponent("Demo." + ext)), .direct)
        }
        for ext in ["MKV", "webm", "AVI", "ts", "mpeg"] {
            XCTAssertEqual(FileRoute(folder.appendingPathComponent("Demo." + ext)), .remux)
        }
        XCTAssertEqual(FileRoute(folder.appendingPathComponent("Demo.txt")), .unsupported)
        XCTAssertThrowsError(try MediaKind.of("Demo.txt"))
        XCTAssertEqual(try MediaKind.of("Demo.png"), .image)
    }

    func testDirectFilesDoNotNeedFFmpeg() throws {
        let png = try file("Demo.png")
        let prepared = try MediaPreparation.prepare(png, control: JobControl(), ffmpegPath: folder.appendingPathComponent("missing").path)
        XCTAssertEqual(prepared.file, png)
        XCTAssertNil(prepared.temporaryDirectory)
    }

    func testMissingFFmpegProvidesInstallHintOnlyForRemux() throws {
        let mkv = try file("Demo.mkv")
        XCTAssertThrowsError(try MediaPreparation.prepare(mkv, control: JobControl(), ffmpegPath: folder.appendingPathComponent("missing").path)) { error in
            XCTAssertTrue(error.localizedDescription.contains("brew install ffmpeg"))
        }
    }

    func testFFmpegPathAndSiblingProbeTakePrecedence() throws {
        for tool in ["ffmpeg", "ffprobe"] {
            let url = try file(tool)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
        let found = MediaTools.locate(path: folder.path, home: folder)
        XCTAssertEqual(found?.ffmpeg, folder.appendingPathComponent("ffmpeg").path)
        XCTAssertEqual(found?.ffprobe, folder.appendingPathComponent("ffprobe").path)
    }

    func testRealRemuxCopiesVideoPacketsAndCleansTemporaryOutput() throws {
        guard let tools = MediaTools.locate() else { throw XCTSkip("Requires ffmpeg and ffprobe") }
        let input = folder.appendingPathComponent("Demo.mkv")
        let made = try LocalTool.run(tools.ffmpeg, ["-v","error","-f","lavfi","-i","color=size=32x32:rate=2",
                                                    "-t","1","-c:v","mpeg4", input.path])
        XCTAssertEqual(made.status, 0)
        let prepared = try MediaPreparation.prepare(input, control: JobControl(), ffmpegPath: tools.ffmpeg)
        defer { prepared.clean() }
        func packetHashes(_ file: URL) throws -> Data {
            let result = try LocalTool.run(tools.ffprobe, ["-v","error","-select_streams","v","-show_packets","-show_data_hash","sha256",
                                                        "-show_entries","packet=data_hash","-of","csv=p=0", file.path])
            XCTAssertEqual(result.status, 0)
            XCTAssertFalse(result.output.isEmpty)
            return result.output
        }
        XCTAssertEqual(prepared.file.pathExtension, "mp4")
        XCTAssertEqual(try packetHashes(input), try packetHashes(prepared.file))
        prepared.clean()
        XCTAssertFalse(FileManager.default.fileExists(atPath: prepared.file.path))
    }

    func testRealIncompatibleWebMProducesTranscodingAdvice() throws {
        guard let tools = MediaTools.locate() else { throw XCTSkip("Requires ffmpeg and ffprobe") }
        let input = folder.appendingPathComponent("Demo.webm")
        let result = try LocalTool.run(tools.ffmpeg, ["-v","error","-f","lavfi","-i","color=size=32x32:rate=1",
                                                     "-t","1","-c:v","libvpx-vp9", input.path])
        XCTAssertEqual(result.status, 0)
        XCTAssertThrowsError(try MediaPreparation.prepare(input, control: JobControl())) { error in
            XCTAssertTrue(error.localizedDescription.contains("HEVC"))
        }
    }

    func testRenewalAt48HoursRequiresWiredUnlockedIdlePhone() {
        let now = Date(), threshold = now.addingTimeInterval(48 * 3600)
        func due(_ date: Date?, _ wired: Bool = true, _ unlocked: Bool = true, _ idle: Bool = true) -> Bool {
            RenewalPolicy.due(expiry: date, now: now, wired: wired, unlocked: unlocked, idle: idle, last: nil)
        }
        XCTAssertTrue(due(threshold))
        XCTAssertFalse(due(threshold.addingTimeInterval(1)))
        XCTAssertFalse(due(nil))
        XCTAssertFalse(due(now, false))
        XCTAssertFalse(due(now, true, false))
        XCTAssertFalse(due(now, true, true, false))
    }

    func testRenewalBackoffAndExpiryCrossing() {
        let expiry = Date(), last = expiry.addingTimeInterval(-3600)
        func due(_ now: Date, failed: Bool) -> Bool {
            RenewalPolicy.due(expiry: expiry, now: now, wired: true, unlocked: true, idle: true,
                              last: RenewalStamp(expiry: expiry, attempted: last, failed: failed))
        }
        XCTAssertFalse(due(last, failed: false))
        XCTAssertTrue(due(expiry, failed: false))
        XCTAssertFalse(due(expiry, failed: true))
        XCTAssertEqual(RenewalPolicy.days(expiry, now: expiry.addingTimeInterval(1)), 0)
    }
}
