import Foundation
import Photos

enum PhotoSaver {
    static func save(url: URL, offer: Offer, willCommit: () throws -> Void) throws -> (Destination, Double) {
        let kind = try MediaKind.of(offer.name)
        if PHPhotoLibrary.authorizationStatus(for: .addOnly) == .notDetermined {
            let answer = DispatchSemaphore(value: 0)
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { _ in answer.signal() }
            answer.wait()
        }
        let permission = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        guard permission == .authorized || permission == .limited else {
            throw CableDropError("Allow CableDrop to add photos, then click Retry on the Mac. The file is staged on the iPhone.")
        }
        try willCommit()
        let start = monotonicTime()
        do {
            try PHPhotoLibrary.shared().performChangesAndWait {
                let item = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = offer.name
                item.addResource(with: kind == .video ? .video : .photo, fileURL: url, options: options)
            }
        } catch {
            let e = error as NSError
            if kind == .video && e.domain == PHPhotosErrorDomain && e.code == 3302 {
                throw CableDropError("Transcode this file to H.264 or HEVC before sending it.")
            }
            throw CableDropError("Could not save to Photos. Check free space and permission to add photos, then retry (code %@).", String(e.code))
        }
        return (.libraryAddOnly, monotonicTime() - start)
    }
}
