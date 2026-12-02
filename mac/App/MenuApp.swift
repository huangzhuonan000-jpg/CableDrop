import AppKit
import Combine
import SwiftUI
import UserNotifications

@MainActor
final class MenuDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let model = AppModel()
    private let drag = PanelDragState()
    private var route = FileDropRoute()
    private var focusSequence: Int?
    private var dragSourceApp: NSRunningApplication?
    private var returningFocusUntil = Date.distantPast
    private var panel: MenuPanel!
    private lazy var escape = PanelEscape { [weak self] in self?.hidePanel() }
    private var item: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var subscription: AnyCancellable?

    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.setActivationPolicy(.accessory)
        UNUserNotificationCenter.current().delegate = self
        item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        panel = MenuPanel(Panel(model: model, settings: { [weak self] in self?.showSettings() },
                                drag: drag, close: { [weak self] in self?.hidePanel() }))
        configure(panel.surface, site: .panel)
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePanel)
            button.setAccessibilityLabel(L("CableDrop"))
            let surface = FileDragSurface(frame: button.bounds)
            surface.autoresizingMask = [.width, .height]
            surface.click = { [weak self] offset in self?.toggle(at: offset) }
            configure(surface, site: .statusItem)
            button.addSubview(surface)
        }
        subscription = model.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.refreshIcon(); self?.panel.contentsChanged() }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(displayChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        refreshIcon()
        model.start()
        if CommandLine.arguments.contains("--show-panel") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.showPanel() }
        }
    }
    private func configure(_ surface: FileDragSurface, site: DropSite) {
        surface.enter = { [weak self] sequence, files, offset in
            guard let self, self.route.enter(sequence, at: site, hasFiles: files) else { return false }
            if self.focusSequence != sequence {
                self.focusSequence = sequence
                self.returningFocusUntil = .distantPast
                self.dragSourceApp = NSWorkspace.shared.frontmostApplication
            }
            if site == .statusItem { self.showPanel(at: NSEvent.mouseLocation, offset: offset) }
            self.highlight()
            return true
        }
        surface.leave = { [weak self] sequence in
            self?.route.leave(sequence, at: site)
            self?.highlight()
        }
        surface.drop = { [weak self] sequence, urls in
            guard let self else { return false }
            let files = self.route.take(sequence, urls: urls)
            self.highlight()
            guard !files.isEmpty else { return false }
            // 某些拖放来源在松手时会让系统激活接收方。只在本次交接时把焦点交回。
            self.returningFocusUntil = Date().addingTimeInterval(0.8)
            self.model.enqueue(files)
            DispatchQueue.main.async { self.restoreDragFocus() }
            return true
        }
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        if Date() <= returningFocusUntil { DispatchQueue.main.async { self.restoreDragFocus() } }
    }
    private func restoreDragFocus() {
        guard Date() <= returningFocusUntil, let source = dragSourceApp, !source.isTerminated,
              source.processIdentifier != NSRunningApplication.current.processIdentifier,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == NSRunningApplication.current.processIdentifier else { return }
        NSApp.yieldActivation(to: source)
        if source.activate(from: .current, options: []) { returningFocusUntil = .distantPast }
    }
    private func highlight() {
        let hovering = route.hover != nil
        if drag.hovering != hovering { drag.hovering = hovering }
        item.button?.highlight(route.hover?.site == .statusItem)
    }
    @objc private func displayChanged() {
        if let button = item.button { panel.screenChanged(at: button) }
    }
    func application(_ application:NSApplication, open urls:[URL]) { model.enqueue(urls) }
    func applicationShouldHandleReopen(_ sender:NSApplication, hasVisibleWindows flag:Bool) -> Bool { showPanel(); return false }
    func applicationWillTerminate(_ notification:Notification) { escape.stop(); model.stop() }
    nonisolated func userNotificationCenter(_ center:UNUserNotificationCenter, willPresent notification:UNNotification,
                                             withCompletionHandler completionHandler:@escaping (UNNotificationPresentationOptions)->Void) {
        completionHandler([.banner,.list])
    }

    @objc private func togglePanel() { toggle(at: nil) }
    private func toggle(at offset: CGFloat?) {
        returningFocusUntil = .distantPast
        if panel.isVisible { hidePanel() } else { showPanel(at: NSEvent.mouseLocation, offset: offset) }
    }
    private func hidePanel() {
        escape.stop()
        panel.hide()
    }
    private func showPanel(at point: CGPoint? = nil, offset: CGFloat? = nil) {
        guard let button = item?.button else { return }
        panel.show(at: button, pointer: point, offset: offset)
        if panel.isVisible { escape.start() }
    }
    private func refreshIcon() {
        guard let button = item?.button else { return }
        let sym = model.active != nil ? "arrow.up.circle.fill" : (model.reading.hello != nil ? "iphone.gen3" : "iphone.slash")
        let image = NSImage(systemSymbolName:sym,accessibilityDescription:L("CableDrop")) ?? NSImage(systemSymbolName:"iphone",accessibilityDescription:L("CableDrop"))
        image?.isTemplate = true; button.image = image
        if let a=model.active {
            button.title = a.total > 0 ? String(format:" %.0f%%",Double(a.sent)/Double(a.total)*100) : " …"
        } else { button.title = "" }
        button.imagePosition = button.title.isEmpty ? .imageOnly : .imageLeading
        button.toolTip = L("CableDrop · ") + (model.active?.label ?? model.reading.message)
    }
    private func showSettings() {
        returningFocusUntil = .distantPast
        if settingsWindow == nil {
            let w=NSWindow(contentViewController:NSHostingController(rootView:SettingsView(model:model)))
            w.title=L("CableDrop Settings"); w.styleMask=[.titled,.closable]; w.isReleasedWhenClosed=false; w.center()
            settingsWindow=w
        }
        NSApp.activate(ignoringOtherApps:true); settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

struct MenuApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = MenuDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
