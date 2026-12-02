import Foundation
import CoreGraphics

struct MenuScreen: Equatable {
    let id: UInt32
    let frame: CGRect
    let visible: CGRect
    let safeTop: CGFloat
    var ceiling: CGFloat { min(visible.maxY, frame.maxY - safeTop) }
}

struct MenuAnchor: Equatable {
    let screenID: UInt32
    let rect: CGRect

    static func locate(button: CGRect, screenID: UInt32, pointer: CGPoint?, offsetInButton: CGFloat? = nil,
                       screens: [MenuScreen]) -> MenuAnchor? {
        let measured = screens.first { $0.id == screenID }
        // macOS 可以在另一块屏幕显示菜单栏图标的副本，而按钮窗口仍报告原屏幕。
        if let pointer, let screen = screens.first(where: {
            $0.frame.contains(pointer) && pointer.y >= min($0.ceiling, $0.frame.maxY - max(1, button.height)) - 1
        }) {
            if screen.id == screenID && button.insetBy(dx: -1, dy: -1).contains(pointer) {
                return MenuAnchor(screenID: screen.id, rect: button)
            }
            let offset = offsetInButton.flatMap { (0...button.width).contains($0) ? $0 : nil } ?? button.width / 2
            let rect = CGRect(x: pointer.x - offset, y: screen.frame.maxY - button.height,
                              width: button.width, height: button.height)
            return MenuAnchor(screenID: screen.id, rect: rect)
        }
        guard let screen = measured ?? screens.first(where: { $0.frame.intersects(button) }) else { return nil }
        return MenuAnchor(screenID: screen.id, rect: button)
    }
}

enum PanelLayout {
    static let preferredWidth: CGFloat = 382
    static let edge: CGFloat = 6
    static func width(on screen: MenuScreen) -> CGFloat {
        min(preferredWidth, max(1, screen.visible.width - min(2 * edge, max(0, screen.visible.width - 1))))
    }

    static func frame(anchor: CGRect, on screen: MenuScreen, contentHeight: CGFloat) -> CGRect {
        let area = screen.visible
        let width = width(on: screen)
        let side = min(edge, max(0, (area.width - width) / 2))
        let lowX = area.minX + side
        let x = min(max(round(anchor.midX - width / 2), lowX), area.maxX - side - width)
        let bottom = area.minY + min(edge, max(0, area.height - 1))
        let top = max(bottom, min(anchor.minY, screen.ceiling) - 2)
        let height = min(max(0, ceil(contentHeight)), max(0, top - bottom))
        return CGRect(x: x, y: top - height, width: width, height: height)
    }
}

enum DropSite { case statusItem, panel }

struct FileDropRoute {
    private(set) var hover: (sequence: Int, site: DropSite)?
    private var delivered: Int?

    mutating func enter(_ sequence: Int, at site: DropSite, hasFiles: Bool) -> Bool {
        guard hasFiles, sequence != delivered else { return false }
        hover = (sequence, site)
        return true
    }

    mutating func leave(_ sequence: Int, at site: DropSite) {
        if hover?.sequence == sequence && hover?.site == site { hover = nil }
    }

    mutating func take(_ sequence: Int, urls: [URL]) -> [URL] {
        guard sequence != delivered else { return [] }
        var seen = Set<URL>()
        let files = urls.filter { $0.isFileURL && seen.insert($0.standardizedFileURL).inserted }
        guard !files.isEmpty else { return [] }
        delivered = sequence
        hover = nil
        return files
    }
}
