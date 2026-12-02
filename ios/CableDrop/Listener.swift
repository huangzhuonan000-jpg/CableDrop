import Darwin
import Foundation

final class Listener: @unchecked Sendable {
    private let media = NSLock()
    private let slots = DispatchSemaphore(value: 6)
    private let peerLock = NSLock()
    private var activePeer: CableDropSocket?
    private let workers = DispatchQueue(label: "cabledrop.connections", qos: .userInitiated, attributes: .concurrent)

    static func store() throws -> TransferStore {
        let files = FileManager.default
        var support = try files.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("CableDropReceipts", isDirectory: true)
        let store = try TransferStore(temporary: files.temporaryDirectory.appendingPathComponent("CableDropParts"), receipts: support)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try support.setResourceValues(values)
        return store
    }

    func interrupt() {
        peerLock.lock()
        if let peer = activePeer { shutdown(peer.fd, SHUT_RDWR) }
        peerLock.unlock()
    }

    func run(status: PhoneStatus, update: @escaping (ReceiveEvent) -> Void) throws {
        let store = try Self.store()
        let previews = RecentPreviews(store: store)
        let receiver = Receiver(store: store, save: PhotoSaver.save, beforeCleanup: previews.remember, update: update)
        let bench = Receiver(store: store, save: PhotoSaver.save, update: { _ in })
        let server = try CableDropSocket(taking: socket(AF_INET, SOCK_STREAM, 0))
        var reuse: Int32 = 1
        setsockopt(server.fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout.size(ofValue: reuse)))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = Wire.port.bigEndian
        address.sin_addr = in_addr(s_addr: INADDR_LOOPBACK.bigEndian)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(server.fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(server.fd, 8) == 0 else { throw CableDropError("Could not open the receiving port (code %@).", String(errno)) }
        while true {
            let fd = accept(server.fd, nil, nil)
            if fd < 0 && (errno == EINTR || errno == ECONNABORTED) { continue }
            let peer = try CableDropSocket(taking: fd)
            guard slots.wait(timeout: .now()) == .success else { continue }
            workers.async { [self] in
                defer { slots.signal() }
                autoreleasepool {
                    do {
                        try peer.setTimeout(seconds: 5)
                        try peer.readFrame(Hello.self).validate()
                        try peer.sendFrame(status)
                        let offer = try peer.readFrame(Offer.self)
                        try offer.validate()
                        if offer.benchmark {
                            update(.debugBenchmark(true))
                            defer { update(.debugBenchmark(false)) }
                            bench.serve(peer, offered: offer)
                            return
                        }
                        guard media.try() else {
                            try peer.sendFrame(Reply(status: .failed, id: offer.id, problem: DisplayMessage(key: "The iPhone is receiving another file. Try again shortly.")))
                            return
                        }
                        peerLock.lock(); activePeer = peer; peerLock.unlock()
                        defer {
                            peerLock.lock(); activePeer = nil; peerLock.unlock()
                            media.unlock()
                        }
                        receiver.serve(peer, offered: offer)
                    } catch { /* 未形成有效传输，不打断正在显示的文件。 */ }
                }
            }
        }
    }

    static func profileExpiry() -> Date? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return nil }
        return ProvisioningProfile.expiry(in: data)
    }
}
