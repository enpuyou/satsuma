import SwiftUI
import AppKit

/// One line of a menu. The menus are made once, when they open, so nothing that changes meanwhile can redraw them.
struct MenuLine {
    var title = ""     // empty for a dividing line
    var enabled = true, checked = false
    var lines: [MenuLine] = []
    var run: () -> Void = {}

    static let divider = MenuLine()

    @MainActor static func menu(_ lines: [MenuLine]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for l in lines {
            if l.title.isEmpty { if menu.items.last?.isSeparatorItem == false { menu.addItem(.separator()) }; continue }
            let i = LineItem(title: l.title, run: l.run)
            i.isEnabled = l.enabled
            i.state = l.checked ? .on : .off
            if !l.lines.isEmpty { i.submenu = MenuLine.menu(l.lines) }
            menu.addItem(i)
        }
        if menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.items.count - 1) }
        return menu
    }
}

private final class LineItem: NSMenuItem {
    private let run: () -> Void
    init(title: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(chosen), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("not used") }
    @objc private func chosen() { run() }
}

/// Opens a menu when it is pressed, or only on a right-click, which leaves every other click to what is underneath.
final class MenuSpot: NSView {
    static var open: (NSMenu, NSView, NSEvent?) -> Void = { menu, view, event in   // the tests look at the menu instead
        if let event { NSMenu.popUpContextMenu(menu, with: event, for: view) }
        else { menu.popUp(positioning: nil, at: NSPoint(x: -12, y: view.isFlipped ? view.bounds.maxY + 2 : -2), in: view) }
    }
    var lines: () -> [MenuLine] = { [] }, rightClick = false
    var closed: () -> Void = {}

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard rightClick else { return super.hitTest(point) }
        guard let e = NSApp.currentEvent, e.type == .rightMouseDown || (e.type == .leftMouseDown && e.modifierFlags.contains(.control)) else { return nil }
        return super.hitTest(point)
    }
    override func rightMouseDown(with event: NSEvent) { if rightClick { MenuSpot.open(MenuLine.menu(lines()), self, event) } }
    override func mouseDown(with event: NSEvent) { if rightClick { rightMouseDown(with: event) } else { press() } }
    func press() { MenuSpot.open(MenuLine.menu(lines()), self, nil); closed() }
}

struct MenuArea: NSViewRepresentable {
    var rightClick = false
    let lines: () -> [MenuLine]
    var spot: (MenuSpot) -> Void = { _ in }
    var closed: () -> Void = {}
    func makeNSView(context: Context) -> MenuSpot { let v = MenuSpot(); update(v); spot(v); return v }
    func updateNSView(_ v: MenuSpot, context: Context) { update(v) }
    private func update(_ v: MenuSpot) { v.rightClick = rightClick; v.lines = lines; v.closed = closed }
}

/// A word that opens a menu, and answers to the pointer as the other words do.
struct TextMenu: View {
    let text: String, lines: () -> [MenuLine]
    @State private var over = false
    @State private var spot: MenuSpot?
    var body: some View {
        Text(text).font(.small).foregroundStyle(over ? Paint.text : Paint.quiet).underline(over).fixedSize().frame(minHeight: 28)
            .overlay { MenuArea(lines: lines, spot: { v in Task { @MainActor in spot = v } }, closed: { over = false }).onHover { over = $0 } }
            .accessibilityElement(children: .ignore).accessibilityLabel(text).accessibilityAddTraits(.isButton)
            .accessibilityAction { spot?.press() }
    }
}

extension Model {
    /// Everything that can be done to an app, for the right-click menu and, without what is already on show, for More.
    func menu(_ r: Row, more: Bool = false) -> [MenuLine] {
        guard let t = r.tool else {
            guard let o = r.stray else { return [] }
            let first = more ? [] : [MenuLine(title: "Open") { self.act(.main, r) }, MenuLine(title: "Stop") { self.askStop(r) }]
                + (r.isVersion ? [MenuLine(title: "Restart") { self.restart(r) }] : []) + [.divider, MenuLine(title: "Info") { self.showInfo(r) }]
            return first + [MenuLine(title: "Copy address") { self.copyAddress(r) }, MenuLine(title: "Show folder") { self.showFolder(r) }, .divider]
                + (r.isVersion ? [] : [MenuLine(title: "Add to list") { self.adopt(o); MainWindow.shared.show() }])
        }
        if isCleaned(t) { return [MenuLine(title: "Start") { self.act(.main, r) }, .divider, MenuLine(title: "Remove") { self.act(.forget, r) }] }
        let up = isUp(t), busy = pending[t.id] != nil, failed = isFailed(t), clash = status(t).holder != nil
        var out: [MenuLine] = []
        if !more {
            if up { out.append(MenuLine(title: "Open", enabled: canOpen(t) && !busy) { self.act(.main, r) }) }
            else if failed, !isTucked(t) { out.append(clash ? MenuLine(title: "Fix") { self.act(.main, r) } : MenuLine(title: "Try again") { self.act(.start, r) }) }
            else { out.append(MenuLine(title: words(r).first?.text ?? "Start", enabled: !busy) { self.act(.main, r) }) }
            if t.kind == .server {
                out.append(MenuLine(title: "Stop", enabled: up && !busy) { self.askStop(r) })
                out.append(MenuLine(title: "Restart", enabled: up && !busy) { self.restart(t) })
            }
            out += [.divider, MenuLine(title: "Info") { self.showInfo(r) }]
        }
        if failed, !clash { out.append(MenuLine(title: "Fix with Claude") { self.fixWithClaude(t) }) }
        if t.kind == .server { out.append(MenuLine(title: "Copy address", enabled: up && canOpen(t)) { self.copyAddress(r) }) }
        if t.kind != .link { out.append(MenuLine(title: "Show folder") { self.showFolder(r) }) }
        out.append(.divider)
        if t.copyOf != nil { return out + [MenuLine(title: "Hide", enabled: !up && !busy) { self.hide(t) }] }
        let versions = more ? [] : versionMenu(t), free = !up && !busy && !hasVersions(t)
        if !versions.isEmpty { out.append(MenuLine(title: "Versions", lines: versions)) }
        out.append(MenuLine(title: "Edit") { self.edit(t); MainWindow.shared.show() })
        out.append(isTucked(t) ? MenuLine(title: "Unhide") { self.unhide(t) } : MenuLine(title: "Hide", enabled: free) { self.hide(t) })
        return out + [MenuLine(title: "Remove", enabled: free) { self.remove(t) }]
    }

    /// Every version of an app, to start or open one. Empty when there is nothing to choose from.
    func versionMenu(_ t: Tool) -> [MenuLine] {
        guard t.copyOf == nil, let list = choices[t.id], list.count > 1 else { return [] }
        let on = Set(ordered.filter { ($0.id == t.id || $0.parent?.id == t.id) && started($0) != nil }.compactMap { version($0)?.root })
        func lines(_ which: (Choice) -> Bool) -> [MenuLine] {
            list.filter(which).map { c in MenuLine(title: c.name, enabled: c.ready, checked: on.contains(c.version.root)) { self.choose(c, of: t) } }
        }
        let releases = lines { $0.kind == .release }, waiting = lines { $0.kind == .folder && !$0.ready }
        return lines { $0.kind == .usual } + (releases.isEmpty ? [] : [MenuLine(title: "Releases", lines: releases)]) + [.divider]
            + lines { $0.kind == .folder && $0.ready } + (waiting.isEmpty ? [] : [MenuLine(title: "Not set up", lines: waiting)])
    }
}
