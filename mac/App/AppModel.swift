import AppKit
import Darwin
import Foundation
import ServiceManagement
import SwiftUI
import UserNotifications

struct MacState: Codable {
    var queue = QueueBook()
    var sound = true
    var expiries = [String:Date]()
    var attempts = [String:RenewalStamp]()
    var names = [String:String]()
    var renewalMessages = [String:String]()
    var renewalArguments: [String: [String]]?
    var knownPhone: String?
    var projectFolder: URL?
    var ffmpegPath: String?
    var reminders: [String: Date]?
}
struct Activity {
    let id: UUID
    var label = L("Preparing to send")
    var sent: Int64 = 0
    var total: Int64 = 0
    var rate = 0.0
    var finishing = false
}

@MainActor
final class AppModel: ObservableObject {
    @Published var state: MacState
    @Published var reading = DeviceReading()
    @Published var active: Activity?
    @Published var banner = ""
    @Published var renewing = false
    @Published var loginStatus = SMAppService.mainApp.status
    private let stateURL: URL
    private var timer: Timer?
    private var checking = false
    private var control: JobControl?
    private var prepared = [UUID:PreparedMedia]()
    private var lastLaunch: Date?
    private var lastDetails = Date.distantPast
    private var checkingRenewal = false
    private var requestedNotifications = false
    private var lastLink: String?

    init(preview: Bool = false) {
        if preview {
            stateURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            state = MacState()
            return
        }
        let fm = FileManager.default
        let dataRoot: URL
        if let override = ProcessInfo.processInfo.environment["CABLEDROP_STATE_DIR"] {
            dataRoot = URL(fileURLWithPath:override)
        } else {
            dataRoot = fm.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.example.cabledrop.mac", isDirectory:true)
        }
        stateURL = dataRoot.appendingPathComponent("state.json")
        try? fm.createDirectory(at:dataRoot,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        state = (try? JSONDecoder().decode(MacState.self,from:Data(contentsOf:stateURL))) ?? MacState()
        let adjacent = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        if DeviceService.project(at: adjacent), state.projectFolder != adjacent {
            state.projectFolder = adjacent
            persist()
        }
    }

    var serial: String? { reading.device?.serial }
    var displayedSerial: String? { serial ?? state.knownPhone }
    var name: String { serial.flatMap { state.names[$0] } ?? reading.hello?.name ?? reading.device.map { $0.model.isEmpty ? "iPhone" : $0.model } ?? L("No iPhone selected") }
    var speed: String { reading.device?.link ?? "" }
    func selectPhone(_ serial: String) {
        guard active == nil, !renewing else { return }
        state.knownPhone = serial
        persist()
        apply(DeviceService.reading(reading.candidates, preferred: serial), name: nil)
    }

    func choosePath(project: Bool) {
        let dialog = NSOpenPanel()
        dialog.canChooseDirectories = project
        dialog.canChooseFiles = !project
        dialog.allowsMultipleSelection = false
        dialog.message = project ? L("Choose the CableDrop source folder containing Config/Local.xcconfig.") : L("Choose the ffmpeg executable.")
        guard dialog.runModal() == .OK, let url = dialog.url else { return }
        if project {
            guard DeviceService.project(at: url) else { banner = L("Choose your configured source folder in Settings."); return }
            state.projectFolder = url
        } else {
            guard MediaTools.locate(override: url.path) != nil else { banner = L("Choose ffmpeg and install its companion ffprobe."); return }
            state.ffmpegPath = url.path
        }
        banner = ""
        persist()
    }

    func resetFFmpeg() { state.ffmpegPath = nil; persist() }

    var expiry: Date? { displayedSerial.flatMap { state.expiries[$0] } }
    var expiryText: String {
        guard let expiry else { return L("Connect your iPhone to check expiry") }
        return expiry <= Date() ? L("The iPhone app has expired") : L("iPhone app expires in %@ days", String(RenewalPolicy.days(expiry)))
    }
    var renewText: String {
        guard let id = displayedSerial, let key = state.renewalMessages[id] else { return "" }
        return Strings.render(key, state.renewalArguments?[id] ?? [])
    }

    func start() {
        guard timer == nil else { return }
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats:true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
    }
    func stop() {
        timer?.invalidate()
        _ = control?.cancel()
        for (id, file) in prepared where id != active?.id { file.clean() }
        persist()
    }
    private func persist() {
        do { try JSONEncoder().encode(state).write(to:stateURL,options:.atomic) }
        catch { banner = L("Could not save the queue. Check free space on your Mac.") }
    }

    func poll() {
        guard !checking, !renewing else { return }
        checking = true
        let pinned = state.knownPhone
        let needDetails = lastLink == nil || Date().timeIntervalSince(lastDetails) > 25
        DispatchQueue.global(qos:.utility).async {
            let read = DeviceService.read(pinned:pinned)
            let name = needDetails ? read.device.flatMap { DeviceService.details($0.serial).name } : nil
            DispatchQueue.main.async {
                self.checking = false
                guard !self.renewing, self.state.knownPhone == pinned else { return }
                self.apply(read,name:name)
            }
        }
    }
    private func apply(_ read: DeviceReading, name: String?) {
        let previous = lastLink
        reading = read
        lastLink = read.device?.serial
        if previous != lastLink { lastLaunch = nil; lastDetails = .distantPast }
        guard let serial else { return }
        if let name { lastDetails = Date(); if state.names[serial] != name { state.names[serial] = name; persist() } }
        if let hello = read.hello {
            if state.knownPhone == nil { state.knownPhone = serial; persist() }
            if let date = hello.expiry {
                if date != state.expiries[serial] { state.expiries[serial] = date; persist() }
                scheduleReminder(for: serial, expiry: date)
            }
        }
        if active == nil, !renewing, let job = state.queue.next(for:serial) {
            if read.hello != nil { startJob(job, serial:serial); return }
            if considerRenewal(serial) { return }
            if lastLaunch == nil || Date().timeIntervalSince(lastLaunch!) >= 45 {
                lastLaunch = Date()
                DispatchQueue.global(qos:.utility).async { DeviceService.launch(serial) }
            }
        } else {
            _ = considerRenewal(serial)
        }
    }
    private func scheduleReminder(for serial: String, expiry: Date) {
        guard state.reminders?[serial] != expiry else { return }
        var reminders = state.reminders ?? [:]
        reminders[serial] = expiry
        state.reminders = reminders
        persist()
        let body = L("Connect and unlock your iPhone to renew CableDrop before it expires.")
        let title = L("CableDrop")
        let delay = max(1, expiry.timeIntervalSinceNow - 48 * 3600)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { allowed, _ in
            guard allowed else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            let request = UNNotificationRequest(identifier: "renew-" + serial, content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false))
            UNUserNotificationCenter.current().add(request)
        }
    }

