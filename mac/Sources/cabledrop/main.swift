import CryptoKit
import Darwin
import Foundation

let usage = L("cli.usage")

struct Arguments {
    var words: [String]

    mutating func option(_ flag: String) throws -> String? {
        let boundary = words.firstIndex(of: "--") ?? words.endIndex
        guard let index = words[..<boundary].firstIndex(of: flag) else { return nil }
        guard index + 1 < boundary, !words[index + 1].hasPrefix("--") else { throw CableDropError("%@ needs a value.", flag) }
        let value = words[index + 1]
        words.removeSubrange(index...index + 1)
        return value
    }
}

func sizeInBytes(_ input: String) throws -> Int64 {
    let text = input.uppercased()
    let digits = text.prefix(while: { $0.isASCII && $0.isNumber })
    let unit = String(text.dropFirst(digits.count))
    let units: [String: Int64] = ["": 1, "B": 1, "KB": 1_000, "MB": 1_000_000, "GB": 1_000_000_000,
                                  "KIB": 1024, "MIB": 1 << 20, "GIB": 1 << 30]
    guard let n = Int64(digits), n > 0, let scale = units[unit], n <= Int64.max / scale else {
        throw CableDropError("Enter a size such as 2GB, 500MB or a positive byte count.")
    }
    return n * scale
}

func median(_ sorted: [Double]) -> Double {
    let middle = sorted.count / 2
    return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
}

func bench(phone: MuxDevice, size: Int64, runs: Int, sender: Sender) throws {
    print(L("Preparing %@ random bytes outside the timed interval.", String(size)))
    let (sample, digest) = try randomSample(size: size)
    defer { try? sample.close() }
    var times: [Double] = []
    var failures = 0
    for round in 1...runs {
        let offer = Offer(name: L("Benchmark data"), size: size, benchmark: true, sha256: digest)
        print(L("Run %@/%@", String(round), String(runs)))
        do {
            let (result, _) = try sender.send(input: sample, offer: offer, serial: phone.serial)
            times.append(result.seconds)
            print(String(format: L("Verified by the iPhone in %.2f s, %.2f MB/s."), result.seconds, Double(size) / 1e6 / result.seconds))
        } catch let error as LinkError {
            failures += 1
            print(L("Disconnected or failed. Excluded this run. %@", error.localizedDescription))
        }
    }
    print(L("Completed %@/%@ runs, with %@ failures or disconnections.", String(times.count), String(runs), String(failures)))
    if !times.isEmpty {
        let rates = times.map { Double(size) / 1e6 / $0 }.sorted()
        print(String(format: L("Throughput (MB/s)  min %.2f  median %.2f  max %.2f"), rates.first!, median(rates), rates.last!))
        print(String(format: L("%lld bytes per run, median duration %.2f s."), size, median(times.sorted())))
    }
    guard times.count == runs else { throw CableDropError("Some runs failed. Reconnect and open CableDrop on the iPhone, then retry.") }
}

func main(_ raw: [String]) throws {
    guard let command = raw.first, !["-h", "--help", "help"].contains(command) else { print(usage); return }
    var args = Arguments(words: Array(raw.dropFirst()))
    let serial = try args.option("--device") ?? ProcessInfo.processInfo.environment["CABLEDROP_DEVICE"]
    if command == "devices" {
        guard args.words.isEmpty || args.words == ["--selected-id"] else { throw CableDropError(usage) }
        let all = try USBMux.devices()
        if args.words == ["--selected-id"] { print(try USBMux.select(all, serial: serial).serial); return }
        let matching = all.filter { device in serial.map { serialKey($0) == serialKey(device.serial) } ?? true }
        let wired = matching.filter(\.isWiredPhone)
        if wired.isEmpty { _ = try USBMux.select(matching, serial: serial) }
        for device in wired { print("\(device.model)  \(device.serial)  \(device.link)") }
        return
    }
    guard command == "send" || command == "bench" else { throw CableDropError(usage) }
    var checkUnplug = false
    var size: Int64 = 0
    var runs = 0
    var streams: Int?
    if command == "bench" {
        if let value = try args.option("--streams") {
            guard let count = Int(value), (1...4).contains(count) else { throw CableDropError("Enter a stream count from 1 to 4.") }
            streams = count
        }
        size = try sizeInBytes(args.option("--size") ?? "2GB")
        guard let n = Int(try args.option("--runs") ?? "5"), n > 0, args.words.isEmpty else {
            throw CableDropError("Enter a positive run count, e.g. cabledrop bench --size 2GB --runs 5.")
        }
        runs = n
    } else {
        let optionsEnd = args.words.firstIndex(of: "--") ?? args.words.endIndex
        if let index = args.words[..<optionsEnd].firstIndex(of: "--check-unplug") {
            checkUnplug = true
            args.words.remove(at: index)
        }
        let boundary = args.words.firstIndex(of: "--") ?? args.words.endIndex
        guard !args.words[..<boundary].contains(where: { $0.hasPrefix("--") }) else { throw CableDropError(usage) }
        if boundary < args.words.endIndex { args.words.remove(at: boundary) }
        guard !args.words.isEmpty else { throw CableDropError("Add at least one image or video after send.") }
    }
    let phone = try USBMux.select(USBMux.devices(), serial: serial)
    print(L("Selected %@  %@  %@", phone.model, phone.serial, phone.link))
    let sender = Sender(checkUnplug: checkUnplug, progress: { sent, total, rate in
        print(String(format: L("Sent %.1f%%  %.1f / %.1f MB  %.1f MB/s"), Double(sent) / Double(total) * 100,
                     Double(sent) / 1e6, Double(total) / 1e6, rate))
    })
    if let streams {
        try compareStreams(size: size, runs: runs, streams: streams) {
            try USBMux.connect(phone: USBMux.select(USBMux.devices(), serial: phone.serial))
        }
        return
    }
    if command == "bench" { try bench(phone: phone, size: size, runs: runs, sender: sender); return }
    for word in args.words {
        let url = URL(fileURLWithPath: word)
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw CableDropError("Choose a regular file.") }
        print(L("Checking the size and SHA-256 of %@.", url.lastPathComponent))
        let prepared = try MediaPreparation.prepare(url, control: JobControl())
        defer { prepared.clean() }
        let (size, hash) = try hashFile(prepared.file)
        let offer = Offer(name: prepared.file.lastPathComponent, size: size, benchmark: false, sha256: hash)
        try offer.validate()
        let input = try FileHandle(forReadingFrom: prepared.file)
        defer { try? input.close() }
        let (result, drops) = try sender.send(input: input, offer: offer, serial: phone.serial)
        let prefix = result.previouslySaved ? L("The iPhone confirmed that this file was already saved. ") : ""
        print(prefix + result.receipt.destination.description)
        print(String(format: L("Verified. Photos took %.3f s. Disconnections: %d."), result.receipt.photoSeconds, drops))
    }
}

if Bundle.main.bundleURL.pathExtension == "app" {
    MainActor.assumeIsolated { MenuApp.main() }
    exit(0)
}
do { try main(Array(CommandLine.arguments.dropFirst())) }
catch {
    let text = (error as? CableDropError)?.message ?? (error as? LinkError)?.message ??
        L("File I/O failed. Check the file and available space (code %@).", String((error as NSError).code))
    FileHandle.standardError.write(Data((L("CableDrop: ") + text + "\n").utf8))
    exit(1)
}
