import AppKit
import SwiftUI
import XCTest
@testable import cabledrop

final class PanelAndDeviceTests: XCTestCase {
    private let screen = MenuScreen(id: 1, frame: CGRect(x: -1200, y: 0, width: 1200, height: 900),
                                    visible: CGRect(x: -1200, y: 40, width: 1200, height: 830), safeTop: 38)

    func testPanelFitsAtBothEdgesAndBelowNotch() {
        for x in [-1200, -10] {
            let frame = PanelLayout.frame(anchor: CGRect(x: x, y: 875, width: 22, height: 25),
                                          on: screen, contentHeight: 2000)
            XCTAssertTrue(screen.visible.contains(frame))
            XCTAssertLessThanOrEqual(frame.maxY, screen.ceiling)
            XCTAssertEqual(frame.width, PanelLayout.preferredWidth)
        }
    }

    func testVeryNarrowDisplayClampsWidth() {
        let rect = CGRect(x: 0, y: 0, width: 200, height: 260)
        let small = MenuScreen(id: 2, frame: rect, visible: rect, safeTop: 20)
        let frame = PanelLayout.frame(anchor: CGRect(x: 10, y: 242, width: 24, height: 18), on: small, contentHeight: 400)
        XCTAssertTrue(rect.contains(frame))
        XCTAssertEqual(frame.width, 188)
    }

    func testMenuBarReplicaUsesPointerScreen() {
        let secondary = MenuScreen(id: 2, frame: CGRect(x: 0,y: 0,width: 800,height: 600),
                                   visible: CGRect(x: 0,y: 0,width: 800,height: 577), safeTop: 0)
        let anchor = MenuAnchor.locate(button: CGRect(x: -451, y: 875, width: 25, height: 25), screenID: 1,
                                      pointer: CGPoint(x: 240, y: 590), offsetInButton: 5, screens: [screen, secondary])
        XCTAssertEqual(anchor?.screenID, 2)
        XCTAssertEqual(anchor?.rect.minX, 235)
    }

    func testSingleDropDeliveredOnceAcrossMenuAndPanel() {
        var route = FileDropRoute()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Demo.png")
        XCTAssertTrue(route.enter(1, at: .statusItem, hasFiles: true))
        XCTAssertTrue(route.enter(1, at: .panel, hasFiles: true))
        route.leave(1, at: .statusItem)
        XCTAssertEqual(route.hover?.site, .panel)
        XCTAssertEqual(route.take(1, urls: [url, url]), [url])
        XCTAssertTrue(route.take(1, urls: [url]).isEmpty)
    }

    private func phone(_ serial: String, open: Bool = true, connection: String = "USB") -> PhoneCandidate {
        PhoneCandidate(device: MuxDevice(id: 1, serial: serial, connection: connection, model: "iPhone", link: "USB 3"),
                       hello: open ? PhoneStatus(name: "iPhone", expiry: nil) : nil)
    }

    func testDiscoverAllAndRequireChoiceWhenAmbiguous() {
        let phones = [phone("left"), phone("right")]
        XCTAssertNil(DeviceService.reading(phones, preferred: nil).device)
        let chosen = DeviceService.reading(phones.reversed(), preferred: "left")
        XCTAssertEqual(chosen.candidates.count, 2)
        XCTAssertEqual(chosen.device?.serial, "left")
        XCTAssertNotNil(chosen.hello)
    }

    func testSingleOrMissingPinnedPhoneNeverRedirects() {
        let phones = [phone("right", open: false)]
        XCTAssertEqual(DeviceService.reading(phones, preferred: nil).device?.serial, "right")
        XCTAssertNil(DeviceService.reading(phones, preferred: nil).hello)
        XCTAssertNil(DeviceService.reading(phones, preferred: "left").device)
    }

    func testUSBFilteringIgnoresWirelessAndOtherProducts() {
        let wired = phone("left").device, wifi = phone("right", connection: "Network").device
        let tablet = MuxDevice(id: 2, serial: "tablet", connection: "USB", model: "iPad", link: "")
        XCTAssertEqual(try USBMux.select([wifi, wired, tablet], serial: nil).serial, "left")
        XCTAssertThrowsError(try USBMux.select([wifi], serial: "right"))
        XCTAssertThrowsError(try USBMux.select([wired, phone("right").device], serial: nil))
    }

