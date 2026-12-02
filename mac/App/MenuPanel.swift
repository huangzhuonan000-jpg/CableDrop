import AppKit
import Carbon
import SwiftUI

@MainActor
final class PanelDragState: ObservableObject {
    @Published var hovering = false
}

@MainActor
final class FileDragSurface: NSView {
    var click: ((CGFloat?) -> Void)?
    var enter: ((Int, Bool, CGFloat) -> Bool)?
    var leave: ((Int) -> Void)?
    var drop: ((Int, [URL]) -> Bool)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { super.init(coder: coder); registerForDraggedTypes([.fileURL]) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        if let click { click(convert(event.locationInWindow, from: nil).x) } else { super.mouseDown(with: event) }
    }
    override func accessibilityPerformPress() -> Bool {
        guard let click else { return super.accessibilityPerformPress() }
        click(nil)
        return true
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let files = sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        let offset = convert(sender.draggingLocation, from: nil).x
        return enter?(sender.draggingSequenceNumber, files && sender.draggingSourceOperationMask.contains(.copy), offset) == true ? .copy : []
    }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        if let sender { leave?(sender.draggingSequenceNumber) }
    }
    override func draggingEnded(_ sender: NSDraggingInfo) { leave?(sender.draggingSequenceNumber) }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        NSApp.preventWindowOrdering()
        return true
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let files = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return drop?(sender.draggingSequenceNumber, files) ?? false
    }
}

private final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
private final class FlippedView: NSView { override var isFlipped: Bool { true } }
private final class FlippedClip: NSClipView { override var isFlipped: Bool { true } }

@MainActor
final class MenuPanel {
    private let window = FloatingPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                       backing: .buffered, defer: false)
    let surface = FileDragSurface(frame: .zero)
    private let scroll = NSScrollView()
    private let document = FlippedView()
    private let host: NSHostingController<Panel>
    private var anchor: MenuAnchor?
    private var anchoredScreen: MenuScreen?
    private var layoutPending = false
    private var clipObserver: NSObjectProtocol?

    init(_ content: Panel) {
        host = NSHostingController(rootView: content)
        host.sizingOptions = []
        window.title = L("CableDrop panel")
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.hidesOnDeactivate = false
        window.isFloatingPanel = true
        window.becomesKeyOnlyIfNeeded = true
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 16
        surface.layer?.cornerCurve = .continuous
        surface.layer?.masksToBounds = true
        scroll.contentView = FlippedClip()
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.scrollerStyle = .overlay
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets()
        scroll.autoresizingMask = [.width, .height]
        scroll.documentView = document
        document.addSubview(host.view)
        surface.addSubview(scroll)
        window.contentView = surface
        scroll.contentView.postsFrameChangedNotifications = true
        clipObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification,
                                                               object: scroll.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, abs(self.scroll.contentView.bounds.width - self.document.frame.width) > 0.5 else { return }
                self.contentsChanged()
            }
        }
    }
    deinit { if let clipObserver { NotificationCenter.default.removeObserver(clipObserver) } }

    var isVisible: Bool { window.isVisible }
    var windowNumber: Int { window.windowNumber }

    private static var screens: [MenuScreen] {
        NSScreen.screens.map {
            MenuScreen(id: ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0,
                       frame: $0.frame, visible: $0.visibleFrame, safeTop: $0.safeAreaInsets.top)
        }
    }
    private func currentAnchor(_ button: NSStatusBarButton, pointer: CGPoint?, offset: CGFloat? = nil) -> MenuAnchor? {
        guard let itemWindow = button.window, let screen = itemWindow.screen,
              let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        let bounds = itemWindow.convertToScreen(button.convert(button.bounds, to: nil))
        return MenuAnchor.locate(button: bounds, screenID: id.uint32Value, pointer: pointer, offsetInButton: offset, screens: Self.screens)
    }
    func show(at button: NSStatusBarButton, pointer: CGPoint?, offset: CGFloat?) {
        guard let location = currentAnchor(button, pointer: pointer, offset: offset) else { return }
        anchor = location
        anchoredScreen = Self.screens.first { $0.id == location.screenID }
        layout()
        window.orderFrontRegardless()
    }
    func hide() { window.orderOut(nil) }
    func screenChanged(at button: NSStatusBarButton) {
        guard isVisible, let saved = anchor else { return }
        if let current = currentAnchor(button, pointer: nil),
           current.screenID == saved.screenID || Self.screens.allSatisfy({ $0.id != saved.screenID }) {
            anchor = current
        } else if let old = anchoredScreen, let next = Self.screens.first(where: { $0.id == saved.screenID }) {
            anchor = MenuAnchor(screenID: next.id, rect: saved.rect.offsetBy(dx: next.frame.maxX - old.frame.maxX,
                                                                             dy: next.frame.maxY - old.frame.maxY))
        }
        layout()
    }
    func contentsChanged() {
        guard isVisible, !layoutPending else { return }
        layoutPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.layoutPending = false
            if self.isVisible { self.layout() }
        }
    }
    private func layout() {
        guard let anchor, let screen = Self.screens.first(where: { $0.id == anchor.screenID }) else { return }
        anchoredScreen = screen
        let width = PanelLayout.width(on: screen)
        let size = host.sizeThatFits(in: NSSize(width: width, height: CGFloat.greatestFiniteMagnitude))
        let height = max(1, ceil(size.height))
        let frame = PanelLayout.frame(anchor: anchor.rect, on: screen, contentHeight: height)
        let scrollY = scroll.contentView.bounds.minY
        if window.frame != frame { window.setFrame(frame, display: false) }
        scroll.frame = surface.bounds
        let overflows = height > frame.height
        if scroll.hasVerticalScroller != overflows { scroll.hasVerticalScroller = overflows }
        document.setFrameSize(NSSize(width: max(1, document.frame.width), height: height))
        scroll.tile()
        // “始终显示滚动条”可能占用右侧空间。用实际可见宽度再排版，保留取消和关闭按钮。
        let textWidth = max(1, min(width, scroll.contentView.bounds.width))
        let textHeight = textWidth == width ? height :
            ceil(host.sizeThatFits(in: NSSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude)).height)
        document.setFrameSize(NSSize(width: textWidth, height: textHeight))
        host.view.frame = document.bounds
        scroll.contentView.scroll(to: NSPoint(x: 0, y: min(max(0, scrollY), max(0, textHeight - frame.height))))
        scroll.reflectScrolledClipView(scroll.contentView)
        window.invalidateShadow()
    }
}

// 仅在面板可见时订阅一个 Esc 快捷键，让键盘焦点留在原来的 App。
@MainActor
final class PanelEscape {
    private var reference: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var local: Any?
    private let dismiss: () -> Void
    private nonisolated static let signature: OSType = 0x43445250  // CDRP

    init(dismiss: @escaping () -> Void) { self.dismiss = dismiss }
    func start() {
        guard local == nil else { return }
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  id.signature == PanelEscape.signature, id.id == 1 else { return OSStatus(eventNotHandledErr) }
            let control = Unmanaged<PanelEscape>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { control.dismiss() }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        RegisterEventHotKey(UInt32(kVK_Escape), 0, EventHotKeyID(signature: Self.signature, id: 1),
                            GetApplicationEventTarget(), 0, &reference)
        local = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == UInt16(kVK_Escape) else { return event }
            self?.dismiss()
            return nil
        }
    }
    func stop() {
        if let reference { UnregisterEventHotKey(reference); self.reference = nil }
        if let handler { RemoveEventHandler(handler); self.handler = nil }
        if let local { NSEvent.removeMonitor(local); self.local = nil }
    }
}
