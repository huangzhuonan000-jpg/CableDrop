import Darwin
import Foundation
import UniformTypeIdentifiers

let compressionHint = "Transcode this file to H.264 or HEVC before sending it."

enum FileRoute: Equatable {
    case direct, remux, unsupported
    init(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        if ["mkv","webm","avi","flv","wmv","ts","mts","m2ts","mpg","mpeg","vob","ogv","3gp","3g2"].contains(ext) { self = .remux; return }
        if ["mp4","mov","m4v","heic","heif","jpg","jpeg","png","gif","tif","tiff","dng","webp","avif","bmp"].contains(ext) { self = .direct; return }
        if let type = UTType(filenameExtension: ext) {
            if type.conforms(to: .movie) { self = .remux; return }
            if type.conforms(to: .image) { self = .direct; return }
        }
        self = .unsupported
    }
}

struct QueueItem: Identifiable, Codable {
    let id: UUID
    let url: URL
    var device: String?
    var error: String?
    var errorArguments: [String]?
    var localizedError: String? { error.map { Strings.render($0, errorArguments ?? []) } }
    var awaitingReceipt: Bool?
    init(_ url: URL) { self.url = url.standardizedFileURL; id = UUID() }
}

struct SentItem: Identifiable, Codable {
    let id: String
    let name: String
    let date: Date
    let bytes: Int64
}

struct QueueBook: Codable {
    var items: [QueueItem] = []
    var history: [SentItem] = []

    mutating func add(_ urls: [URL], device: String? = nil) -> String? {
        var unsupported = false
        for url in urls {
            guard url.isFileURL, FileRoute(url) != .unsupported,
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { unsupported = true; continue }
            guard !items.contains(where: { $0.url == url.standardizedFileURL }) else { continue }
            var item = QueueItem(url)
            item.device = device
            items.append(item)
        }
        return unsupported ? L("Choose a video or an image.") : nil
    }

    func next(for serial: String) -> QueueItem? {
        items.first { $0.error == nil && ($0.device == nil || $0.device == serial) }
    }
    mutating func remove(_ id: UUID) { items.removeAll { $0.id == id } }
    func canCancel(_ id: UUID) -> Bool {
        items.first(where: { $0.id == id }).map { $0.awaitingReceipt != true } ?? false
    }
    mutating func markSubmitted(_ id: UUID) {
        if let index = items.firstIndex(where: { $0.id == id }) { items[index].awaitingReceipt = true }
    }
    mutating func finish(_ id: UUID, receipt: Receipt, name: String, serial: String) {
        guard items.contains(where: { $0.id == id }) else { return }
        remove(id)
        let key = serial + "/" + receipt.id
        history.removeAll { $0.id == key }
        history.insert(SentItem(id: key,name: name,date: Date(),bytes: receipt.bytes), at: 0)
        history = Array(history.prefix(10))
    }
}

struct RenewalStamp: Codable {
    var expiry: Date
    var attempted: Date
    var failed: Bool
}

enum RenewalPolicy {
    static func due(expiry: Date?, now: Date, wired: Bool, unlocked: Bool, idle: Bool, last: RenewalStamp?) -> Bool {
        guard wired, unlocked, idle, let expiry, expiry.timeIntervalSince(now) <= 48 * 3600 else { return false }
        guard let last, last.expiry == expiry else { return true }
        if last.failed { return false }
        if last.attempted < expiry && now >= expiry { return true }
        return now.timeIntervalSince(last.attempted) >= 24 * 3600
    }
    static func days(_ expiry: Date, now: Date = Date()) -> Int { max(0, Int(ceil(expiry.timeIntervalSince(now)/86400))) }
}

final class JobControl: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var sealed = false
    private var interrupt: (() -> Void)?
    func check() throws {
        lock.lock(); defer { lock.unlock() }
        if cancelled { throw CancellationError() }
    }
    func bind(_ action: (() -> Void)?) throws {
        lock.lock(); defer { lock.unlock() }
        if cancelled { action?(); throw CancellationError() }
        interrupt = action
    }
    func beginCommit() throws {
        lock.lock(); defer { lock.unlock() }
        if cancelled { throw CancellationError() }
        sealed = true
    }
    @discardableResult func cancel() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !sealed else { return false }
        cancelled = true
        interrupt?()
        return true
    }
}

struct ToolResult { let status: Int32; let output: Data }

