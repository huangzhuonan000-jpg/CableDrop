import AppKit
import SwiftUI

let cabledropBlue = Color(red:0,green:113.0/255,blue:227.0/255)
private let plate = Color(nsColor:.controlBackgroundColor)
private func humanSize(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount:n,countStyle:.file) }

private struct TransferProgressStyle: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        let fraction = configuration.fractionCompleted ?? 0
        GeometryReader { geometry in
            Capsule().fill(.quaternary)
                .overlay(alignment: .leading) {
                    Capsule().fill(cabledropBlue)
                        .frame(width: geometry.size.width * CGFloat(fraction))
                }
        }
        .frame(height: 8)
        .padding(.vertical, 6)
        .accessibilityRepresentation { ProgressView(value: fraction).progressViewStyle(.linear) }
    }
}

struct Panel: View {
    @ObservedObject var model: AppModel
    let settings: () -> Void
    @ObservedObject var drag: PanelDragState
    let close: () -> Void
    @Environment(\.colorScheme) private var appearance
    private var background: Color {
        appearance == .dark ? Color(white: 0.115) : Color(red: 0.953, green: 0.957, blue: 0.965)
    }

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:9) {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:34,height:34)
                Text(L("CableDrop")).font(.system(size:21,weight:.semibold))
                Spacer()
                Button { model.toggleSound() } label: { Image(systemName:model.state.sound ? "speaker.wave.2" : "speaker.slash") }
                    .help(model.state.sound ? L("Mute") : L("Enable sound")).accessibilityLabel(L("Completion sound"))
                Button(action:settings) { Image(systemName:"gearshape") }.help(L("Settings")).accessibilityLabel(L("Settings"))
                Button(action:close) { Image(systemName:"xmark") }.help(L("Close panel (Esc)")).accessibilityLabel(L("Close panel"))
            }.font(.system(size:15)).buttonStyle(.borderless)
            HStack(spacing:12) {
                Image(systemName:"iphone").font(.system(size:29,weight:.light)).foregroundStyle(cabledropBlue)
                    .frame(width:42,height:48).background(cabledropBlue.opacity(0.08),in:RoundedRectangle(cornerRadius:12))
                VStack(alignment:.leading,spacing:5) {
                    Text(model.name).font(.system(size:15,weight:.semibold)).lineLimit(1)
                    if model.serial != nil { Text(model.speed).font(.caption).foregroundStyle(.secondary) }
                    HStack(spacing:5) {
                        Circle().fill(model.reading.hello != nil ? .green : Color.secondary.opacity(0.6)).frame(width:6,height:6)
                        Text(model.reading.message).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if model.reading.candidates.count > 1 || (model.serial == nil && !model.reading.candidates.isEmpty) {
                    Menu {
                        ForEach(model.reading.candidates, id: \.device.serial) { phone in
                            Button {
                                model.selectPhone(phone.device.serial)
                            } label: {
                                let name = model.state.names[phone.device.serial] ?? phone.name
                                let label = (name.isEmpty ? "iPhone" : name) + " · " + phone.device.serial.suffix(6)
                                if phone.device.serial == model.serial { Label(label, systemImage: "checkmark") }
                                else { Text(label) }
                            }
                        }
                    } label: { Image(systemName: "chevron.up.chevron.down") }
                        .fixedSize().help(L("Choose an iPhone")).accessibilityLabel(L("Choose an iPhone"))
                        .disabled(model.active != nil || model.renewing)
                }
            }.padding(13).frame(maxWidth:.infinity,alignment:.leading).background(plate,in:RoundedRectangle(cornerRadius:15))
            if model.speed.contains("USB 2") || model.speed.contains("1.5 Mb/s") || model.speed.contains("12 Mb/s") {
                Text(L("For faster transfers, try a USB 3 data cable and a high-speed port on your Mac or hub."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ZStack {
                RoundedRectangle(cornerRadius:15).fill(cabledropBlue.opacity(drag.hovering ? 0.14 : 0.055))
                RoundedRectangle(cornerRadius:15).strokeBorder(cabledropBlue.opacity(drag.hovering ? 0.85 : 0.40),style:StrokeStyle(lineWidth:1,dash:[5,4]))
                HStack(spacing:10) {
                    Image(systemName:"arrow.down.to.line.compact").font(.title2)
                    Text(drag.hovering ? L("Release to send to iPhone") : L("Drop here to send to iPhone")).font(.system(size:14,weight:.semibold))
                }.foregroundStyle(cabledropBlue)
            }.frame(height:70).accessibilityLabel(drag.hovering ? L("Release to send to iPhone") : L("Drop here to send to iPhone"))
            if !model.banner.isEmpty {
                HStack(alignment:.firstTextBaseline) {
                    Text(model.banner).font(.caption).textSelection(.enabled)
                    Spacer()
                    Button { model.banner = "" } label: { Image(systemName:"xmark") }
                        .buttonStyle(.borderless).accessibilityLabel(L("Dismiss"))
                }
            }
            VStack(alignment:.leading,spacing:14) {
                VStack(alignment:.leading,spacing:7) {
                    Text(L("Send queue")).font(.headline)
                    if model.state.queue.items.isEmpty {
                        Text(L("Queue is empty")).font(.caption).foregroundStyle(.secondary)
                    } else {
                        VStack(alignment:.leading,spacing:0) {
                            ForEach(model.state.queue.items) { row in
                                queueRow(row)
                                if row.id != model.state.queue.items.last?.id { Divider() }
                            }
                        }.background(plate,in:RoundedRectangle(cornerRadius:12))
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
                VStack(alignment:.leading,spacing:7) {
                    Text(L("Recently sent")).font(.headline)
                    if model.state.queue.history.isEmpty {
                        Text(L("No files sent yet")).font(.caption).foregroundStyle(.secondary)
                    } else {
                        VStack(spacing:0) {
                            ForEach(model.state.queue.history) { row in
                                HStack(spacing:10) {
                                    Image(systemName:(try? MediaKind.of(row.name)) == .image ? "photo" : "film")
                                        .font(.body).foregroundStyle(cabledropBlue).frame(width:24)
                                    VStack(alignment:.leading,spacing:3) {
                                        Text(row.name).font(.system(size:12,weight:.medium)).lineLimit(1).truncationMode(.middle)
                                        Text(L("Saved to iPhone Photos › Recently Saved")).font(.system(size:10.5)).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength:2)
                                    Text(humanSize(row.bytes)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                }.padding(.horizontal,11).padding(.vertical,9).help(row.date.formatted())
                                if row.id != model.state.queue.history.last?.id { Divider().padding(.leading,44) }
                            }
                        }.background(plate,in:RoundedRectangle(cornerRadius:12))
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.padding(.vertical,2)
            Divider()
            HStack(spacing:6) {
                Image(systemName:"calendar.badge.clock")
                Text(model.renewing ? L("Renewing the iPhone app…") : model.expiryText)
                Spacer()
                Button(L("Settings"),action:settings).buttonStyle(.link)
            }.font(.caption).foregroundStyle(.secondary)
        }.padding(15).frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true).background(background)

    }

    private func queueRow(_ row: QueueItem) -> some View {
        let activity = model.active?.id == row.id ? model.active : nil
        return VStack(alignment:.leading,spacing:6) {
            HStack {
                Text(row.url.lastPathComponent).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Spacer()
                if row.error != nil { Button(L("Retry")) { model.retry(row.id) }.buttonStyle(.link) }
                Button { model.cancel(row.id) } label: { Image(systemName:"xmark.circle") }.buttonStyle(.borderless)
                    .disabled(!model.state.queue.canCancel(row.id) || activity?.finishing == true).accessibilityLabel(L("Cancel transfer"))
            }
            if let activity, activity.total > 0 {
                ProgressView(value: Double(activity.sent), total: Double(activity.total))
                    .progressViewStyle(TransferProgressStyle())
                HStack {
                    Text(activity.finishing ? L("Saving to Photos") : String(format:"%.0f%% · %.1f MB/s",Double(activity.sent)/Double(activity.total)*100,activity.rate))
                    Spacer()
                    if activity.rate > 0 && !activity.finishing { Text(L("About %@ s left", String(Int(ceil(Double(activity.total-activity.sent)/1e6/activity.rate))))) }
                }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                Text(row.localizedError ?? activity?.label ?? (row.awaitingReceipt == true ? L("Waiting for the iPhone to confirm the save") : (model.reading.hello == nil ? L("Waiting for CableDrop on iPhone") : L("Waiting to send"))))
                    .font(.caption).foregroundStyle(row.error == nil ? Color.secondary : Color.orange)
            }
        }.padding(11)
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Form {
            Section(L("General")) {
                Toggle(L("Play a sound when finished"),isOn:Binding(get:{model.state.sound},set:{ _ in model.toggleSound() }))
                Toggle(L("Open at login"),isOn:Binding(get:{model.loginStatus == .enabled},set:model.login))
            }
            Section("ffmpeg") {
                HStack {
                    Text(model.state.ffmpegPath ?? L("Automatic search")).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button(L("Choose…")) { model.choosePath(project: false) }
                    if model.state.ffmpegPath != nil { Button(L("Reset")) { model.resetFFmpeg() } }
                }
            }
            Section(L("iPhone app expiry")) {
                HStack {
                    Text(model.state.projectFolder?.lastPathComponent ?? L("Source folder")).lineLimit(1)
                    Spacer()
                    Button(L("Choose source folder…")) { model.choosePath(project: true) }
                }
                HStack { Text(model.expiryText); Spacer(); Button(model.renewing ? L("Renewing…") : L("Renew now")) { model.renewNow() }.disabled(model.renewing || model.active != nil) }
                if let date = model.expiry {
                    Text(L("Expires  ") + date.formatted(date:.abbreviated,time:.shortened)).foregroundStyle(.secondary)
                }
                Text(model.renewText.isEmpty ? L("With two days or less remaining, connect and unlock the iPhone for automatic renewal.") : model.renewText)
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !model.banner.isEmpty { Text(model.banner).font(.caption) }
            LabeledContent(L("Version"),value:Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "1.0.0")
            Button(L("Quit CableDrop")) { NSApp.terminate(nil) }
        }.formStyle(.grouped).frame(width:415,height:490)
    }
}
