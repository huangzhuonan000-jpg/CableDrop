import SwiftUI
import UIKit

@MainActor
final class ReceiverModel: ObservableObject {
    @Published var event = ReceiveEvent.stopped("")
    @Published var history = [ReceivedPreview]()
    @Published var listenerFailed = false
    @Published var filename = ""
    private let listener = Listener()
    private var started = false
    private var debugStreams = 0
    private var receiving = false

    func start() {
        guard !started else { return }
        started = true
        listenerFailed = false
        event = .stopped("")
        let status = PhoneStatus(name: UIDevice.current.name, expiry: Listener.profileExpiry())
        let listener = self.listener
        refresh()
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try listener.run(status: status) { event in
                    DispatchQueue.main.async { self.show(event) }
                }
            } catch {
                DispatchQueue.main.async {
                    self.started = false
                    self.listenerFailed = true
                    self.show(.stopped((error as? CableDropError)?.message ?? L("Could not start the receiver.")))
                }
            }
        }
    }

    private func refresh() {
        DispatchQueue.global(qos: .utility).async {
            guard let rows = try? RecentPreviews(store: Listener.store()).history() else { return }
            DispatchQueue.main.async { self.history = rows }
        }
    }

    private func show(_ event: ReceiveEvent) {
        if case .debugBenchmark(let opened) = event {
            debugStreams = max(0, debugStreams + (opened ? 1 : -1))
            UIApplication.shared.isIdleTimerDisabled = receiving || debugStreams > 0
            return
        }
        self.event = event
        switch event {
        case .debugBenchmark: break
        case let .receiving(offer, bytes, _):
            filename = offer.name
            receiving = true
            BackgroundTransfer.shared.advance(offer, received: bytes, interrupt: listener.interrupt)
        case .checking, .saving: receiving = true
        case .finished:
            receiving = false
            BackgroundTransfer.shared.finish(true)
            refresh()
        case .stopped, .connected:
            receiving = false
            BackgroundTransfer.shared.finish(false)
        }
        UIApplication.shared.isIdleTimerDisabled = receiving || debugStreams > 0
    }
}

private let inkBlue = Color(red: 0, green: 113/255, blue: 227/255)
private func fileSize(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

struct ContentView: View {
    @ObservedObject var model: ReceiverModel
    @State private var photosUnavailable = false
    private var card: Color { Color(uiColor: .secondarySystemGroupedBackground) }
    private var title: String {
        switch model.event {
        case .receiving: return L("Receiving")
        case .checking: return L("Verifying")
        case .saving: return L("Saving to Photos")
        case .finished: return L("Saved to Photos › Recently Saved")
        case .stopped, .debugBenchmark: return model.listenerFailed ? L("Receiver paused") : L("Waiting for Mac")
        case .connected: return L("Connected to Mac")
        }
    }
    private var symbol: String {
        switch model.event {
        case .finished: return "checkmark.circle.fill"
        case .receiving, .saving, .checking: return "arrow.down.circle.fill"
        default: return "cable.connector"
        }
    }

    private func openPhotos() {
        guard let url = URL(string: "photos-redirect://") else { return }
        UIApplication.shared.open(url, options: [:]) { ok in photosUnavailable = !ok }
    }

    @ViewBuilder private var detail: some View {
        switch model.event {
        case let .receiving(offer, bytes, rate):
            Text(offer.name).font(.subheadline).lineLimit(2)
            ProgressView(value: Double(bytes), total: Double(offer.size)).tint(inkBlue)
            HStack {
                Text(String(format: "%.0f%% · %.1f MB/s", Double(bytes) / Double(offer.size) * 100, rate))
                Spacer()
                Text(rate > 0 ? L("About %@ s left", String(Int(ceil(Double(offer.size-bytes)/1e6/rate)))) : L("Estimating…"))
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        case .finished:
            if !model.filename.isEmpty { Text(model.filename).font(.subheadline).foregroundStyle(.secondary) }
            Button(action: openPhotos) { Label(L("Open Photos"), systemImage: "photo.on.rectangle.angled") }
                .buttonStyle(.borderedProminent).tint(inkBlue)
        case .stopped(let reason):
            Text(reason.isEmpty ? L("Connect your Mac with a USB cable, then drag a file to the CableDrop menu bar icon.") : reason)
                .font(.subheadline).foregroundStyle(.secondary)
            if model.listenerFailed { Button(L("Try again")) { model.start() } }
        case .checking, .saving: Text(model.filename).font(.subheadline).foregroundStyle(.secondary)
        case .connected: Text(L("Ready to receive files.")).font(.subheadline).foregroundStyle(.secondary)
        case .debugBenchmark: EmptyView()
        }
    }

    private func thumbnail(_ entry: ReceivedPreview) -> some View {
        let video = (try? MediaKind.of(entry.item.name)) == .video
        return ZStack(alignment: .bottomTrailing) {
            if let data = entry.jpeg, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill().frame(width: 46, height: 46).clipped()
                if video {
                    Image(systemName: "play.fill").font(.system(size: 8)).foregroundStyle(.white)
                        .padding(4).background(.black.opacity(0.55), in: Circle()).padding(3)
                }
            } else {
                Image(systemName: video ? "film" : "photo").foregroundStyle(inkBlue)
                    .frame(width: 46, height: 46).background(inkBlue.opacity(0.08))
            }
        }.frame(width: 46, height: 46).clipShape(RoundedRectangle(cornerRadius: 9)).accessibilityHidden(true)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 14) {
                        Image(systemName: symbol).font(.system(size: 29, weight: .medium)).foregroundStyle(inkBlue)
                        Text(title).font(.title2.bold())
                        detail
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
                        .background(card, in: RoundedRectangle(cornerRadius: 23))
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L("Recently received")).font(.headline).padding(.horizontal, 5)
                        Text(L("Find your files in Photos › Recently Saved.")).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 5)
                        VStack(spacing: 0) {
                            if model.history.isEmpty {
                                Text(L("Files you receive will appear here.")).font(.subheadline).foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(19)
                            }
                            ForEach(model.history) { entry in
                                let row = entry.item
                                Button(action: openPhotos) {
                                    HStack(spacing: 12) {
                                        thumbnail(entry)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(row.name).font(.subheadline.weight(.medium)).lineLimit(2)
                                            Text(fileSize(row.bytes) + "  ·  " + row.date.formatted(.dateTime.month().day().hour().minute()))
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 4)
                                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                                    }.padding(.horizontal, 15).padding(.vertical, 10).contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityHint(L("Open Photos"))
                                if row.id != model.history.last?.id { Divider().padding(.leading, 73) }
                            }
                        }.background(card, in: RoundedRectangle(cornerRadius: 19))
                    }
                }.padding(.horizontal, 18).padding(.top, 12)
            }.background(Color(uiColor: .systemGroupedBackground)).navigationTitle(L("CableDrop"))
        }.onAppear { model.start() }
            .alert(L("Open Photos from the Home Screen and go to Recently Saved."), isPresented: $photosUnavailable) { Button(L("OK")) {} }
    }
}

@main
struct CableDropApp: App {
    @UIApplicationDelegateAdaptor(PhoneDelegate.self) var delegate
    @StateObject private var model = ReceiverModel()
    var body: some Scene { WindowGroup { ContentView(model: model) } }
}