    func enqueue(_ urls: [URL]) {
        if let warning = state.queue.add(urls, device: displayedSerial) { banner = warning } else { banner = "" }
        persist()
        guard !state.queue.items.isEmpty else { return }
        if !requestedNotifications {
            requestedNotifications = true
            UNUserNotificationCenter.current().requestAuthorization(options:[.alert]) { _,_ in }
        }
        if let serial, let next = state.queue.next(for:serial), reading.hello != nil, active == nil, !renewing {
            startJob(next, serial:serial)
        } else { poll() }
    }
    func cancel(_ id: UUID) {
        guard state.queue.canCancel(id) else { return }
        if active?.id == id {
            guard control?.cancel() == true else { return }
            active?.label = L("Cancelling")
        } else {
            state.queue.remove(id)
            prepared.removeValue(forKey:id)?.clean()
            persist()
        }
    }
    func retry(_ id: UUID) {
        guard let i = state.queue.items.firstIndex(where: { $0.id == id }) else { return }
        state.queue.items[i].error = nil
        state.queue.items[i].errorArguments = nil
        lastLaunch = nil; persist(); poll()
    }
    func toggleSound() { state.sound.toggle(); persist() }
    func login(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginStatus = SMAppService.mainApp.status
            if loginStatus == .requiresApproval { banner = L("Allow CableDrop in System Settings › Login Items.") }
        } catch { loginStatus = SMAppService.mainApp.status; banner = L("Move CableDrop to Applications, then check Login Items in System Settings.") }
    }

    private func startJob(_ job: QueueItem, serial: String) {
        guard active == nil, let i = state.queue.items.firstIndex(where: { $0.id == job.id }) else { return }
        state.queue.items[i].device = serial
        let token = JobControl()
        control = token
        active = Activity(id:job.id,label: FileRoute(job.url) == .remux ? L("Remuxing to MP4") : L("Checking file"))
        persist()
        let cached = prepared[job.id]
        let toolPath = state.ffmpegPath
        DispatchQueue.global(qos:.userInitiated).async {
            var media = cached
            do {
                if media == nil { media = try MediaPreparation.prepare(job.url, control:token, jobID:job.id, ffmpegPath:toolPath) }
                guard let media else { throw CableDropError("Could not open the file.") }
                let (size,hash) = try hashFile(media.file, checking:token.check)
                let offer = Offer(name:media.file.lastPathComponent,size:size,benchmark:false,sha256:hash)
                try offer.validate()
                try token.check()
                let peer = try USBMux.connect(phone:USBMux.select(USBMux.devices(),serial:serial))
                try token.bind { shutdown(peer.fd,SHUT_RDWR) }
                let input = try FileHandle(forReadingFrom:media.file)
                defer { try? input.close() }
                var sender = Sender()
                sender.beforeEnd = {
                    try token.beginCommit()
                    DispatchQueue.main.sync {
                        self.state.queue.markSubmitted(job.id)
                        self.active?.finishing = true
                        self.active?.label = L("Saving to Photos")
                        self.persist()
                    }
                }
                sender.progress = { sent,total,rate in
                    DispatchQueue.main.async {
                        guard self.active?.id == job.id else { return }
                        self.active = Activity(id:job.id,label:L("Sending"),sent:sent,total:total,rate:rate)
                    }
                }
                sender.notice = { _ in }
                let result = try sender.attempt(peer,input:input,offer:offer)
                DispatchQueue.main.async { self.completed(job,serial:serial,file:media,receipt:result.receipt) }
            } catch {
                let savedMedia = media
                let cancelled = (try? token.check()) == nil
                DispatchQueue.main.async { self.failed(job,media:savedMedia,error:error,cancelled:cancelled) }
            }
        }
    }
    private func completed(_ job: QueueItem, serial: String, file: PreparedMedia, receipt: Receipt) {
        let name = file.file.lastPathComponent
        state.queue.finish(job.id,receipt:receipt,name:name,serial:serial)
        file.clean(); prepared[job.id] = nil; control = nil; active = nil; persist()
        if state.sound, let sound = NSSound(named:"Glass") { sound.volume = 0.22; sound.play() }
        let notification = UNMutableNotificationContent()
        notification.title = L("CableDrop"); notification.body = L("%@ was saved to Recently Saved on your iPhone.", name)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:receipt.id,content:notification,trigger:nil))
        poll()
    }
    private func failed(_ job: QueueItem, media: PreparedMedia?, error: Error, cancelled: Bool) {
        control = nil; active = nil
        if cancelled { state.queue.remove(job.id); media?.clean(); prepared[job.id] = nil }
        else if error is LinkError {
            prepared[job.id] = media
            reading.hello = nil; reading.message = L("Disconnected. Transfer will resume when the iPhone reconnects.")
        } else {
            media?.clean(); prepared[job.id] = nil
            if let i = state.queue.items.firstIndex(where: { $0.id == job.id }) {
                let problem = (error as? CableDropError)?.detail ?? DisplayMessage(key: "Could not read or process this file. Check the original and available space.")
                state.queue.items[i].error = problem.key
                state.queue.items[i].errorArguments = problem.arguments
                state.queue.items[i].awaitingReceipt = nil
            }
        }
        persist()
    }

    @discardableResult private func considerRenewal(_ serial: String) -> Bool {
        guard state.knownPhone == serial,
              RenewalPolicy.due(expiry: expiry, now: Date(), wired: true, unlocked: true,
                                idle: active == nil && !renewing, last: state.attempts[serial]) else { return false }
        // A queued file can be waiting for an expired receiver. Renew before relaunching it.
        if !checkingRenewal { beginRenewal(serial, manual: false) }
        return true
    }
    func renewNow() {
        guard let serial, state.knownPhone == serial else { banner = L("Connect this iPhone and open CableDrop once."); return }
        guard active == nil else { banner = L("Wait for the current file to finish before renewing."); return }
        beginRenewal(serial, manual:true)
    }
    private func beginRenewal(_ serial: String, manual: Bool) {
        guard !renewing, !checkingRenewal else { return }
        checkingRenewal = true
        DispatchQueue.global(qos:.utility).async {
            let ready = DeviceService.details(serial).wired && DeviceService.unlocked(serial)
            DispatchQueue.main.async {
                self.checkingRenewal = false
                guard ready, self.serial == serial, self.active == nil, !self.renewing else {
                    if manual { self.banner = L("Connect and unlock the iPhone, then wait for the transfer to finish.") }; return
                }
                self.renewing = true
                self.banner = ""
                let old = self.state.expiries[serial]
                let project = self.state.projectFolder
                DispatchQueue.global(qos:.utility).async {
                    let result = Result { try DeviceService.renew(serial, project: project) }
                    DispatchQueue.main.async {
                        self.renewing = false
                        switch result {
                        case .success(let date):
                            self.state.expiries[serial] = date
                            self.scheduleReminder(for: serial, expiry: date)
                            self.state.attempts[serial] = RenewalStamp(expiry:date,attempted:Date(),failed:false)
                            self.state.renewalMessages[serial] = old == date ? "Reinstalled with the same expiry date" : "Expiration date updated"
                            self.state.renewalArguments?[serial] = nil
                        case .failure(let error):
                            if let old { self.state.attempts[serial] = RenewalStamp(expiry:old,attempted:Date(),failed:true) }
                            let problem = (error as? CableDropError)?.detail ?? DisplayMessage(key: "Renewal failed. Check your Xcode account and network.")
                            self.state.renewalMessages[serial] = problem.key
                            if self.state.renewalArguments == nil { self.state.renewalArguments = [:] }
                            self.state.renewalArguments?[serial] = problem.arguments
                        }
                        self.persist(); self.poll()
                    }
                }
            }
        }
    }
}
