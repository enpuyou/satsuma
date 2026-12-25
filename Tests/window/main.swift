import SwiftUI
import AppKit

// Drives the real window with mouse and key events, against stand-in apps in a temporary SATSUMA_HOME.
// Usage: tests <folder for the stand-in apps> [first port]. Compiled with every source except main.swift.
@MainActor var failures = 0
@MainActor func check(_ ok: Bool, _ what: String) { print((ok ? "ok    " : "FAIL  ") + what); if !ok { failures += 1 } }

@MainActor func run(_ m: Model, _ folder: String) async {
    let win = MainWindow.shared
    func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    func until(_ seconds: Double = 12, _ done: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !done() { if Date() > end { return false }; await pause(0.05) }
        return true
    }
    func click(_ x: CGFloat, _ y: CGFloat, moved: Bool = true, count: Int = 1) async {
        let w = win.window!, q = NSPoint(x: w.frame.minX + x, y: w.frame.maxY - y)
        if moved, count == 1 { m.still = false; await pause(0.12) }   // the pointer moves, and the window redraws, before it clicks
        for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if moved { m.still = false }
            let p = w.convertPoint(fromScreen: q)
            NSApp.postEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1)!, atStart: false)
            await pause(0.04)
        }
        await pause(0.1)
    }
    func key(_ s: String, _ code: UInt16 = 0, _ flags: NSEvent.ModifierFlags = []) async {
        NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: win.window!.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!, atStart: false)
        await pause(0.12)
    }
    func y(_ id: String) -> CGFloat { 44 + (m.places[id].map { $0.y + $0.height / 2 } ?? 999) }
    func phase(_ id: String) -> Phase { m.tool(id).map { m.status($0).phase } ?? .stopped }
    func order() -> [String] { m.rows.compactMap { $0.tool?.id } }
    func word(_ id: String, _ x: CGFloat) async { m.selected = id; await pause(0.1); await click(x, y(id)) }
    let stop: CGFloat = 332, hide: CGFloat = 332, info: CGFloat = 369

    _ = await until { win.window?.isVisible == true && m.looks > 0 }   // open, and what is running has been read
    await pause(0.5)
    let top = win.window!.frame.maxY
    NSApp.deactivate()   // the first click has to work from another app
    await pause(0.3)
    check(order() == ["a", "b", "c", "d"], "starts in the order last used")

    await click(150, y("c"))
    check(m.pending["c"] == "Starting" || phase("c").self != .stopped, "a click starts an app")
    check(order().first == "c", "it goes to the top")
    let before = m.pending.count
    await click(150, 44 + 2 * 40 + 20, moved: false)
    check(m.pending.count <= before && phase("b") == .stopped && phase("a") == .stopped, "a second click without moving does nothing")
    check(await until { phase("c") == .running }, "it runs")
    check(await until { m.lifted == nil && m.raised == nil }, "it settles")

    await click(150, y("b")); _ = await until { phase("b") == .running }
    check(order().prefix(2) == ["b", "c"], "the newest running app is first")
    await word("c", stop)
    check(await until { phase("c") == .stopped && m.pending["c"] == nil }, "Stop stops it")
    check(order() == ["b", "c", "a", "d"], "a stopped app sits below the running one")

    await word("a", hide)
    check(m.tool("a")?.hidden == true && !order().contains("a"), "Hide hides")
    check(m.notice?.text == "Alpha hidden.", "and says so")
    await key("z", 6, .command)
    check(m.tool("a")?.hidden == nil && order().contains("a"), "Command-Z brings it back")

    await word("b", info)
    if case .info("b") = m.panel { check(true, "Info opens") } else { check(false, "Info opens") }
    await pause(0.5)
    check(win.window!.frame.height == 460 && abs(win.window!.frame.maxY - top) < 0.5, "at 460 points, with the top edge still")
    await key("\u{1b}", 53)
    check(m.panel == nil, "Escape closes it")

    await click(150, y("d"))
    check(m.question?.text.contains("is new") == true && m.pending["d"] == nil, "an unapproved app asks first")
    await key("\r", 36)
    check(m.question == nil && phase("d") == .stopped, "Return on the first choice cancels")
    await click(150, y("d")); await key("\t", 48); await key("\r", 36)
    check(await until { if case .failed("Stopped with code 3") = phase("d") { true } else { false } }, "Allow and start runs it, and its crash is reported")
    check(m.isApproved(m.tool("d")!), "the approval is kept")

    // A port held by another app in the list.
    try? Store.edit { $0[$0.firstIndex { $0.id == "a" }!].port = m.tool("b")!.port; $0[$0.firstIndex { $0.id == "a" }!].command = m.tool("b")!.command }
    _ = await until { m.tool("a")?.port == m.tool("b")?.port }
    check(!m.isApproved(m.tool("a")!) && m.says(Row(tool: m.tool("a"))) == "Changed", "a command changed outside the app is marked")
    await click(150, y("a")); await key("\t", 48); await key("\r", 36)
    check(await until { m.tool("a").map { m.status($0).holder?.tool == "b" } ?? false }, "a port clash is found")
    await pause(1)   // the row is still travelling
    await click(150, y("a"))
    check(m.question?.go == "Stop Beta", "and offers to stop the other app")
    await key("\t", 48); await key("\r", 36)
    check(await until(20) { phase("a") == .running && phase("b") == .stopped }, "Fix swaps them")

    // A change that lands while the approval card is open has to be asked about again.
    try? Store.edit { $0[$0.firstIndex { $0.id == "d" }!].command = "echo first; exit 4" }
    _ = await until { m.tool("d")?.command.contains("first") == true }
    m.act(.start, Row(tool: m.tool("d")))
    await pause(0.1)
    try? Store.edit { $0[$0.firstIndex { $0.id == "d" }!].command = "echo second; exit 5" }
    m.answer(true)
    await pause(0.2)
    check(m.question?.details.contains { $0.value.contains("second") } == true && m.pending["d"] == nil, "a change behind an open question is asked about again")
    m.answer(false)
    m.still = false

    // Editing.
    m.selected = "b"; await key("e", 14, .command)
    check(m.draft?.tool.id == "b", "Command-E edits")
    m.draft?.port = "70000"; m.save()
    check(m.draft?.portError == "Must be below 65536", "a bad port is explained")
    m.draft?.port = "18499"; m.draft?.tool.name = "Beta two"; await key("\r", 36)
    check(m.panel == nil && m.tool("b")?.name == "Beta two" && m.tool("b")?.port == 18499, "Return saves, and the id stays")

    m.selected = "b"; await key("\u{7f}", 51, .command)
    check(m.tool("b") == nil && m.notice?.text.hasPrefix("Beta two removed") == true, "Command-Delete removes")
    await key("z", 6, .command)
    check(m.tool("b")?.name == "Beta two" && m.isApproved(m.tool("b")!), "and Command-Z restores it")

    await key("c", 8); await key("h", 4); await key("a", 0)
    check(m.query == "cha", "typing searches, and keeps every letter")
    check(order() == ["c"], "and finds the app")
    await key("\r", 36)
    check(m.query == nil && order().first == "c", "Return starts it and closes the search")
    _ = await until { phase("c") == .running }
    await key(">", 47, [.command, .shift])
    check(await until { phase("c") == .stopped && phase("a") == .stopped && m.pending.isEmpty }, "Stop all stops them")
    check(m.notice?.text.hasPrefix("Stopped 2 apps.") == true, "and says how many")
    m.still = false; m.answerNotice()
    check(await until { phase("c") == .running && phase("a") == .running }, "Start again starts them")
    m.stopAll(); m.still = false
    _ = await until { m.pending.isEmpty && phase("c") == .stopped }

    let good = try! Data(contentsOf: Store.config)
    try! Data("[\n{oops}\n]".utf8).write(to: Store.config)
    check(await until { m.listError == "The app list has a mistake on line 2." }, "a broken list is reported")
    check(order().count == 4, "and the apps stay on screen")
    try! good.write(to: Store.config)
    check(await until { m.listError == nil }, "and clears once it is fixed")

    // A list that is taller than what covers it must not push that up under the window's buttons.
    try? Store.edit { for n in 0..<8 { var t = Tool(id: "e\(n)", name: "Extra \(n)"); t.kind = .link; t.url = "https://example.com"; $0.append(t) } }
    _ = await until { m.rows.count == 12 }
    await pause(0.5)
    m.edit(m.tool("e0")!)
    await pause(0.5)
    check(win.window!.frame.height == 44 + FormView.height(m.draft), "the window fits the form, not the list behind it")
    await click(318, win.window!.frame.height - 24)
    check(m.panel == nil, "and the form is where it looks to be")
    try? Store.edit { $0.removeAll { $0.id.hasPrefix("e") } }
    _ = await until { m.rows.count == 4 }

    // Another version of an app, in a second folder of the same Git project.
    let place = NSHomeDirectory() + "/.satsuma-test-\(getpid())", app = place + "/app", copy = place + "/copy"
    try? FileManager.default.createDirectory(atPath: app, withIntermediateDirectories: true)
    func git(_ a: String...) { _ = System.run("/usr/bin/git", ["-C", app, "-c", "user.name=t", "-c", "user.email=t@example.com"] + a) }
    git("init", "-b", "main"); git("commit", "--allow-empty", "-m", "First"); git("tag", "v1.0"); git("worktree", "add", "-b", "feature/two", copy)
    var v = stand("v", "Versions", server(base + 5), base + 5); v.dir = app
    try? Store.edit { $0.append(v) }; try? Store.approve(v)
    _ = await until { m.tool("v") != nil }
    func versions() -> [Row] { m.rows.filter { $0.parent?.id == "v" } }
    func act(_ a: Act) { m.still = false; if let r = versions().first { m.act(a, r) } }   // as if the pointer had moved
    let choice = Choice.of(v).first { $0.version.name == "feature/two" }
    check(Choice.of(v).filter { $0.kind == .folder }.count == 2 && choice?.ready == true, "both versions can be chosen")
    m.still = false; m.choose(choice!, of: v)
    check(await until { versions().first?.tool.map { m.status($0).phase == .running } == true }, "a chosen version starts")
    check(versions().map(\.label) == ["feature/two"] && versions()[0].tool?.port != base + 5 && phase("v") == .stopped, "under its app, by branch, on a port of its own")
    act(.stop)
    check(await until { versions().first?.tool.map { m.status($0).phase == .stopped && m.pending[$0.id] == nil } == true }, "it stays in the list when stopped")
    act(.main)
    check(await until { versions().first?.tool.map { m.status($0).phase == .running } == true }, "and starts again from there")
    act(.stop)
    _ = await until { versions().first?.tool.map { m.status($0).phase == .stopped && m.pending[$0.id] == nil } == true }
    act(.hide)
    check(versions().isEmpty && m.notice?.text == "feature/two hidden.", "Hide takes it off")
    m.still = false; m.answerNotice()
    check(versions().count == 1, "and Undo puts it back")
    act(.hide)

    let outside = Process(); outside.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    outside.arguments = ["python3", "-m", "http.server", "\(base + 8)", "--bind", "127.0.0.1"]; outside.currentDirectoryURL = URL(fileURLWithPath: copy)
    outside.standardOutput = FileHandle.nullDevice; outside.standardError = FileHandle.nullDevice
    try? outside.run()
    check(await until { versions().first?.stray != nil }, "a version started elsewhere appears")
    act(.stop)
    check(m.question?.go == "Stop", "stopping it asks first")
    m.answer(true)
    check(await until { versions().first?.tool.map { $0.port == base + 8 && m.pending[$0.id] == nil } == true && !outside.isRunning }, "then it stays, with the port it had")
    act(.main)
    check(await until { versions().first?.tool.map { m.status($0).ports == [base + 8] } == true }, "and can be started from here")
    act(.stop)
    _ = await until { m.pending.isEmpty && versions().first?.tool.map { m.status($0).phase == .stopped } == true }

    let again = Process(); again.executableURL = outside.executableURL; again.arguments = outside.arguments
    again.currentDirectoryURL = outside.currentDirectoryURL; again.standardOutput = FileHandle.nullDevice; again.standardError = FileHandle.nullDevice
    try? again.run()
    m.act(.hide, versions()[0])
    _ = await until { versions().first?.stray != nil }
    if let r = versions().first { m.changed[r.id] = Date().timeIntervalSince1970 + 60 }
    check(versions().first.map { m.words($0).map(\.text) } == ["Open", "Restart", "Stop", "Info"], "older code in a version from elsewhere offers Restart")
    act(.restart)
    check(m.question?.go == "Restart", "which asks first")
    m.answer(true)
    check(await until { versions().first?.tool.map { m.status($0).phase == .running && m.status($0).ports == [base + 8] } == true && !again.isRunning }, "then it runs from here on the same port")
    act(.stop)
    _ = await until { m.pending.isEmpty && versions().first?.tool.map { m.status($0).phase == .stopped } == true }

    // The usual branch and a release, neither of which has a folder yet.
    git("switch", "-c", "other")
    let kinds = Choice.of(v).filter { $0.kind != .folder }
    check(kinds.map(\.name) == ["main", "v1.0"], "the main branch and the releases can be chosen too")
    let heads = System.run("/usr/bin/git", ["-C", app, "for-each-ref"])
    for c in kinds {
        m.still = false; m.choose(c, of: v)
        func row() -> Row? { versions().first { $0.label == c.name } }
        check(await until { row()?.tool.map { m.status($0).phase == .running } == true }, "\(c.name) runs from a folder of its own")
        if let r = row() { m.still = false; m.act(.stop, r) }
        _ = await until { m.pending.isEmpty && row()?.tool.map { !m.isUp($0) } == true }
    }
    check(Version.of(app)?.branch == "other" && System.run("/usr/bin/git", ["-C", app, "for-each-ref"]) == heads, "and the project's own folder and branches are as they were")
    git("switch", "main"); git("commit", "--allow-empty", "-m", "Second"); git("switch", "other")
    check((try? Made.prepare(v, "main")).flatMap(Version.of)?.commit == System.run("/usr/bin/git", ["-C", app, "rev-parse", "main"]).trimmingCharacters(in: .newlines), "main is brought up to date when chosen again")

    // Two columns.
    for r in versions() { m.still = false; m.act(.hide, r) }
    await pause(0.6)   // the window has settled
    let w = win.window!, corner = NSPoint(x: w.frame.minX, y: w.frame.maxY)
    func still() -> Bool { abs(w.frame.minX - corner.x) < 0.5 && abs(w.frame.maxY - corner.y) < 0.5 }
    let ended = Notification(name: NSWindow.didEndLiveResizeNotification)
    func drag(_ widths: [CGFloat]) async -> (steady: Bool, step: CGFloat) {   // as macOS asks while an edge is dragged
        Model.pointer = { NSPoint(x: w.frame.maxX, y: w.frame.midY) }; defer { Model.pointer = { .zero } }
        win.windowWillStartLiveResize(ended)
        var steady = true, step: CGFloat = 0
        for x in widths {
            let was = w.frame.size, s = win.windowWillResize(w, to: NSSize(width: x, height: was.height))
            steady = steady && s.width == x; step = max(step, abs(s.height - was.height))
            w.setFrame(NSRect(x: corner.x, y: corner.y - s.height, width: s.width, height: s.height), display: true)
            await pause(0.004)
        }
        return (steady, step)
    }
    func fits() -> Bool { w.frame.width == 400 && [10, 42].contains(w.frame.height - 44 - min(m.listTall, 420)) }   // as tall as the list
    let out = await drag(Array(stride(from: 400, through: 760, by: 6)))
    check(out.steady && out.step <= 8, "the window follows the pointer from one layout to the other, with no jump in width or height")
    check(m.wide && !m.folding && w.frame.height == 480, "and has two columns at the end")
    let back = await drag(Array(stride(from: 760, through: 400, by: -6)))
    check(back.steady && back.step <= 8 && !m.wide && !m.folding && w.frame.width == 400, "it is the same on the way back")
    win.windowDidEndLiveResize(ended)
    check(await until(3) { fits() }, "and ends as tall as the list")
    _ = await drag(Array(stride(from: 400, through: 520, by: 6))); win.windowDidEndLiveResize(ended)
    check(await until(3) { fits() && !m.wide && !m.folding } && still(), "let go early, it returns to one column")
    _ = await drag(Array(stride(from: 400, through: 610, by: 6))); win.windowDidEndLiveResize(ended)
    check(await until(3) { w.frame.size == NSSize(width: 720, height: 480) && m.wide && !m.folding } && still(), "and let go later, it goes on to two")
    win.turn(false); _ = await until(3) { !m.wide }
    var stuck = 0
    for _ in 0..<5 {   // taken hold of again while it still moves
        _ = await drag(Array(stride(from: 400, through: 760, by: 24))); _ = await drag(Array(stride(from: 760, through: 400, by: -24)))
        win.windowDidEndLiveResize(ended)
        _ = await drag(Array(stride(from: 400, through: 520, by: 12))); win.windowDidEndLiveResize(ended)
        if !(await until(2) { fits() && !m.wide && !m.folding }) || !still() { stuck += 1 }
    }
    check(stuck == 0, "a drag that interrupts a movement doesn't leave it between the two")
    win.turn(true, to: NSSize(width: 900, height: 560), animated: false); win.windowDidEndLiveResize(ended); win.turn(false, animated: false)
    check(win.windowShouldZoom(w, toFrame: .zero) == false && m.wide, "the green button changes between them too")
    check(await until(3) { w.frame.size == NSSize(width: 900, height: 560) } && still(), "with the top left corner in place")
    await pause(0.6)
    check(m.selected == order().first, "something is always selected")
    func double(_ x: CGFloat, _ y: CGFloat) async { await click(x, y); await click(x, y, count: 2) }
    await click(150, y("c"))
    check(m.selected == "c" && phase("c") == .stopped && m.pending.isEmpty, "a click selects and starts nothing")
    await double(150, y("c"))
    check(await until { phase("c") == .running }, "a double click starts")
    check(m.selected == "c" && w.frame.size.width == 900, "and the page stays on that app")
    await key("", 125)
    check(m.selected == order()[1], "the arrow keys move the selection")
    try? Store.approve(m.tool("d")!); _ = await until { m.isApproved(m.tool("d")!) }
    m.select("d"); m.start(m.tool("d")!)
    check(await until { m.pending.isEmpty && m.isFailed(m.tool("d")!) }, "an app crashes")
    check(await until(3) { m.showsOutput }, "and its page turns to the output")

    m.select("v"); _ = await until { !m.notes.isEmpty && m.entries(m.tool("v")!, few: true).count == 4 }
    await pause(0.6)
    func list() -> [Entry] { m.entries(m.tool("v")!, few: true) }
    func at(_ name: String) -> CGFloat {   // the middle of a version's line on the page
        var y: CGFloat = 44
        for (i, e) in list().enumerated() {
            let open = e.id == m.openID, tall: CGFloat = open ? (i > 0 ? 122 : 114) : 28
            if i > 0, i == list().filter(\.up).count { y += 9 }
            if e.name == name { return y + (open ? 20 : 14) }
            y += tall + (i == list().filter(\.up).count - 1 ? 8 : 0)
        }
        return y
    }
    check(!m.showsOutput && list().prefix(2).map(\.name) == ["main", "v1.0"] && Set(list().map(\.name)) == ["main", "v1.0", "other", "feature/two"], "a page lists the versions, main and the latest release first")
    await click(420, at("v1.0"))
    check(m.openRoot != nil && m.openID == Made.folder("v", "v1.0") && m.selected == "v" && m.pending.isEmpty, "a click opens a version in its place and starts nothing")
    check(await until(3) { m.detail[m.openID ?? ""]?.behind == 1 && m.detail[m.openID ?? ""]?.usual == "main" }, "how far it is from main is counted, with no folder needed")
    await pause(0.4)
    await double(420, at("feature/two"))
    check(await until { versions().first { $0.label == "feature/two" }?.tool.map { m.status($0).phase == .running } == true }, "a double click starts the version it began on, though the page moved")
    check(m.openRoot == nil && m.rowOf(m.selected)?.label == "feature/two" && list().first?.name == "feature/two", "it moves above the line and stays open")
    await pause(0.5)
    await click(420, at("v1.0")); await pause(0.5)
    m.hold(); await click(866, at("v1.0"), moved: false); await pause(0.3)
    check(m.openRoot == Made.folder("v", "v1.0") && m.pending.isEmpty && !versions().contains { $0.label == "v1.0" }, "a stray second click on Start does nothing")
    await key("\r", 36)
    check(await until { versions().first { $0.label == "v1.0" }?.tool.map { m.status($0).phase == .running } == true } && m.openID == Made.folder("v", "v1.0"), "Return starts the open version")
    for name in ["v1.0", "feature/two"] {
        if let r = versions().first(where: { $0.label == name }) { m.still = false; m.act(.stop, r) }
        _ = await until { m.pending.isEmpty && !list().contains { $0.name == name && $0.up } }
        check(m.rowOf(m.selected)?.label == name, "the page stays on \(name) when it stops")
    }
    if let r = versions().first(where: { $0.label == "feature/two" }) { m.still = false; m.act(.hide, r) }
    check(m.selected == "v", "and goes back to the app when a version is hidden")

    // A copy that the weekly cleanup removes.
    let old = Made.folder("v", "v1.0"), later = Date().addingTimeInterval(8 * 86_400)
    func gone() -> Row? { m.rows.first { $0.label == "v1.0" && m.isCleaned($0.tool) } }
    check(await Task.detached { Made.clean(now: later) }.value.contains(old), "a copy unused for a week is cleaned up")
    check(await until { m.cleanedCount == 1 } && gone() == nil && !m.menuRows.contains { $0.label == "v1.0" }, "its version leaves the list and is counted at the foot")
    m.still = false; m.toggleCleaned()
    check(gone().map(m.says) == "Cleaned up" && gone()?.parent?.id == "v" && !m.showHidden, "Show brings it back under its app, without the hidden ones")
    check(gone().map { m.words($0).map(\.text) } == ["Start", "Remove"] && gone().map { m.menu($0).map(\.title) } == ["Start", "", "Remove"], "it can be started or removed")
    if let r = gone() { m.select(r.id) }
    check(m.openID == old && list().filter { $0.name == "v1.0" }.count == 1, "its page is that version's, listed once")
    if let r = gone() { m.still = false; m.act(.forget, r) }
    check(gone() == nil && m.cleanedCount == 0 && m.selected == "v", "Remove takes it off the list")
    m.still = false; m.answerNotice()
    check(gone() != nil, "and Undo puts it back")
    if let r = gone() {   // started so soon that the last scan still has its folder
        m.scan.versions[r.id] = Version(project: "", root: old, commit: "1", label: "v1.0")
        m.still = false; m.act(.main, r)
    }
    check(await until { versions().first { $0.label == "v1.0" }?.tool.map { m.status($0).phase == .running } == true } && m.cleanedCount == 0, "Start makes the copy again and runs it")
    if let r = versions().first(where: { $0.label == "v1.0" }) { m.still = false; m.act(.stop, r) }
    _ = await until { m.pending.isEmpty && !list().contains { $0.name == "v1.0" && $0.up } }
    _ = await Task.detached { Made.clean(now: later) }.value; _ = await until { m.cleanedCount == 1 }
    m.still = false; if !m.showCleaned { m.toggleCleaned() }
    if let r = gone() { m.select(r.id) }
    await key("\u{7f}", 51, .command)
    check(m.cleanedCount == 0 && !versions().contains { $0.label == "v1.0" } && FileManager.default.fileExists(atPath: m.tool("v")!.path), "Command-Delete removes it too, and the project is untouched")
    m.select("v")

    await key("e", 14, .command)
    check(m.draft?.tool.id == "v" && w.frame.width == 900, "Edit opens beside the list")
    await click(810, 66)
    check(m.panel == nil && m.selected == "v", "and Cancel returns to the same app")
    m.search("cha")
    check(m.selected == "c", "a search shows what it found")
    m.closeSearch()
    m.showInfo(m.rows.first { $0.id == "a" }!)
    check(m.panel == nil && m.selected == "a", "Info from a menu selects the app")
    m.edit(m.tool("a")!); win.turn(false); await pause(0.6)
    check(!m.wide && m.panel != nil && w.frame.width == 400 && w.frame.height == 44 + FormView.height(m.draft) && still(), "one column again, with an unfinished form kept")
    m.closePanel(); await pause(0.5)
    check(m.selected == nil && [10, 42].contains(w.frame.height - 44 - min(m.listTall, 420)), "and as tall as the list")
    m.stopAll(); _ = await until { m.pending.isEmpty && phase("c") == .stopped }

    try? FileManager.default.removeItem(atPath: place)

    // Menus are made once, when they open. The test looks at them instead of showing them.
    var shown: NSMenu?
    MenuSpot.open = { menu, _, _ in shown = menu }
    func press(_ x: CGFloat, _ y: CGFloat, _ down: NSEvent.EventType) async {
        let w = win.window!, p = NSPoint(x: x, y: w.frame.height - y)
        shown = nil
        for t in [down, down == .leftMouseDown ? .leftMouseUp : .rightMouseUp] {
            NSApp.postEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
            await pause(0.04)
        }
        await pause(0.2)
    }
    let c = m.rows.first { $0.id == "c" }!
    await press(150, y("c"), .rightMouseDown)
    check(shown?.items.map(\.title) == ["Start", "Stop", "Restart", "", "Info", "Copy address", "Show folder", "", "Edit", "Hide", "Remove"]
          && shown?.items[1].isEnabled == false && !m.isUp(m.tool("c")!), "a right-click opens the menu and starts nothing")
    shown?.performActionForItem(at: 4)
    await pause(0.5)
    check({ if case .info("c") = m.panel { true } else { false } }(), "and its items work")
    await press(75, 44 + InfoView.height(c, m) - 24, .leftMouseDown)
    check(shown?.items.map(\.title) == ["Copy address", "Show folder", "", "Edit", "Hide", "Remove"], "More opens its menu")
    m.closePanel()
    m.choices["c"] = [Choice(version: Version(project: "p", root: "/r/main", branch: "main", commit: "1"), touched: 0, ready: true, kind: .usual, ref: "main"),
                      Choice(version: Version(project: "p", root: "/r/v1", commit: "1", label: "v1"), touched: 0, ready: true, kind: .release, ref: "v1"),
                      Choice(version: Version(project: "p", root: "/r/x", branch: "x", commit: "1"), touched: 0, ready: false)]
    let list = MenuLine.menu(m.versionMenu(m.tool("c")!))
    check(list.items.map(\.title) == ["main", "Releases", "", "Not set up"] && list.items[1].submenu?.items.map(\.title) == ["v1"]
          && list.items[3].submenu?.items.first?.isEnabled == false, "Versions keeps releases and those not set up in menus of their own")

    // A crash while nothing is open to see it, and how often Satsuma looks then.
    m.watched = { false }
    try? Store.approve(m.tool("d")!); _ = await until { m.isApproved(m.tool("d")!) }
    m.start(m.tool("d")!)
    check(await until(25) { m.trouble == ["Delta"] }, "a crash that nobody saw is marked")
    let looks = m.looks
    await pause(6)
    check(m.looks - looks <= 1, "it looks less often while nothing can be seen")
    m.watched = { true }
    check(await until(5) { m.trouble.isEmpty }, "the mark goes once someone looks")

    // After a restart of the Mac.
    for id in ["a", "b", "c"] { if let t = m.tool(id), m.isUp(t) { m.askStop(Row(tool: t)); _ = await until { !m.isUp(t) && m.pending.isEmpty } } }
    Store.save(Session(boot: "an earlier one", up: [.init(id: "a"), .init(id: "c"), .init(id: "gone")]))
    m.readSession(); m.refresh()
    check(await until { m.offer.map(\.id) == ["a", "c"] }, "what was running before a restart is offered")
    check(!m.isUp(m.tool("a")!) && Store.session()?.boot == "an earlier one", "nothing starts by itself, and the offer keeps")
    m.still = false; m.startOffered()
    check(await until { phase("a") == .running && phase("c") == .running }, "Start again starts it")
    check(await until { Store.session().map { $0.boot == System.bootID && $0.up.map(\.id) == ["a", "c"] } == true }, "and it is noted for the next restart")

    // Code that changed after the app started.
    m.changed["a"] = Date().timeIntervalSince1970 + 60
    let a = m.rows.first { $0.id == "a" }!
    check(m.words(a).map(\.text).contains("Restart"), "a row with older code offers Restart")
    let first = m.started(a)
    m.still = false; m.act(.restart, a)
    check(await until { phase("a") == .running && m.pending.isEmpty && m.started(m.rows.first { $0.id == "a" }!) != first }, "and it restarts the app")
    for id in ["a", "c"] { m.askStop(Row(tool: m.tool(id)!)); _ = await until { !m.isUp(m.tool(id)!) && m.pending.isEmpty } }

    var odd = Tool(id: "x", name: "A & B"); odd.dir = "/tmp/a b&c"
    let link = Model.claudeLink(odd, code: 3)?.absoluteString ?? ""
    let parts = URLComponents(string: link)?.queryItems ?? []
    check(link.hasPrefix("claude://code/new?") && parts.count == 2 && parts[0].value?.contains("A & B stopped with exit code 3") == true
          && parts[1].value == "/tmp/a b&c", "the Claude link carries the request and the folder intact")
    print(failures == 0 ? "All passed" : "\(failures) failed")
    exit(failures == 0 ? 0 : 1)
}

