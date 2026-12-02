import Foundation

struct PhoneCandidate {
    let device: MuxDevice
    let hello: PhoneStatus?
    var name: String { hello?.name ?? (device.model.isEmpty ? "iPhone" : device.model) }
}

struct DeviceReading {
    var device: MuxDevice?
    var hello: PhoneStatus?
    var message = L("Connect an iPhone with a USB cable.")
    var candidates: [PhoneCandidate] = []
}

enum DeviceService {
    static func reading(_ phones: [PhoneCandidate], preferred: String?) -> DeviceReading {
        let selected: PhoneCandidate?
        if let preferred {
            selected = phones.first { serialKey($0.device.serial) == serialKey(preferred) }
        } else {
            selected = phones.count == 1 ? phones.first : nil
        }
        guard let selected else {
            return DeviceReading(message: phones.isEmpty ? L("Connect an iPhone with a USB cable.") : L("Choose the destination iPhone."), candidates: phones)
        }
        return DeviceReading(device: selected.device, hello: selected.hello,
                             message: selected.hello != nil ? L("CableDrop is open") : L("Open CableDrop on the iPhone."),
                             candidates: phones)
    }

    static func read(pinned: String?) -> DeviceReading {
        do {
            let phones = try USBMux.devices().filter(\.isWiredPhone).sorted { $0.serial < $1.serial }
            let candidates = phones.map { PhoneCandidate(device: $0, hello: try? USBMux.session(phone: $0).status) }
            return reading(candidates, preferred: pinned)
        } catch {
            return DeviceReading(message: error.localizedDescription)
        }
    }

    private static func json(_ args: [String]) -> [String: Any]? {
        guard let result = try? LocalTool.run("/usr/bin/xcrun", ["devicectl"] + args + ["--timeout","5","--json-output","-"]),
              result.status == 0, let json = try? JSONSerialization.jsonObject(with: result.output) as? [String: Any] else { return nil }
        return json["result"] as? [String: Any]
    }

    static func details(_ serial: String) -> (name: String?, wired: Bool) {
        let rows = json(["list","devices"])?["devices"] as? [[String: Any]] ?? []
        let phone = rows.first { row in
            let hardware = row["hardwareProperties"] as? [String: Any]
            return serialKey(hardware?["udid"] as? String ?? "") == serialKey(serial)
        }
        let properties = phone?["deviceProperties"] as? [String: Any]
        let connection = phone?["connectionProperties"] as? [String: Any]
        return (properties?["name"] as? String, connection?["transportType"] as? String == "wired")
    }

    static func unlocked(_ serial: String) -> Bool {
        guard let state = json(["device","info","lockState","--device",serial]) else { return false }
        let lock = state["deviceLockState"] as? [String: Any] ?? state["lockState"] as? [String: Any] ?? state
        for key in ["isLocked","locked","isPasscodeRequired","passcodeRequired"] {
            if let value = lock[key] as? Bool { return !value }
        }
        return (state["deviceLockState"] as? String ?? state["lockState"] as? String) == "unlocked"
    }

    static var phoneBundleID: String {
        Bundle.main.object(forInfoDictionaryKey: "CableDropPhoneBundleID") as? String ?? "com.example.cabledrop.ios"
    }

    static func launch(_ serial: String) {
        guard (try? USBMux.select(USBMux.devices(), serial: serial)) != nil, details(serial).wired, unlocked(serial) else { return }
        _ = try? LocalTool.run("/usr/bin/xcrun", ["devicectl","device","process","launch","--device",serial,
                                                  "--timeout","5","--quiet","--activate",phoneBundleID])
    }

    static func project(at root: URL) -> Bool {
        ["scripts/install.py", "Config/Local.xcconfig", "ios/CableDrop.xcodeproj/project.pbxproj"]
            .allSatisfy { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) }
    }

    static func renew(_ serial: String, project root: URL?) throws -> Date {
        guard let root, project(at: root) else { throw CableDropError("Choose your configured source folder in Settings.") }
        let result = try LocalTool.run("/usr/bin/python3", ["-EBs", root.appendingPathComponent("scripts/install.py").path,
                                                           "--renew", serial, phoneBundleID], folder: root, mergeErrors: true)
        let last = String(decoding: result.output, as: UTF8.self).split(separator: "\n").last.map(String.init) ?? ""
        guard result.status == 0 else {
            throw CableDropError("%@", last.isEmpty ? L("Renewal failed. Check Xcode and unlock the iPhone.") : last)
        }
        guard let record = try? JSONDecoder().decode([String: String].self, from: Data(last.utf8)),
              record["device"] == serial, let value = record["expiry"], let date = ISO8601DateFormatter().date(from: value)
        else { throw CableDropError("Could not confirm the new expiration date.") }
        return date
    }
}
