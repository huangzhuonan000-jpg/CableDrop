import Darwin
import Foundation
import IOKit

func serialKey(_ serial: String) -> String { serial.replacingOccurrences(of: "-", with: "").uppercased() }

struct USBEntry {
    let name: String
    let serial: String
    let location: UInt32?
    let speed: Int?

    // 这两个注册表字段用了不同的枚举。统一到 Apple 旧版 speed 编号再显示。
    static func speedCode(host: Int?, legacy: Int?) -> Int? {
        let hostCodes = [1: 1, 2: 0, 3: 2, 4: 3, 5: 4, 6: 5]
        return host.flatMap { hostCodes[$0] } ?? legacy
    }

    static func attached() -> [USBEntry] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iterator) }
        var entries: [USBEntry] = []
        while case let device = IOIteratorNext(iterator), device != 0 {
            defer { IOObjectRelease(device) }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(device, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            guard (property("idVendor") as? NSNumber)?.intValue == 0x05AC else { continue }
            let speed = speedCode(host: (property("USBSpeed") as? NSNumber)?.intValue,
                                  legacy: (property("Device Speed") as? NSNumber)?.intValue)
            entries.append(USBEntry(name: property("USB Product Name") as? String ?? "",
                                    serial: property("USB Serial Number") as? String ?? "",
                                    location: (property("locationID") as? NSNumber)?.uint32Value,
                                    speed: speed))
        }
        return entries
    }

    var linkLabel: String? {
        switch speed {
        case 0: return L("Low-speed USB · 1.5 Mb/s")
        case 1: return L("Full-speed USB · 12 Mb/s")
        case 2: return "USB 2 · 480 Mb/s"
        case 3: return "USB 3 · 5 Gb/s"
        case 4: return "USB 3 · 10 Gb/s"
        case 5: return "USB 3 · 20 Gb/s"
        default: return nil
        }
    }
}

struct MuxDevice {
    let id: UInt32
    let serial: String
    let connection: String
    let model: String
    let link: String
    var isWiredPhone: Bool {
        connection == "USB" && (model.isEmpty || model.localizedCaseInsensitiveContains("iPhone"))
    }
}