enum LocalTool {
    static func run(_ path: String, _ arguments: [String], control: JobControl? = nil,
                    folder: URL? = nil, environment: [String:String] = [:], mergeErrors: Bool = false) throws -> ToolResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = mergeErrors ? pipe.fileHandleForWriting : FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try control?.check()
        try process.run()
        do {
            try control?.bind { if process.isRunning { process.terminate() } }
        } catch {
            process.waitUntilExit()
            throw error
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        try control?.bind(nil)
        return ToolResult(status: process.terminationStatus, output: data)
    }
}

struct PreparedMedia {
    let file: URL
    let temporaryDirectory: URL?
    func clean() { if let temporaryDirectory { try? FileManager.default.removeItem(at: temporaryDirectory) } }
}

enum MediaTools {
    static func locate(override: String? = nil,
                       path: String = ProcessInfo.processInfo.environment["PATH"] ?? "",
                       home: URL = FileManager.default.homeDirectoryForCurrentUser) -> (ffmpeg: String, ffprobe: String)? {
        let files = FileManager.default
        let directories = path.split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
            + ["/opt/homebrew/bin", "/usr/local/bin", home.appendingPathComponent("bin").path]
        func executable(_ name: String, in folders: [String]) -> String? {
            folders.lazy.map { URL(fileURLWithPath: $0).appendingPathComponent(name).path }
                .first { files.isExecutableFile(atPath: $0) }
        }
        let ffmpeg = override.flatMap { $0.isEmpty ? nil : ($0 as NSString).expandingTildeInPath }
            ?? executable("ffmpeg", in: directories)
        guard let ffmpeg, files.isExecutableFile(atPath: ffmpeg),
              let probe = executable("ffprobe", in: [URL(fileURLWithPath: ffmpeg).deletingLastPathComponent().path] + directories)
        else { return nil }
        return (ffmpeg, probe)
    }
}

enum MediaPreparation {
    static func prepare(_ original: URL, control: JobControl, jobID: UUID = UUID(), ffmpegPath: String? = nil) throws -> PreparedMedia {
        switch FileRoute(original) {
        case .unsupported: throw CableDropError("Choose a video or an image.")
        case .direct: return PreparedMedia(file: original, temporaryDirectory: nil)
        case .remux: break
        }
        let fm = FileManager.default
        guard let tools = MediaTools.locate(override: ffmpegPath) else {
            throw CableDropError("This format needs ffmpeg and ffprobe. Run brew install ffmpeg or choose ffmpeg in Settings.")
        }
        let meta = try LocalTool.run(tools.ffprobe, ["-v","error","-protocol_whitelist","file,pipe","-show_entries","stream=index,codec_type,codec_name","-of","json",original.path],control:control)
        guard meta.status == 0, let json = try? JSONSerialization.jsonObject(with: meta.output) as? [String:Any],
              let tracks = json["streams"] as? [[String:Any]], tracks.contains(where: { $0["codec_type"] as? String == "video" }) else { throw CableDropError(compressionHint) }
        let codecs = ["video":["h264","hevc","mpeg4"], "audio":["aac","alac","mp3","ac3","eac3"], "subtitle":["mov_text"]]
        guard tracks.allSatisfy({ codecs[$0["codec_type"] as? String ?? ""]?.contains($0["codec_name"] as? String ?? "") == true })
        else { throw CableDropError(compressionHint) }
        var template = Array("/tmp/cabledrop-remux-\(jobID.uuidString).XXXXXX".utf8CString)
        guard let result = mkdtemp(&template) else { throw CableDropError("Could not write to temporary storage. Check available space on the Mac.") }
        let directory = URL(fileURLWithPath: String(cString: result), isDirectory: true)
        let target = directory.appendingPathComponent(original.deletingPathExtension().lastPathComponent).appendingPathExtension("mp4")
        do {
            var args = ["-nostdin","-v","error","-protocol_whitelist","file,pipe","-i",original.path,"-map","0","-map_metadata","0","-c","copy","-movflags","+faststart"]
            for (index,track) in tracks.enumerated() where track["codec_name"] as? String == "hevc" { args += ["-tag:\(index)","hvc1"] }
            let converted = try LocalTool.run(tools.ffmpeg, args + [target.path], control: control)
            guard converted.status == 0 else { throw CableDropError(compressionHint) }
            return PreparedMedia(file: target, temporaryDirectory: directory)
        } catch {
            try? fm.removeItem(at: directory)
            throw error
        }
    }
}
