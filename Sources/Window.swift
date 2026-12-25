import SwiftUI
import AppKit

/// For the tests: a window nobody can see or click, which works as if it were in front without taking the keyboard.
final class UnseenWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

extension NSWorkspace {
    /// Opens a page, a file or a folder, except in the tests, which must never bring anything up on the screen.
    @MainActor func reveal(_ u: URL) { if !MainWindow.unseen { open(u) } }
    @MainActor func reveal(_ u: [URL], withApplicationAt app: URL, configuration c: OpenConfiguration) { if !MainWindow.unseen { open(u, withApplicationAt: app, configuration: c) } }
}

/// The main window. Narrow, it is as tall as its content, and its top edge stays put when that changes.
/// Dragged wider it becomes two columns, with a size of the user's own.
@MainActor
final class MainWindow: NSObject, NSWindowDelegate {
    static let shared = MainWindow()
    static let width: CGFloat = 400, listWidth: CGFloat = 300
    static let least = NSSize(width: 720, height: 480)   // the smallest it is with two columns
    static let turn: CGFloat = 560                       // let go below this and it returns to one
    static func unfolded(_ w: CGFloat) -> CGFloat { min(1, max(0, (w - width) / (least.width - width))) }
    static var unseen = false
    private(set) var window: NSWindow?
    private var model: Model?
    private var target: CGFloat = 0
    private var moving = false
    private var wideSize = NSSize(width: 900, height: 560)
    private var wide: Bool { model?.wide == true }
    private var began = NSRect.zero, last = NSSize.zero, low: CGFloat = 0, tall: CGFloat = 480   // while it is dragged
    private var turns = 0    // counts the movements between layouts, so that an interrupted one doesn't finish
    private var byTop = false, byLeft = false                                  // which edges are being dragged