    func testMuxIdentificationUsesProductFamilyBeforeUSBLabel() throws {
        let entry = USBEntry(name: "Demo", serial: "a-b", location: 5, speed: 4)
        func decode(_ fields: [String: Any]) throws -> MuxDevice {
            let row: [String: Any] = ["DeviceID": 2, "Properties": fields]
            return try XCTUnwrap(USBMux.decodeDevices(["DeviceList": [row]], registry: [entry]).first)
        }
        var properties: [String: Any] = ["SerialNumber": "ab", "ConnectionType": "USB"]
        XCTAssertTrue(try decode(properties).isWiredPhone)
        properties["ProductType"] = "iPhone"
        XCTAssertTrue(try decode(properties).isWiredPhone)
        XCTAssertTrue(try decode(properties).link.contains("10 Gb/s"))
        properties["ProductType"] = "iPad"
        XCTAssertFalse(try decode(properties).isWiredPhone)
    }

    func testMuxRequestAndNegotiatedSpeedMapping() throws {
        let data = try USBMux.packet(["MessageType": "Connect", "PortNumber": Int(Wire.port.bigEndian)], tag: 3)
        let words = data.prefix(16).withUnsafeBytes { raw in
            (0..<4).map { UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self)) }
        }
        XCTAssertEqual(words, [UInt32(data.count), 1, 8, 3])
        XCTAssertEqual(USBEntry.speedCode(host: 5, legacy: nil), 4)
    }

    @MainActor func testBannerCanBeDismissedByItsLocalizedAccessibilityLabel() throws {
        _ = NSApplication.shared
        let model = AppModel(preview: true)
        model.banner = L("Choose a video or an image.")
        let view = Panel(model: model, settings: {}, drag: PanelDragState(), close: {})
            .frame(width: PanelLayout.preferredWidth)
            .environment(\.accessibilityEnabled, true)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        window.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let expected = Strings.language == "zh-Hans" ? "关闭提示" : "Dismiss"
        func dismissButton(in element: AnyObject) -> AnyObject? {
            if element.accessibilityRole?() == .button, element.accessibilityLabel?() == expected {
                return element
            }
            for child in element.accessibilityChildren?() ?? [] {
                if let button = dismissButton(in: child as AnyObject) { return button }
            }
            return nil
        }
        let button = try XCTUnwrap(dismissButton(in: host), "Missing accessibility button: \(expected)")
        XCTAssertEqual(button.accessibilityPerformPress?(), true)
        XCTAssertTrue(model.banner.isEmpty)
    }

    // Point CABLEDROP_SNAPSHOT at a temporary PNG to keep a copy of this view.
    @MainActor func testDemoPanelRenders() throws {
        let env = ProcessInfo.processInfo.environment
        if let language = env["CABLEDROP_PREVIEW_LANGUAGE"] {
            var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
            arguments["AppleLanguages"] = [language]
            UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        }
        let dark = env["CABLEDROP_PREVIEW_DARK"] == "1"
        let app = NSApplication.shared
        let icon = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Bundle/CableDrop.png")
        app.applicationIconImage = try XCTUnwrap(NSImage(contentsOf: icon))
        let appearance = try XCTUnwrap(NSAppearance(named: dark ? .darkAqua : .aqua))
        app.appearance = appearance
        let model = AppModel(preview: true)
        let phone = MuxDevice(id: 1, serial: "demo", connection: "USB", model: "iPhone", link: "USB 3 · 10 Gb/s")
        let expiry = Date().addingTimeInterval(6 * 86400 - 60)
        let candidate = PhoneCandidate(device: phone, hello: PhoneStatus(name: "iPhone", expiry: expiry))
        model.reading = DeviceService.reading([candidate], preferred: nil)
        model.state.expiries[phone.serial] = expiry
        let item = QueueItem(FileManager.default.temporaryDirectory.appendingPathComponent("Demo Motion.mp4"))
        model.state.queue.items = [item]
        model.active = Activity(id: item.id, label: L("Sending"), sent: 720_000_000, total: 2_000_000_000, rate: 210)
        model.state.queue.history = [SentItem(id: "demo-image", name: "Demo Still.png", date: Date(), bytes: 4_200_000)]
        let view = Panel(model: model, settings: {}, drag: PanelDragState(), close: {})
            .frame(width: PanelLayout.preferredWidth).environment(\.colorScheme, dark ? .dark : .light)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = host
        let size = host.fittingSize
        XCTAssertEqual(size.width, PanelLayout.preferredWidth, accuracy: 1)
        XCTAssertGreaterThan(size.height, 350)
        window.setContentSize(size)
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(png.count, 2000)
        if let path = env["CABLEDROP_SNAPSHOT"] { try png.write(to: URL(fileURLWithPath: path)) }
    }
}