struct USBMux {
    // 这个客户端只打开 Mac 的 Unix 域套接字，只有 ListDevices 和 Connect 两种请求。
    private static func openMux() throws -> CableDropSocket {
        let socket = try CableDropSocket(taking: Darwin.socket(AF_UNIX, SOCK_STREAM, 0))
        try socket.setTimeout(seconds: 10)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Array("/var/run/usbmuxd".utf8) + [UInt8(0)]
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }
        let size = MemoryLayout<sockaddr_un>.size
        address.sun_len = UInt8(size)
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(socket.fd, $0, socklen_t(size)) }
        }
        guard status == 0 else { throw LinkError("Could not reach the Mac USB service (code %@).", String(errno)) }
        return socket
    }

    static func packet(_ fields: [String: Any], tag: UInt32) throws -> Data {
        var request = fields
        request["ClientVersionString"] = "CableDrop/1"
        request["ProgName"] = "cabledrop"
        request["kLibUSBMuxVersion"] = 3
        let body = try PropertyListSerialization.data(fromPropertyList: request, format: .xml, options: 0)
        var data = Data()
        for value in [UInt32(16 + body.count), 1, 8, tag] {
            var word = value.littleEndian
            withUnsafeBytes(of: &word) { data.append(contentsOf: $0) }
        }
        data.append(body)
        return data
    }

    private static func request(_ fields: [String: Any]) throws -> (CableDropSocket, [String: Any]) {
        let socket = try openMux()
        let tag: UInt32 = 1  // 每个请求单开一个描述符。
        try socket.write(packet(fields, tag: tag))
        let header = try socket.readExactly(16)
        func word(_ i: Int) -> UInt32 {
            UInt32(littleEndian: header.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self) })
        }
        let size = Int(word(0))
        guard (17...1_048_576).contains(size), word(1) == 1, word(2) == 8, word(3) == tag else {
            throw CableDropError("Unrecognized response from the Mac USB service.")
        }
        let body = try socket.readExactly(size - 16)
        guard let result = try PropertyListSerialization.propertyList(from: body, options: [], format: nil) as? [String: Any]
        else { throw CableDropError("Could not read USB device information.") }
        return (socket, result)
    }

    static func decodeDevices(_ response: [String: Any], registry: [USBEntry]) throws -> [MuxDevice] {
        guard let rows = response["DeviceList"] as? [[String: Any]] else {
            throw CableDropError("The Mac USB service did not return a device list.")
        }
        return rows.compactMap { row in
            guard let fields = row["Properties"] as? [String: Any],
                  let id = (row["DeviceID"] ?? fields["DeviceID"]) as? NSNumber,
                  let serial = fields["SerialNumber"] as? String, !serial.isEmpty,
                  let connection = fields["ConnectionType"] as? String else { return nil }
            let location = (fields["LocationID"] as? NSNumber)?.uint32Value
            let usb = connection == "USB" ? registry.first {
                if !$0.serial.isEmpty { return serialKey($0.serial) == serialKey(serial) }
                return location != nil && location != 0 && $0.location == location
            } : nil
            // Prefer the product family. A custom USB label alone cannot rule out an iPhone.
            let knownFamily = (usb?.name).flatMap { label in
                ["iphone", "ipad", "ipod", "watch", "apple tv"].contains(where: label.lowercased().contains) ? label : nil
            }
            let product = fields["ProductType"] as? String
            let name = product.flatMap { $0.isEmpty ? nil : $0 } ?? knownFamily
            return MuxDevice(id: id.uint32Value, serial: serial, connection: connection, model: name ?? "",
                             link: usb?.linkLabel ?? L("USB cable connected · link speed unavailable"))
        }
    }

    static func devices() throws -> [MuxDevice] {
        let (_, result) = try request(["MessageType": "ListDevices"])
        return try decodeDevices(result, registry: USBEntry.attached())
    }

    static func select(_ devices: [MuxDevice], serial: String?) throws -> MuxDevice {
        let matching = serial.map { selected in devices.filter { serialKey($0.serial) == serialKey(selected) } } ?? devices
        let wired = matching.filter(\.isWiredPhone)
        guard !wired.isEmpty else {
            if matching.contains(where: { $0.connection == "Network" }) {
                throw LinkError("The iPhone is only visible over Wi-Fi. Connect a USB data cable and unlock the iPhone.")
            }
            throw LinkError("No matching USB iPhone found. Connect a data cable and unlock the iPhone.")
        }
        guard wired.count == 1 else { throw CableDropError("Multiple iPhones connected. Add --device followed by the desired device ID.") }
        return wired[0]
    }

    static func session(phone: MuxDevice) throws -> (socket: CableDropSocket, status: PhoneStatus) {
        guard phone.isWiredPhone else { throw CableDropError("A USB-connected iPhone is required.") }
        let (socket, response) = try request(["MessageType": "Connect", "DeviceID": phone.id,
                                               "PortNumber": Int(Wire.port.bigEndian)])
        guard response["MessageType"] as? String == "Result", let code = response["Number"] as? NSNumber else {
            throw CableDropError("The Mac USB service did not confirm the connection.")
        }
        guard code.intValue == 0 else {
            throw LinkError("The iPhone port is unavailable (USB code %@). Unlock the iPhone and keep CableDrop open.", code.stringValue)
        }
        try socket.setTimeout(seconds: 2)
        try socket.sendFrame(Hello())
        let status = try socket.readFrame(PhoneStatus.self)
        try status.validate()
        try socket.setTimeout(seconds: 30)
        return (socket, status)
    }

    static func connect(phone: MuxDevice) throws -> CableDropSocket {
        try session(phone: phone).socket
    }
}