    func open(_ model: Model, showing: Bool = true) {
        self.model = model
        let w = (MainWindow.unseen ? UnseenWindow.self : NSWindow.self).init(contentRect: NSRect(x: 0, y: 0, width: MainWindow.width, height: 216),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Satsuma"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.fullScreenNone]   // so the green button switches between one column and two
        w.minSize = NSSize(width: MainWindow.width, height: 60)
        w.backgroundColor = Paint.background
        let host = NSHostingView(rootView: HubView().environmentObject(model))
        host.sizingOptions = []
        w.contentView = host
        w.delegate = self
        w.center()
        if MainWindow.unseen { w.alphaValue = 0; w.ignoresMouseEvents = true } else { w.setFrameAutosaveName("main") }
        window = w
        let kept = UserDefaults.standard
        if !MainWindow.unseen {
            if let s = kept.string(forKey: "wideSize").map(NSSizeFromString), s.width >= MainWindow.least.width { wideSize = s }
            if kept.bool(forKey: "wide") { turn(true, animated: false) }
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, let w = window, e.window === w else { return e }
            let field = w.firstResponder as? NSTextView
            if model.freshSearch, let field { field.moveToEndOfDocument(nil); model.freshSearch = false }
            return model.key(e, typing: field != nil) ? nil : e
        }
        if target > 0 { let t = target; target = 0; fit(t, animated: false) }
        if showing { show() }
    }

    func show() {
        if MainWindow.unseen { window?.orderBack(nil); return }
        model?.closeMenu()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        placeButtons()
    }

    func fit(_ height: CGFloat, animated: Bool) {
        guard height != target else { return }
        target = height
        guard let w = window, !wide, !moving, !w.inLiveResize else { return }
        var f = w.frame
        f.origin.y += f.height - height
        f.size = NSSize(width: MainWindow.width, height: height)
        if let screen = w.screen?.visibleFrame, f.minY < screen.minY { f.origin.y = min(screen.minY, screen.maxY - height) }
        guard animated, w.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { w.setFrame(f, display: true); return }
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.3
            $0.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.1, 1)
            w.animator().setFrame(f, display: true)
        }
    }

    // MARK: One column or two

    /// Goes to the other layout, with the top left corner staying where it is.
    func turn(_ on: Bool, to exact: NSSize? = nil, animated: Bool = true) {
        guard let w = window, let model else { return }
        let smooth = animated && w.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        model.folding = smooth
        if on || !smooth { model.setWide(on) }   // on the way back, the page stays until the window has closed over it
        var f = w.frame
        let right = f.maxX
        let size = exact ?? (on ? NSSize(width: max(wideSize.width, MainWindow.least.width), height: max(wideSize.height, MainWindow.least.height))
            : NSSize(width: MainWindow.width, height: max(target, 60)))
        f.origin.y += f.height - size.height
        f.size = size
        if byLeft { f.origin.x = right - size.width }
        if let s = w.screen?.visibleFrame {   // kept on the screen
            f.size.width = min(f.width, s.width); f.size.height = min(f.height, s.height)
            f.origin.x = max(s.minX, min(f.minX, s.maxX - f.width))
            f.origin.y = max(s.minY, min(f.minY, s.maxY - f.height))
        }
        keep(on)
        guard smooth else { w.setFrame(f, display: true); return }
        moving = true
        turns += 1
        let mine = turns
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.3
            $0.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.1, 1)
            w.animator().setFrame(f, display: true)
        }
        // By the clock: when one movement interrupts another, macOS doesn't always say that it ended.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) { [weak self] in
            guard let self, self.turns == mine else { return }
            self.stop(at: f)
            self.moving = false
            model.folding = false
            if !on { model.setWide(false) }
            if !self.wide { let t = self.target; self.target = 0; self.fit(t, animated: false) }   // the content may have changed on the way
        }
    }

    /// Ends any movement that is under way.
    private func stop(at f: NSRect) {
        guard let w = window else { return }
        NSAnimationContext.runAnimationGroup { $0.duration = 0; w.animator().setFrame(f, display: true) }
        if w.frame != f { w.setFrame(f, display: true) }
    }

    private func keep(_ wide: Bool) {
        guard !MainWindow.unseen else { return }
        UserDefaults.standard.set(wide, forKey: "wide")
        UserDefaults.standard.set(NSStringFromSize(wideSize), forKey: "wideSize")
    }

    func windowShouldZoom(_ w: NSWindow, toFrame: NSRect) -> Bool { turn(!wide); return false }

    /// While it is dragged it follows the pointer. Between the two layouts its height goes along with its width, from as
    /// tall as the list to as tall as two columns need.
    func windowWillResize(_ w: NSWindow, to size: NSSize) -> NSSize {
        guard let model, !moving else { return size }
        // The proposed height only counts when the pointer is what changed it.
        if abs(size.height - last.height) > 0.5, abs(size.height - began.height) > 0.5 { tall = max(size.height, MainWindow.least.height) }
        let width = max(size.width, MainWindow.width).rounded(), t = MainWindow.unfolded(width)
        if model.folding != (t > 0 && t < 1) { model.folding = t > 0 && t < 1 }
        if model.wide != (t > 0) { model.setWide(t > 0) }
        last = NSSize(width: width, height: (low + (tall - low) * t).rounded())
        return last
    }
    func windowWillStartLiveResize(_ n: Notification) {
        guard let w = window else { return }
        stop(at: w.frame); turns += 1; moving = false   // the pointer has it now
        let p = Model.pointer()
        began = w.frame; last = w.frame.size
        low = max(target, 60)   // apps that come and go meanwhile don't change it
        tall = max(MainWindow.least.height, wide ? w.frame.height : 0)
        byTop = p.y > began.maxY - 8; byLeft = p.x < began.minX + 8
    }
    /// Let go between the two, it goes on to the nearer one.
    func windowDidEndLiveResize(_ n: Notification) {
        guard let w = window else { return }
        let width = w.frame.width
        if width > MainWindow.width, width < MainWindow.least.width {
            let on = width >= MainWindow.turn
            turn(on, to: on ? NSSize(width: MainWindow.least.width, height: tall) : nil)
            if on { wideSize = NSSize(width: MainWindow.least.width, height: tall); keep(true) }
        } else {
            model?.folding = false
            if wide != (width >= MainWindow.least.width) { model?.setWide(!wide) }
            if wide { wideSize = w.frame.size }
            keep(wide)
            if !wide { let t = target; target = 0; fit(t, animated: true) }
        }
        byTop = false; byLeft = false
    }

    /// Lines the window buttons up with the rows' marks and centres them in the 44-point bar.
    private func placeButtons() {
        guard let w = window, let close = w.standardWindowButton(.closeButton), let bar = close.superview, let box = bar.superview else { return }
        var f = box.frame
        f.size.height = 44
        f.origin.y = w.frame.height - 44
        if box.frame != f { box.frame = f }
        let buttons = [close, w.standardWindowButton(.miniaturizeButton), w.standardWindowButton(.zoomButton)].compactMap { $0 }
        for (i, b) in buttons.enumerated() {
            let p = NSPoint(x: 19 + CGFloat(i) * 20, y: (bar.frame.height - b.frame.height) / 2)
            if b.frame.origin != p { b.setFrameOrigin(p) }
        }
    }
    func windowDidResize(_ n: Notification) {
        placeButtons()
        // The top edge stays where it is unless that is the one being dragged.
        if let w = window, w.inLiveResize, !byTop, abs(w.frame.maxY - began.maxY) > 0.5 { w.setFrameOrigin(NSPoint(x: w.frame.minX, y: began.maxY - w.frame.height)) }
        // macOS can also place the window itself, for example on one half of the screen.
        if let w = window, let model, !moving, !w.inLiveResize, !model.folding, model.wide != (w.frame.width >= MainWindow.turn) { model.setWide(!model.wide) }
    }
    func windowDidBecomeKey(_ n: Notification) { placeButtons() }
    func windowDidResignKey(_ n: Notification) { placeButtons() }
}
