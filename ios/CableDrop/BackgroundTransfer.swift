import BackgroundTasks
import UIKit

@MainActor
final class BackgroundTransfer {
    static let shared = BackgroundTransfer()
    private let identifier = (Bundle.main.bundleIdentifier ?? "com.example.cabledrop.ios") + ".receive.file"
    private var short = UIBackgroundTaskIdentifier.invalid
    private var extended: BGTask?
    private var current: String?
    private var cancel: (() -> Void)?
    private var bytes: Int64 = 0
    private var total: Int64 = 1
    private var registered = false

    func register() {
        guard #available(iOS 26.0, *), !registered else { return }
        registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
            MainActor.assumeIsolated {
                guard let self, self.current != nil, let job = task as? BGContinuedProcessingTask else {
                    task.setTaskCompleted(success: false)
                    return
                }
                self.extended = job
                job.progress.totalUnitCount = self.total
                job.progress.completedUnitCount = self.bytes
                job.expirationHandler = { [weak self, weak job] in
                    DispatchQueue.main.async {
                        guard let self, let job, self.extended === job else { return }
                        self.cancel?()
                        self.finish(false)
                    }
                }
                self.endShort()
            }
        }
    }

    func advance(_ offer: Offer, received: Int64, interrupt: @escaping () -> Void) {
        if current != offer.id {
            finish(false)
            current = offer.id
            cancel = interrupt
            short = UIApplication.shared.beginBackgroundTask(withName: L("Receiving a file with CableDrop")) { [weak self] in
                guard let self, self.extended == nil else { return }
                self.cancel?()
                self.finish(false)
            }
            if #available(iOS 26.0, *), registered, UIApplication.shared.applicationState == .active {
                let job = BGContinuedProcessingTaskRequest(identifier: identifier, title: L("CableDrop is receiving"), subtitle: offer.name)
                job.strategy = .fail
                try? BGTaskScheduler.shared.submit(job)
            }
        }
        total = offer.size + (offer.size < Int64.max ? 1 : 0)
        bytes = received
        if #available(iOS 26.0, *), let job = extended as? BGContinuedProcessingTask {
            job.progress.totalUnitCount = total
            job.progress.completedUnitCount = bytes
        }
    }

    func finish(_ success: Bool) {
        guard current != nil else { return }
        current = nil
        cancel = nil
        if #available(iOS 26.0, *), let job = extended as? BGContinuedProcessingTask, success {
            job.progress.completedUnitCount = job.progress.totalUnitCount
        }
        extended?.setTaskCompleted(success: success)
        extended = nil
        if #available(iOS 26.0, *), registered { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier) }
        endShort()
    }

    private func endShort() {
        guard short != .invalid else { return }
        UIApplication.shared.endBackgroundTask(short)
        short = .invalid
    }
}

final class PhoneDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        BackgroundTransfer.shared.register()
        return true
    }
}
