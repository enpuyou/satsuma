import SwiftUI
import AppKit

// Opens the real menu bar panel, clicks in it, and checks that it closes when the window opens.
// Uses the stand-in list in a temporary SATSUMA_HOME. Compiled with every source except main.swift.
@MainActor var failures = 0
@MainActor func check(_ ok: Bool, _ what: String) { print((ok ? "ok    " : "FAIL  ") + what); if !ok { failures += 1 } }

extension Model { static let shared = Model() }

@MainActor func run() async {
    func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    func buttons(_ v: NSView) -> [NSStatusBarButton] { ([v as? NSStatusBarButton].compactMap { $0 }) + v.subviews.flatMap(buttons) }
    func panel() -> NSWindow? { NSApp.windows.first { $0.isVisible && $0 !== MainWindow.shared.window && $0.frame.width == MenuView.width } }
    func toggle() async {
        NSApp.windows.compactMap { w in w.contentView?.superview ?? w.contentView }.flatMap(buttons).first?.performClick(nil)
        await pause(0.15)
    }
    func click(_ w: NSWindow, up: CGFloat) async {
        for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.postEvent(NSEvent.mouseEvent(with: t, location: NSPoint(x: 60, y: up), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
            await pause(0.04)
        }
        await pause(0.3)
    }
    func idle() -> Double { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) }
    let end = Date().addingTimeInterval(60)
    while idle() < 5 { if Date() > end { print("Skipped, because the Mac is in use"); exit(3) }; await pause(0.5) }
    // Switching to another app closes the panel, as it should. If someone does that during the check, it starts again.
    for attempt in 1...5 {
        failures = 0
        MainWindow.shared.window?.orderOut(nil)
        await toggle()
        let used = NSApp.isActive
        check(panel() != nil, "a click on the icon opens the panel")
        if let p = panel() {
            await click(p, up: 6 + PanelButton.height / 2)
            check(MainWindow.shared.window?.isVisible == true, "Open Satsuma shows the window")
            check(panel() == nil, "and closes the panel")
            await toggle()
            check(panel() != nil, "one click opens it again")
            await toggle()
            check(panel() == nil, "and one click closes it")
        }
        if failures == 0 || (used && NSApp.isActive) || attempt == 5 { break }
        print("another app was used during the check, so it starts again")
        await pause(1.5)
    }
    print(failures == 0 ? "All passed" : "\(failures) failed")
    exit(failures == 0 ? 0 : 1)
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        MainWindow.unseen = false
        MainWindow.shared.open(.shared)
        Task { await run() }
    }
}
struct Bar: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    var body: some Scene {
        MenuBarExtra { MenuView().environmentObject(Model.shared) } label: { Image(systemName: "wrench.and.screwdriver") }.menuBarExtraStyle(.window)
    }
}

setvbuf(stdout, nil, _IONBF, 0)
Store.prepare()
try Store.edit { $0 = ["Alpha", "Beta"].map { var t = Tool(id: $0.lowercased(), name: $0); t.dir = "/tmp"; t.command = "sleep 60"; return t } }
Bar.main()