setvbuf(stdout, nil, _IONBF, 0)
let folder = CommandLine.arguments[1]
let base = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2]) ?? 18480 : 18480
Store.prepare()
func server(_ port: Int) -> String { "python3 -u -m http.server \(port) --bind 127.0.0.1" }
func stand(_ id: String, _ name: String, _ command: String, _ port: Int?) -> Tool {
    var t = Tool(id: id, name: name); t.dir = folder; t.command = command; t.port = port; t.openWhenReady = false; return t
}
let stands = [stand("a", "Alpha", server(base + 1), base + 1), stand("b", "Beta", server(base + 2), base + 2),
              stand("c", "Charlie", server(base + 3), base + 3), stand("d", "Delta", "echo no; sleep 0.5; exit 3", nil)]
try Store.edit { $0 = stands }
for (n, t) in stands.enumerated() { if t.id != "d" { try Store.approve(t) }; Store.touch(t.id, Date().timeIntervalSince1970 - 100 - Double(n)) }
let app = NSApplication.shared
// Not allowed to come to the front, so whoever is at the Mac keeps the keyboard. The clicks below would otherwise activate it.
app.setActivationPolicy(CommandLine.arguments.contains("--show") ? .accessory : .prohibited)
NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
    if !CommandLine.arguments.contains("--show") { print("FAIL  the test came to the front"); exit(1) }   // stop at once
}
MainActor.assumeIsolated {
    let m = Model()
    Model.pointer = { .zero }
    Engine.within = NSHomeDirectory() + "/.satsuma-test-"
    MainWindow.unseen = !CommandLine.arguments.contains("--show")   // so that it never gets in the way of whoever is at the Mac
    MainWindow.shared.open(m)
    Task { await run(m, folder) }
}
app.run()
