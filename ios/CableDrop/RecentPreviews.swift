import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers
import os

struct ReceivedPreview: Identifiable {
    let item: ReceivedItem
    let jpeg: Data?
    var id: String { item.id }
}

struct RecentPreviews {
    static let limit = 10
    private static let pixels = 180
    private static let access = NSLock()
    let store: TransferStore
    var directory: URL { store.receipts.deletingLastPathComponent().appendingPathComponent("CableDropThumbnails", isDirectory: true) }

    private func smallFile(_ id: String) -> URL { directory.appendingPathComponent(id + ".jpg") }

    private func keep(_ rows: [ReceivedItem]) throws {
        var dir = directory
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try dir.setResourceValues(values)
        }
        let names = Set(rows.map { $0.id + ".jpg" })
        let existing = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        for file in existing where file.pathExtension == "jpg" && !names.contains(file.lastPathComponent) {
            try fm.removeItem(at: file)
        }
    }

    func history() throws -> [ReceivedPreview] {
        Self.access.lock()
        defer { Self.access.unlock() }
        let rows = try store.recent(limit: Self.limit)
        try? keep(rows)
        return rows.map { ReceivedPreview(item: $0, jpeg: try? Data(contentsOf: smallFile($0.id))) }
    }

    // 照片已确认、临时原件还在。预览失败只影响小图。
    func remember(_ source: URL, _ offer: Offer) {
        guard !offer.benchmark, (try? offer.validate()) != nil else { return }
        let target = smallFile(offer.id)
        let jpeg = FileManager.default.fileExists(atPath: target.path) ? nil : Self.makeJPEG(source)
        Self.access.lock()
        defer { Self.access.unlock() }
        guard let rows = try? store.recent(limit: Self.limit), (try? keep(rows)) != nil,
              rows.contains(where: { $0.id == offer.id }), let jpeg else { return }
        try? jpeg.write(to: target, options: .atomic)
    }

    static func makeJPEG(_ file: URL) -> Data? {
        let image: CGImage?
        switch try? MediaKind.of(file.lastPathComponent) {
        case .image:
            guard let original = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
            else { return nil }
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceThumbnailMaxPixelSize: pixels]
            image = CGImageSourceCreateThumbnailAtIndex(original, 0, options as CFDictionary)
        case .video:
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: pixels, height: pixels)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            let result = OSAllocatedUnfairLock<CGImage?>(initialState: nil)
            let finished = DispatchSemaphore(value: 0)
            let task = Task.detached {
                defer { finished.signal() }
                do {
                    let frame = try await generator.image(at: .zero)
                    result.withLock { $0 = frame.image }
                } catch {
                    // 有些视频的可见时间线从零之后开始。
                    if Task.isCancelled { return }
                    generator.requestedTimeToleranceAfter = .positiveInfinity
                    if let frame = try? await generator.image(at: .zero) { result.withLock { $0 = frame.image } }
                }
            }
            guard finished.wait(timeout: .now() + 5) == .success else {
                task.cancel()
                generator.cancelAllCGImageGeneration()
                return nil
            }
            image = result.withLock { $0 }
        case nil: return nil
        }
        guard let image else { return nil }
        let bytes = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(writer) ? bytes as Data : nil
    }
}
