import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// One line of the list: an app, or a server that was left running outside the list.
struct Row: Identifiable, Equatable {
    var tool: Tool?
    var stray: Outside?
    var parent: Tool?    // the app that this is another version of
    var branch: String?
    var id: String { tool?.id ?? "pid-\(stray?.pid ?? 0)" }
    var name: String { tool?.name ?? parent?.name ?? stray.map { ($0.dir as NSString).lastPathComponent } ?? "" }
    var dir: String { tool?.path ?? stray?.dir ?? "" }
    var isVersion: Bool { parent != nil }
    /// What the row itself says: another version goes by its branch, under the app's own row.
    var label: String { isVersion ? branch ?? stray?.version?.name ?? name : name }
}

/// Where a row sits, and how it travels when that changes.
struct Place: Equatable { var y: CGFloat; var height: CGFloat; var move: Animation? }

/// Row heights. Versions sit close together under their app, with a little room after the last one.
struct Rhythm {
    var app: CGFloat, version: CGFloat, gap: CGFloat = 6
    static let window = Rhythm(app: 40, version: 28), menu = Rhythm(app: 34, version: 30)

    func lay(_ rows: [Row]) -> (tops: [CGFloat], total: CGFloat) {
        var y: CGFloat = 0, tops: [CGFloat] = []
        for (n, r) in rows.enumerated() {
            tops.append(y)
            y += r.isVersion ? version : app
            if r.isVersion, n + 1 == rows.count || !rows[n + 1].isVersion { y += gap }
        }
        return (tops, y)
    }
}

enum Act: String { case main, start, stop, restart, info, hide, unhide, forget }
struct Word: Equatable { var text: String; var act: Act }

struct Notice { var text: String; var action: String?; var inMenuBar = false; var run: () -> Void = {} }

struct Question {
    var row: String, inMenuBar: Bool, text: String
    var details: [(label: String, value: String)] = []
    var cancel = "Cancel", go: String, calm = false
    var run: () -> Void
}

struct Draft {
    var tool: Tool, isNew: Bool, port: String, portError: String? = nil, found: [Suggestion] = []
    var icon: AppIcon?
    var valid: Bool {
        !tool.name.trimmingCharacters(in: .whitespaces).isEmpty
            && (tool.kind == .link ? tool.url?.isEmpty == false : tool.dir != "~" && !tool.command.trimmingCharacters(in: .whitespaces).isEmpty)
    }
}

enum Panel { case info(String), form }

@MainActor
final class Model: ObservableObject {
    @Published var tools: [Tool] = []
    @Published var copies: [Tool] = []                 // other versions that have been run from here
    @Published var choices: [String: [Choice]] = [:]   // by app: every version there is
    @Published var memory: [String: Memory] = [:]
    var all: [Tool] { tools + copies }
    @Published var scan = Scan()
    @Published var listError: String?
    @Published var notice: Notice?
    @Published var pending: [String: String] = [:]     // what each busy row says
    @Published var flash: [String: String] = [:]
    @Published var opened: [String: Date] = [:]        // scripts run since Satsuma opened
    @Published var rows: [Row] = []
    @Published var places: [String: Place] = [:]
    @Published var lifted: String?
    @Published var raised: String?
    @Published var showHidden = false
    @Published var cleaned: [Tool] = []               // versions whose copy the weekly cleanup removed
    @Published var showCleaned = false
    private var cleanedRoots: [String: String] = [:]   // where each of them was
    @Published var query: String?
    @Published var selected: String?
    @Published var wide = false           // two columns: the list, and a page about what is selected
    @Published var folding = false                     // the window is between its two layouts, on its way from one to the other
    @Published var openRoot: String?                   // the open version, when it is one that has no row of its own
    @Published var showsOutput = false                 // the page's lower half
    @Published var notes: [String: Note] = [:]         // by commit
    @Published var openTop: CGFloat = 44               // where the open version starts, for questions about it
    var seat: (app: String, root: String?) = ("", nil) // what the page is about, for when its row changes
    var matched: String?, failedPage: String?
    var clicked: (() -> Void)?
    @Published var panel: Panel?
    @Published var draft: Draft?
    @Published var question: Question?
    @Published var questionGo = false                  // which button the keyboard is on
    @Published var still = false                       // true until the pointer moves after an action
    @Published var toTop = 0                           // bumped when the list should follow a row up
    @Published var moveTime = 0.32

    @Published var icons: [String: AppIcon] = [:]     // by app
    @Published var changed: [String: Double] = [:]    // by row: when the code it runs last changed
    @Published var listTall: CGFloat = 0
    private var ageChecked = Date.distantPast
    @Published var detail: [String: VersionDetail] = [:]   // by folder, filled in while Info is open
    private var iconKeys: [String: String] = [:]

    private let engine = Engine()
    private var openWhenUp: Set<String> = []
    private var listDate: Date?
    private var scanning = false, epoch = 0
    private var rest = NSPoint.zero, held = Date.distantPast
    private var timer: Timer?
    private var lastClean: Date?   // when unused copies were last looked for
    private var looked = Date.distantPast
    private(set) var looks = 0
    /// Whether the window or the menu bar panel can be seen. The icon itself is a window too, but a low one.
    var watched: () -> Bool = {
        MainWindow.unseen || NSApp.windows.contains { $0.isVisible && $0.occlusionState.contains(.visible) && $0.frame.height > 60 }
    }
    @Published var trouble: [String] = []              // apps that failed since anyone last looked, for the menu bar icon
    private var known: Set<String> = []                // failures that have been seen
    @Published var offer: [Session.Up] = []            // what was running before the Mac restarted
    private var session: Session?, shuttingDown = Date.distantPast
    private var noticeCount = 0
    var freshSearch = false   // the search was opened by typing, so its first letter must not stay selected

    init(live: Bool = true) {
        Store.adoptExisting()
        reload()
        arrange()
        guard live else { return }
        Task.detached { _ = System.shellEnvironment }   // takes about a second, so do it before the first start
        readSession()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        timer?.tolerance = 0.3
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in if let self, self.watched() { self.refresh() } }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.shuttingDown = Date() }
        }
    }

    // MARK: Reading state

    func status(_ t: Tool) -> Status { scan.status[t.id] ?? Status() }
    func tool(_ id: String) -> Tool? { tools.first { $0.id == id } ?? copies.first { $0.id == id } }
    func isUp(_ t: Tool) -> Bool { pending[t.id].map { $0 != "Stopping" && $0 != "Still stopping" } ?? status(t).isUp }
    func isFailed(_ t: Tool) -> Bool { if pending[t.id] == nil, case .failed = status(t).phase { return true }; return false }
    func isOutside(_ t: Tool) -> Bool { if case .outside = status(t).phase { return true }; return false }
    /// Another version runs the command that was approved for its app.
    func isApproved(_ t: Tool) -> Bool { Store.isApproved(t.copyOf.flatMap(tool) ?? t, memory) }
    /// Whether any other version of an app is running.
    func hasVersions(_ t: Tool) -> Bool { scan.outside.contains { $0.parent == t.id } || copies.contains { $0.copyOf == t.id && isUp($0) } }
    /// A hidden app still shows while any version of it is running.
    func isTucked(_ t: Tool) -> Bool { t.hidden == true && !isUp(t) && pending[t.id] == nil && !hasVersions(t) }
    var hiddenCount: Int { tools.filter(isTucked).count }
    func isCleaned(_ t: Tool?) -> Bool { t.map { t in cleaned.contains { $0.id == t.id } } ?? false }
    /// The folder that a cleaned up version had, and will have again.
    func cleanedRoot(_ r: Row) -> String? { r.tool.flatMap { isCleaned($0) ? cleanedRoots[$0.id] : nil } }
    /// Those of a hidden app count only while hidden apps are shown.
    var cleanedCount: Int { cleaned.filter { c in showHidden || c.copyOf.flatMap(tool).map { !isTucked($0) } == true }.count }
    /// Everything the menu bar panel shows as running, other versions included.
    var runningCount: Int { all.filter { status($0).isUp }.count + scan.outside.count }
    var closeMenu: () -> Void = {}   // set by the menu bar panel

    private func rank(_ r: Row) -> Int {
        guard let t = r.tool else { return 3 }
        if isTucked(t) { return 4 }
        return isUp(t) ? 0 : isFailed(t) ? 1 : 2
    }

    /// Running first, then failed, stopped, left on and hidden, each with the most recently used first.
    /// An app's other running versions follow it, and count as the app running.
    var ordered: [Row] {
        var versions: [String: [Row]] = [:], all = tools.map { Row(tool: $0) }
        for o in scan.outside {
            if let t = o.parent.flatMap(tool) { versions[t.id, default: []].append(Row(stray: o, parent: t)) } else { all.append(Row(stray: o)) }
        }
        for c in copies where !scan.outside.contains(where: { $0.version?.root == scan.versions[c.id]?.root && $0.version != nil }) {
            guard let t = c.copyOf.flatMap(tool) else { continue }
            versions[t.id, default: []].append(Row(tool: c, parent: t, branch: scan.versions[c.id]?.name ?? (c.path as NSString).lastPathComponent))
        }
        for c in cleaned {
            guard let t = c.copyOf.flatMap(tool), let root = cleanedRoots[c.id] else { continue }
            versions[t.id, default: []].append(Row(tool: c, parent: t, branch: Made.label(root)))
        }
        let ranks = Dictionary(uniqueKeysWithValues: all.map { r in (r.id, r.tool.map(hasVersions) == true ? 0 : rank(r)) })
        return all.enumerated().sorted { a, b in
            let (x, y) = (ranks[a.element.id]!, ranks[b.element.id]!)
            if x != y { return x < y }
            let (u, v) = (memory[a.element.id]?.used ?? 0, memory[b.element.id]?.used ?? 0)
            return u != v ? u > v : a.offset < b.offset
        }.flatMap { [$0.element] + (versions[$0.element.id] ?? []).sorted { a, b in
            let (x, y) = (isCleaned(a.tool), isCleaned(b.tool))   // cleaned up ones come last
            return x != y ? y : a.label.localizedStandardCompare(b.label) == .orderedAscending
        } }
    }
    /// A hidden app's other versions are hidden with it.
    private func shows(_ r: Row) -> Bool { !isCleaned(r.tool) && (r.parent ?? r.tool).map { !isTucked($0) } ?? true }
    var menuRows: [Row] { ordered.filter(shows) }

    /// None for a cleaned up version, even while the last look at what is running still remembers its folder.
    func version(_ r: Row) -> Version? { r.stray?.version ?? r.tool.flatMap { isCleaned($0) ? nil : scan.versions[$0.id] } }

    /// The branch an app is on, when that says something: it isn't the usual one, or other versions are running too.
    func branch(_ r: Row) -> String? {
        guard !r.isVersion, let v = version(r), let t = r.tool, !v.isMain || ordered.contains(where: { $0.parent?.id == t.id && !isCleaned($0.tool) }) else { return nil }
        return v.name
    }

    func started(_ r: Row) -> Double? { r.stray?.started ?? r.tool.flatMap { isUp($0) ? status($0).since?.timeIntervalSince1970 : nil } }

    /// Whether the code has changed since this copy started, so that what is running is out of date.
    func isOlder(_ r: Row) -> Bool {
        guard let began = started(r), let changed = changed[r.id] else { return false }
        return began < changed - 1
    }

    /// Looks at file dates for whatever is running, a few times a minute.
    private func checkAges() {
        guard Date().timeIntervalSince(ageChecked) > 15 else { return }
        ageChecked = Date()
        let running = ordered.filter { started($0) != nil }.compactMap { r in
            version(r).map { (r.id, $0.root, r.stray?.command ?? r.tool?.command ?? "") }
        }
        Task {
            let new = await Task.detached {
                running.reduce(into: [String: Double]()) { all, r in all[r.0] = CodeAge.changed(r.1, command: r.2) }
            }.value
            if changed != new { changed = new }
        }
        guard watched() || choices.isEmpty else { return }
        let tools = tools
        Task {
            let new = await Task.detached { tools.reduce(into: [String: [Choice]]()) { $0[$1.id] = Choice.of($1) } }.value
            if choices != new { choices = new }
        }
    }

    /// Reads the versions at once, for drawings.
    func checkChoices() { for t in tools { choices[t.id] = Choice.of(t) } }

    func readDetail(_ r: Row) async {
        guard let root = version(r)?.root else { return }
        let new = await Task.detached { VersionDetail.of(root) }.value
        if detail[root] != new { detail[root] = new }
    }

    /// Icons are looked for once for each app, and again when its folder or its choice of icon changes.
    private func findIcons() {
        for t in tools {
            let key = "\(t.path)\n\(t.icon ?? "")\n\(t.kind.rawValue)"
            guard iconKeys[t.id] != key else { continue }
            iconKeys[t.id] = key
            Task {
                let found = await Task.detached { IconFile.of(t).flatMap(AppIcon.read) }.value
                if iconKeys[t.id] == key, icons[t.id] != found { icons[t.id] = found }
            }
        }
    }

    func says(_ r: Row) -> String {
        if let f = flash[r.id] ?? pending[r.id] { return f }
        let older = isOlder(r) ? ", older code" : ""
        guard let t = r.tool else { return (r.stray?.ports.first.map(String.init) ?? "Running") + older }
        if isCleaned(t) { return "Cleaned up" }
        if isTucked(t) { return "Hidden" }
        let s = status(t), port = s.ports.first { $0 == t.port } ?? s.ports.first
        switch s.phase {
        case .starting: return "Starting"
        case .stopping: return "Stopping"
        case .outside, .running: return (port.map(String.init) ?? "Running") + older
        case .failed(let why): return why
        case .stopped:
            if !isApproved(t) { return memory[t.id]?.approved == nil ? "New" : "Changed" }
            return opened[t.id].map { "Opened \(clock($0.timeIntervalSince1970))" } ?? ""
        }
    }

    func words(_ r: Row) -> [Word] {
        let info = Word(text: "Info", act: .info), stop = Word(text: "Stop", act: .stop)
        let again = isOlder(r) ? [Word(text: "Restart", act: .restart)] : []
        guard let t = r.tool else { return pending[r.id] == nil ? [Word(text: "Open", act: .main)] + (r.isVersion ? again : []) + [stop, info] : [info] }
        if isCleaned(t) { return [Word(text: "Start", act: .main), Word(text: "Remove", act: .forget)] }
        if pending[t.id] == nil, status(t).phase == .starting { return [stop, info] }
        if pending[t.id] != nil { return [info] }
        let go = Word(text: t.kind == .script ? "Run" : t.kind == .link ? "Open" : "Start", act: .main)
        if isTucked(t) { return [go, Word(text: "Unhide", act: .unhide), info] }
        if isUp(t) { return (canOpen(t) ? [Word(text: "Open", act: .main)] : []) + again + [stop, info] }
        if isFailed(t) { return status(t).holder != nil ? [Word(text: "Fix", act: .main), info] : [info, Word(text: "Try again", act: .start)] }
        return [isApproved(t) ? go : Word(text: "Review", act: .main)] + (hasVersions(t) ? [] : [Word(text: "Hide", act: .hide)]) + [info]
    }

    func canOpen(_ t: Tool) -> Bool { address(t, status(t)) != nil && !(t.kind == .server && status(t).ports.isEmpty) }

    /// What Return does to a search result.
    func verb(_ r: Row) -> String {
        guard let t = r.tool else { return "open" }
        if isUp(t) { return "open" }
        if isFailed(t), !isTucked(t) { return status(t).holder != nil ? "fix" : "see why" }
        return !isApproved(t) ? "review" : t.kind == .script ? "run" : t.kind == .link ? "open" : "start"
    }

    func clock(_ time: Double?) -> String {
        guard let time else { return "" }
        let d = Date(timeIntervalSince1970: time)
        return Calendar.current.isDateInToday(d) ? d.formatted(date: .omitted, time: .shortened).lowercased()
            : d.formatted(.dateTime.month(.abbreviated).day())
    }

    /// "today 2:09 am", "yesterday 3:57 pm" or "20 Dec, 3:57 pm", as it reads inside a sentence.
    func moment(_ time: Double) -> String {
        let d = Date(timeIntervalSince1970: time), at = d.formatted(date: .omitted, time: .shortened).lowercased()
        if Calendar.current.isDateInToday(d) { return "today \(at)" }
        if Calendar.current.isDateInYesterday(d) { return "yesterday \(at)" }
        return "\(d.formatted(.dateTime.day().month(.abbreviated))), \(at)"
    }

    // MARK: Order and movement

    static func curve(_ seconds: Double) -> Animation { .timingCurve(0.3, 0, 0.1, 1, duration: seconds) }

    /// Puts every row where it belongs. `mover` is lifted and floats there while its neighbours close up.
    func arrange(_ mover: String? = nil, animated: Bool = true) {
        let mover = mover.flatMap { tool($0)?.copyOf ?? $0 }   // a version moves with its app
        var next = ordered
        if let q = query, !q.isEmpty {
            // A version that matches brings its app along, so it is clear what it is a version of.
            let hits = next.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.label.localizedCaseInsensitiveContains(q) }
            let apps = Set(hits.compactMap { $0.parent?.id })
            next = next.filter { r in hits.contains { $0.id == r.id } || apps.contains(r.id) }
        } else {
            next = next.filter { r in isCleaned(r.tool) ? showCleaned && (showHidden || r.parent.map(isTucked) != true) : showHidden || shows(r) }
        }

        let laid = Rhythm.window.lay(next), unit = Rhythm.window.app
        let index = Dictionary(uniqueKeysWithValues: zip(next.map(\.id), laid.tops))
        let kin = Set(next.filter { $0.parent?.id == mover && mover != nil }.map(\.id))   // moves along with its app
        let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || !animated
        let old = places
        let from = mover.flatMap { old[$0]?.y }, to = mover.flatMap { index[$0] }
        // Only one row floats at a time; if another is in the air, this one slides with the rest.
        let far = calm || lifted != nil || !kin.isEmpty ? 0 : abs((to ?? 0) - (from ?? to ?? 0)) / unit
        let time = min(0.52, 0.32 + 0.03 * far)

        if animated, next.contains(where: { r in old[r.id].map { $0.y != index[r.id] } ?? false }) { hold() }
        var fresh: [String: Place] = [:]
        for r in next {
            let y = index[r.id]!, h = r.isVersion ? Rhythm.window.version : unit
            guard let was = old[r.id]?.y, !calm else { fresh[r.id] = Place(y: y, height: h); continue }
            if r.id == mover, far > 0 { fresh[r.id] = Place(y: y, height: h, move: Model.curve(time).delay(0.12)) }
            else {
                let near = from.map { abs($0 - was) / unit } ?? 0
                fresh[r.id] = Place(y: y, height: h, move: Model.curve(0.32).delay(far > 0 ? 0.06 + 0.02 * near : 0))
            }
        }
        if let to, animated, from == nil || to < from! { moveTime = calm ? 0 : time; if to < unit { toTop += 1 } }
        if far > 0, let mover {
            raised = mover
            lifted = mover
            Task {
                try? await Task.sleep(for: .seconds(0.12 + time))
                lifted = nil
                try? await Task.sleep(for: .seconds(0.16))
                if lifted == nil { raised = nil }
            }
        }
        if rows != next { rows = next }
        if places != fresh { places = fresh }
        if listTall != laid.total { listTall = laid.total }
        if wide { settle() }
    }

    /// The result that Return acts on: the first row that matches by its own words.
    var firstMatch: Row? {
        guard let q = query, !q.isEmpty else { return nil }
        return rows.first { $0.label.localizedCaseInsensitiveContains(q) } ?? rows.first
    }

    static var pointer: () -> NSPoint = { NSEvent.mouseLocation }   // the tests have one of their own
    /// After an action, whatever slid or changed under the pointer ignores it until it moves a little.
    func hold() { rest = Model.pointer(); held = Date(); still = true }
    func pointerMoved() {
        let p = Model.pointer()
        if still, hypot(p.x - rest.x, p.y - rest.y) >= 4 { still = false }
    }
    /// Only mouse clicks wait, and only for a moment; the keyboard and VoiceOver don't.
    private var blocked: Bool {
        guard let e = NSApp.currentEvent, [.leftMouseDown, .leftMouseUp].contains(e.type) else { return false }
        pointerMoved()
        return still && Date().timeIntervalSince(held) < 2.5
    }

    // MARK: Refreshing

    /// Every two seconds while something of Satsuma's can be seen, and every ten while nothing is.
    private func tick() {
        if lastClean.map({ Date().timeIntervalSince($0) > 3600 }) ?? true {
            lastClean = Date()
            Task.detached(priority: .background) { Made.clean() }
        }
        if watched() || !pending.isEmpty || Date().timeIntervalSince(looked) > 9.5 { refresh() }
    }

    // MARK: After a restart

    func readSession() {
        session = Store.session()
        if let s = session, s.boot != System.bootID { offer = s.up }
    }

    /// Notes what is running. Nothing is noted while an offer waits, or while the Mac shuts down and takes the apps with it.
    private func noteSession() {
        if !offer.isEmpty {
            let left = offer.filter { u in
                guard let t = tool(u.id), isApproved(t) else { return false }
                guard let root = u.root else { return !isUp(t) }
                return FileManager.default.fileExists(atPath: root) && !ordered.contains { version($0)?.root == root && started($0) != nil }
            }
            if left != offer { offer = left }
        }
        guard offer.isEmpty, Date().timeIntervalSince(shuttingDown) > 120 else { return }
        let up = all.filter { status($0).isUp }.map { Session.Up(id: $0.id) }
            + scan.outside.compactMap { o in o.parent.flatMap { id in o.version.map { Session.Up(id: id, root: $0.root, port: o.ports.first) } } }
        let now = Session(boot: System.bootID, up: up)
        if now != session { session = now; Store.save(now) }
    }

    /// Starts what was running before the restart, without opening a page for each.
    func startOffered() {
        guard !blocked else { return }
        let list = offer
        offer = []
        for u in list {
            var id = u.id
            if let root = u.root {
                do { id = try Store.keep(u.id, root: root, port: u.port); reload() } catch { tell(error.localizedDescription, inMenuBar: true); continue }
            }
            if let t = tool(id), !isUp(t) { start(t, lift: false, open: false) }
        }
    }
    func dismissOffer() { if !blocked { hold(); offer = []; noteSession() } }

    /// Failures are news until someone has had the window or the panel in view.
    private func noteTrouble() {
        let failed = all.filter { pending[$0.id] == nil && isFailed($0) && !isTucked($0) }
        known.formIntersection(failed.map(\.id))
        if watched() { known.formUnion(failed.map(\.id)) }
        let new = failed.filter { !known.contains($0.id) }.map(\.name)
        if trouble != new { trouble = new }
    }

    private func reload() {
        let date = (try? FileManager.default.attributesOfItem(atPath: Store.config.path))?[.modificationDate] as? Date
        let m = Store.memory()
        if m != memory { memory = m }
        defer {
            let c = Store.copies(tools, memory), gone = Store.cleaned(tools, memory)
            if c != copies { copies = c }
            cleanedRoots = Dictionary(gone.map { ($0.tool.id, $0.root) }) { $1 }
            if gone.map(\.tool) != cleaned { cleaned = gone.map(\.tool) }
            if cleaned.isEmpty, showCleaned { showCleaned = false }
        }
        guard date != listDate || (date == nil && !tools.isEmpty) else { return }
        listDate = date
        do { tools = try Store.load(); listError = nil; findIcons() } catch { listError = error.localizedDescription }
        if case .info(let id) = panel, tool(id) == nil, !id.hasPrefix("pid-") { panel = nil }
    }

    /// Reads the list and the processes again, and moves whatever changed.
    private func take(_ new: Scan) {
        let before = Dictionary(uniqueKeysWithValues: all.map { ($0.id, isUp($0)) })
        reload()
        if scan != new { scan = new }
        let changed = all.filter { before[$0.id].map { [now = isUp($0)] in $0 != now } ?? false }
        arrange(changed.count == 1 ? changed[0].id : nil)
        for id in openWhenUp {
            guard let t = tool(id) else { openWhenUp.remove(id); continue }
            switch status(t).phase {
            case .running where !status(t).ports.isEmpty:
                // Some apps start a second server first, so wait a while for the port that has the page.
                let late = status(t).since.map { Date().timeIntervalSince($0) > 20 } ?? true
                if late || t.port.map(status(t).ports.contains) ?? true { openWhenUp.remove(id); launch(t) }
            case .failed, .stopped: if pending[id] == nil { openWhenUp.remove(id) }
            default: break
            }
        }
        checkAges()
        noteSession()
        noteTrouble()
        if scan.status.values.contains(where: { $0.phase == .starting && $0.since.map { Date().timeIntervalSince($0) < 60 } ?? true }) {
            Task { try? await Task.sleep(for: .seconds(0.5)); refresh() }
        }
    }

    func refresh() {
        guard !scanning else { return }
        scanning = true
        looked = Date(); looks += 1
        let began = epoch, engine = engine, before = all
        reload()
        let tools = all
        if tools != before { arrange() }
        Task {
            let new = await Task.detached { engine.scan(tools) }.value
            scanning = false
            if began == epoch { take(new) }   // otherwise it was read before an action finished
        }
    }

    /// Runs a job in the background while the row says `word`.
    private func work(_ id: String, _ word: String, _ job: @escaping @Sendable (Engine) throws -> Bool) {
        known.remove(id)   // if it fails again, that is news again
        guard pending[id] == nil else { return }
        pending[id] = word
        let engine = engine
        let slow = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled, pending[id] == "Stopping" { pending[id] = "Still stopping" }
        }
        Task {
            let result = await Task.detached { Result { try job(engine) } }.value
            slow.cancel()
            epoch += 1
            let tools = all
            let new = await Task.detached { engine.scan(tools) }.value
            epoch += 1
            pending[id] = nil
            take(new)
            switch result {
            case .success(true): tell("\(tool(id)?.name ?? "It") was forced to stop.", inMenuBar: true)
            case .failure(let e): openWhenUp.remove(id); tell(e.localizedDescription, inMenuBar: true)
            default: break
            }
        }
    }

    // MARK: Actions

    func tell(_ text: String, _ action: String? = nil, inMenuBar: Bool = false, _ run: @escaping () -> Void = {}) {
        notice = Notice(text: text, action: action, inMenuBar: inMenuBar, run: run)
        noticeCount += 1
        let mine = noticeCount
        Task { try? await Task.sleep(for: .seconds(8)); if noticeCount == mine { notice = nil } }
    }
    func answerNotice() {
        if blocked { return }
        hold()
        let n = notice
        notice = nil
        n?.run()
    }

    private func used(_ id: String, _ time: Double = Date().timeIntervalSince1970) {
        let id = tool(id)?.copyOf ?? id
        memory[id, default: Memory()].used = time
        Store.touch(id, time)
    }
    private func change(_ edit: (inout [Tool]) throws -> Void) -> Bool {
        do { try Store.edit(edit); reload(); return true } catch { tell(error.localizedDescription); return false }
    }
    private func set(_ id: String, _ edit: (inout Tool) -> Void) -> Bool {
        change { list in if let i = list.firstIndex(where: { $0.id == id }) { edit(&list[i]) } }
    }

    func act(_ a: Act, _ r: Row, inMenuBar: Bool = false) {
        guard !blocked else { return }
        let r = current(r)
        if query != nil, !inMenuBar { closeSearch(); hold() }
        if wide { select(r.id) } else { selected = nil }
        switch a {
        case .main: main(r, inMenuBar)
        case .start: if let t = r.tool { start(t, inMenuBar) }
        case .stop: askStop(r, inMenuBar)
        case .restart: restart(r, inMenuBar)
        case .info: showInfo(r)
        case .hide: if let t = r.tool { hide(t) }
        case .unhide: if let t = r.tool { unhide(t) }
        case .forget: if let t = r.tool { forget(t) }
        }
    }

    /// What is on screen can be a moment older than the list, so actions always use the list.
    private func current(_ r: Row) -> Row { r.tool == nil ? r : ordered.first { $0.id == r.id } ?? r }

    private func main(_ r: Row, _ inMenuBar: Bool) {
        guard let t = r.tool else {
            if let p = r.stray?.ports.first, let u = URL(string: "http://localhost:\(p)") { NSWorkspace.shared.reveal(u); blink(r.id, "Opening"); if inMenuBar { closeMenu() } }
            return
        }
        if let root = cleanedRoot(r) {
            guard let app = r.parent, let ref = Made.label(root) else { return }
            return begin(Choice(version: Version(project: "", root: root, commit: "", label: ref), touched: 0, ready: true, ref: ref), of: app)
        }
        guard pending[t.id] == nil else { return }
        if isUp(t) {
            guard canOpen(t) else { if status(t).phase != .starting { showInfo(r) }; return }
            used(t.id); launch(t); arrange(t.id)
            if inMenuBar { closeMenu() }
        } else if isFailed(t), !isTucked(t) {
            if status(t).holder != nil { fix(t, inMenuBar) } else { showInfo(r) }
        } else { start(t, inMenuBar) }
    }

    /// Starts, runs or opens an app that isn't running, once its command has been approved.
    func start(_ t: Tool, _ inMenuBar: Bool = false, lift: Bool = true, open: Bool = true) {
        reload()
        guard let t = tool(t.id) else { return }
        guard isApproved(t) else { return review(t, inMenuBar) { [weak self] in self?.start(t, inMenuBar) } }
        hold()
        if t.hidden == true { guard set(t.id, { $0.hidden = nil }) else { return } }
        used(t.id)
        if t.kind != .server {
            launch(t)
            if t.kind == .script { opened[t.id] = Date() }
            arrange(t.id)
            return
        }
        if open, t.openWhenReady ?? true { openWhenUp.insert(t.id) }
        work(t.id, "Starting") { try $0.start(t); return false }
        arrange(lift ? t.id : nil)
    }

    private func review(_ t: Tool, _ inMenuBar: Bool, then go: @escaping () -> Void) {
        let t = t.copyOf.flatMap(tool) ?? t
        let old = memory[t.id]?.approved
        var lines: [(String, String)] = []
        func line(_ label: String, _ new: String, _ was: String?) {
            if let was, was != new { lines.append(("\(label) before", was.isEmpty ? "None" : was)); lines.append(("\(label) now", new.isEmpty ? "None" : new)) }
            else if old == nil, !new.isEmpty { lines.append((label, new)) }
        }
        if t.kind == .link { line("Opens", t.url ?? "", old?.url ?? (old == nil ? nil : "")) } else {
            line("Command", t.command, old?.command)
            line("Folder", t.dir, old?.dir)
            line("Address", t.url ?? "", old.map { $0.url ?? "" })
        }
        let names = (t.env ?? [:]).map { "\($0)=\($1)" }.sorted().joined(separator: "\n")
        line("Settings", names, old.map { ($0.env ?? [:]).map { "\($0)=\($1)" }.sorted().joined(separator: "\n") })
        let verb = isUp(t) ? "restart" : t.kind == .script ? "run" : t.kind == .link ? "open" : "start"
        ask(Question(row: t.id, inMenuBar: inMenuBar,
            text: old == nil ? "\(t.name) is new. Check what it runs before you \(verb) it." : "\(t.name) was changed. Check what it runs now.",
            details: lines, go: "Allow and \(verb)", calm: true) { [weak self] in
                guard let self else { return }
                do { try Store.approve(t); memory = Store.memory(); go() } catch { tell(error.localizedDescription) }
            })
    }

    func askStop(_ r: Row, _ inMenuBar: Bool = false) {
        let since = r.stray?.started ?? r.tool.flatMap { status($0).since?.timeIntervalSince1970 }
        if r.stray != nil || r.tool.map(isOutside) == true {
            ask(Question(row: r.id, inMenuBar: inMenuBar,
                text: (r.stray != nil ? "\(r.label) has been on since \(clock(since))." : "\(r.name) was started elsewhere.") + " Stopping it could lose unsaved work.",
                cancel: "Keep running", go: "Stop") { [weak self] in self?.stop(r) })
        } else { stop(r) }
    }

    private func stop(_ r: Row, arranging: Bool = true) {
        hold()
        openWhenUp.remove(r.id)
        if let o = r.stray {
            // Another version stays in the list, so it can be started again on the port it had.
            if let t = r.parent, let v = o.version { _ = try? Store.keep(t.id, root: v.root, port: o.ports.first); reload() }
            return work(r.id, "Stopping") { try $0.stop(o) }
        }
        guard let t = r.tool else { return }
        if case .outside(let o) = status(t).phase { work(t.id, "Stopping") { try $0.stop(o) } }
        else {
            if pending[t.id] == "Starting" { return }   // it becomes stoppable a moment later
            work(t.id, "Stopping") { try $0.stop(t) }
        }
        if arranging { used(t.id); arrange(t.id) }
    }

    /// Starts the version in a folder, or opens it if it is running.
    func choose(_ c: Choice, of t: Tool) { if !blocked { begin(c, of: t) } }
    private func begin(_ c: Choice, of t: Tool) {
        closePanel()
        hold()
        let root = c.version.root
        if wide { open(root: root, of: t) }
        if let r = ordered.first(where: { r in version(r)?.root == root && (r.id == t.id || r.parent?.id == t.id) }) { return main(current(r), false) }
        let taken = Set(all.compactMap(\.port))
        if c.ref != nil, !FileManager.default.fileExists(atPath: root) { tell("Making a folder for \(c.name)…") }
        Task {
            if let ref = c.ref {
                do { _ = try await Task.detached { try Made.prepare(t, ref) }.value } catch { return tell(error.localizedDescription) }
            }
            let port = await Task.detached { t.port.flatMap { freePort(after: $0, taken: taken) } }.value
            do {
                let id = try Store.keep(t.id, root: root, port: port)
                reload()
                if let new = tool(id) { start(new) }
            } catch { tell(error.localizedDescription) }
        }
    }

    func restart(_ r: Row, _ inMenuBar: Bool = false) {
        if let t = r.tool { return restart(t, inMenuBar) }
        // Another version that was started elsewhere. It starts again from here, in the same folder and on the same port.
        guard let o = r.stray, let app = r.parent, let root = o.version?.root, pending[r.id] == nil else { return }
        guard isApproved(app) else { return review(app, inMenuBar) { [weak self] in self?.restart(r, inMenuBar) } }
        ask(Question(row: r.id, inMenuBar: inMenuBar, text: "\(r.label) was started elsewhere. Restarting it could lose unsaved work.",
                     cancel: "Keep running", go: "Restart") { [weak self] in
            guard let self else { return }
            do {
                let id = try Store.keep(app.id, root: root, port: o.ports.first)
                reload()
                guard let t = tool(id) else { return }
                hold(); used(app.id)
                work(r.id, "Restarting") { e in
                    try e.stop(o)
                    if let p = t.port, !Engine.waitUntilFree(p) { throw Failure("Port \(p) is still in use.") }
                    try e.start(t)
                    return false
                }
            } catch { tell(error.localizedDescription, inMenuBar: true) }
        })
    }

    func restart(_ t: Tool, _ inMenuBar: Bool = false) {
        reload()
        guard let t = tool(t.id) else { return }
        guard isApproved(t) else { return review(t, inMenuBar) { [weak self] in self?.restart(t, inMenuBar) } }
        let go = { [weak self] in
            guard let self else { return }
            hold(); used(t.id)
            if case .outside(let o) = status(t).phase {
                work(t.id, "Restarting") { e in try e.stop(o); if let p = t.port { _ = Engine.waitUntilFree(p) }; try e.start(t); return false }
            } else { work(t.id, "Restarting") { e in try e.stop(t); try e.start(t); return false } }
        }
        guard isOutside(t) else { return go() }
        ask(Question(row: t.id, inMenuBar: inMenuBar, text: "\(t.name) was started elsewhere. Restarting it could lose unsaved work.",
                     cancel: "Keep running", go: "Restart", run: go))
    }

    /// Frees the port an app needs, then starts it.
    func fix(_ t: Tool, _ inMenuBar: Bool = false) {
        reload()
        guard let t = tool(t.id) else { return }
        guard isApproved(t), let h = status(t).holder else { return start(t, inMenuBar) }
        let other = h.tool.flatMap(tool)
        let theirs = other.map(isOutside) ?? true
        guard other != nil || h.outside != nil else { return tell("Port \(h.port) is used by \(h.name), which Satsuma can't stop.", inMenuBar: true) }
        let text = other == nil ? "Another program, \(h.name), is using port \(h.port). Stopping it could lose unsaved work."
            : theirs ? "\(h.name) is using port \(h.port). It was started elsewhere, so stopping it could lose unsaved work."
            : "\(h.name) is using port \(h.port). Stop it and start \(t.name)?"
        ask(Question(row: t.id, inMenuBar: inMenuBar, text: text, go: other == nil ? "Stop it" : "Stop \(h.name)") { [weak self] in
            guard let self else { return }
            hold(); used(t.id)
            if t.openWhenReady ?? true { openWhenUp.insert(t.id) }
            var stranger = h.outside
            if let other, case .outside(let o) = status(other).phase { stranger = o }
            let ours = stranger == nil ? other : nil
            work(t.id, "Starting") { [stranger] e in
                if let stranger { try e.stop(stranger) } else if let ours { try e.stop(ours) }
                guard Engine.waitUntilFree(h.port) else { throw Failure("Port \(h.port) is still in use.") }
                try e.start(t)
                return false
            }
            arrange(t.id)
        })
    }

    var stoppable: [Row] {
        ordered.filter { r in r.tool.map { pending[$0.id] == nil && [.starting, .running].contains(status($0).phase) } ?? false }
    }
    var canStopAll: Bool { !stoppable.isEmpty }

    func stopAll() {
        guard !blocked, canStopAll else { return }
        hold()
        let list = Array(stoppable.reversed()), now = Date().timeIntervalSince1970
        let left = all.filter(isOutside).count + scan.outside.count
        for (n, r) in list.enumerated() { used(r.id, now + Double(n) / 1000); stop(r, arranging: false) }   // so they keep their order
        arrange()
        tell("Stopped \(list.count) app\(list.count == 1 ? "" : "s").\(left > 0 ? " \(left) left on." : "")", "Start again", inMenuBar: true) { [weak self] in
            for r in list {
                Task { [weak self] in
                    while self?.pending[r.id] != nil { try? await Task.sleep(for: .seconds(0.2)) }
                    if let self, let t = tool(r.id), !isUp(t) { start(t, lift: false) }
                }
            }
        }
    }

    private func launch(_ t: Tool) {
        if t.kind == .script {
            do { NSWorkspace.shared.reveal(try terminalScript(t)) } catch { tell(error.localizedDescription, inMenuBar: true) }
            return
        }
        guard let a = address(t, status(t)) else { return tell("\(t.name) has no address to open.", inMenuBar: true) }
        if let u = URL(string: a), u.scheme != nil { NSWorkspace.shared.reveal(u) }
        else { NSWorkspace.shared.reveal(URL(fileURLWithPath: (a as NSString).expandingTildeInPath)) }
        blink(t.id, "Opening")
    }

    private func blink(_ id: String, _ text: String) {
        flash[id] = text
        Task { try? await Task.sleep(for: .seconds(1.3)); if flash[id] == text { flash[id] = nil } }
    }

    func copyAddress(_ r: Row) {
        let a = r.tool.flatMap { address($0, status($0)) } ?? r.stray?.ports.first.map { "http://localhost:\($0)" }
        guard let a else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(a, forType: .string)
        blink(r.id, "Copied")
    }
    func showFolder(_ r: Row) { NSWorkspace.shared.reveal(URL(fileURLWithPath: r.dir)) }
    func openList() { NSWorkspace.shared.reveal([Store.config], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration()) }

    /// Takes a cleaned up version off the list. It can still be chosen under Versions.
    func forget(_ t: Tool) {
        guard let id = t.copyOf, let root = cleanedRoots[t.id] else { return }
        hold()
        if wide, selected == t.id { select(id) }
        do { try Store.drop(t) } catch { return tell(error.localizedDescription) }
        let shown = showCleaned
        reload(); arrange()
        tell("\(Made.label(root) ?? t.name) removed from the list.", "Undo") { [weak self] in
            _ = try? Store.keep(id, root: root, port: t.port)
            self?.reload()
            self?.showCleaned = shown
            self?.arrange()
        }
    }
    func toggleCleaned() {
        if blocked { return }
        showCleaned.toggle()
        arrange()
    }

    func hide(_ t: Tool) {
        if isCleaned(t) { return forget(t) }
        if let id = t.copyOf {
            guard !isUp(t), pending[t.id] == nil else { return }
            let name = ordered.first { $0.id == t.id }?.label ?? t.name, root = scan.versions[t.id]?.root
            hold()
            closePanel()
            do { try Store.drop(t) } catch { return tell(error.localizedDescription) }
            reload(); arrange()
            return tell("\(name) hidden.", "Undo") { [weak self] in
                if let root { _ = try? Store.keep(id, root: root, port: t.port) }
                self?.reload(); self?.arrange()
            }
        }
        guard !isUp(t), pending[t.id] == nil, !hasVersions(t) else { return }
        hold()
        closePanel()
        guard set(t.id, { $0.hidden = true }) else { return }
        arrange()
        tell("\(t.name) hidden.", "Undo") { [weak self] in self?.unhide(t) }
    }
    func unhide(_ t: Tool) {
        hold()
        guard set(t.id, { $0.hidden = nil }) else { return }
        if hiddenCount == 0 { showHidden = false }
        arrange()
    }
    func toggleHidden() {
        if blocked { return }
        showHidden.toggle()
        arrange()
    }

    func remove(_ t: Tool) {
        if t.copyOf != nil { return hide(t) }
        guard !isUp(t), pending[t.id] == nil, !hasVersions(t) else { return }
        let at = tools.firstIndex { $0.id == t.id } ?? tools.count
        guard change({ $0.removeAll { $0.id == t.id } }) else { return }
        closePanel()
        arrange()
        tell("\(t.name) removed. Its files are untouched.", "Undo") { [weak self] in
            guard let self else { return }
            _ = change { if !$0.contains(where: { $0.id == t.id }) { $0.insert(t, at: min(at, $0.count)) } }
            arrange()
        }
    }

    // MARK: Fixing with Claude

    /// Opens Claude Code in the app's folder with the request written out. The output itself stays out of the
    /// link, since it can hold private details; Claude reads it with the command instead.
    static func claudeLink(_ t: Tool, code: Int32?) -> URL? {
        let tool = "~/.local/bin/satsuma"
        let text = "\(t.name) stopped \(code.map { "with exit code \($0)" } ?? "unexpectedly") when I started it from Satsuma. "
            + "Read its output with `\(tool) logs \(t.id)`, find out why and fix it. Then start it with `\(tool) start \(t.id)` to check that it works."
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        guard let q = text.addingPercentEncoding(withAllowedCharacters: safe),
              let f = t.path.addingPercentEncoding(withAllowedCharacters: safe) else { return nil }
        return URL(string: "claude://code/new?q=\(q)&folder=\(f)")
    }
    func fixWithClaude(_ t: Tool) {
        guard let u = Model.claudeLink(t, code: status(t).code), NSWorkspace.shared.urlForApplication(toOpen: u) != nil else {
            return tell("The Claude app isn't installed.")
        }
        NSWorkspace.shared.reveal(u)
    }

    // MARK: Panels, questions and search

    func ask(_ q: Question) { questionGo = false; question = q }
    func answer(_ yes: Bool) {
        let q = question
        question = nil
        hold()
        if yes { q?.run() }
    }

    func showInfo(_ r: Row) {
        closeSearch()
        if wide { closePanel(); select(r.id) } else { panel = .info(r.id) }
        MainWindow.shared.show()
    }
    func closePanel() { panel = nil; draft = nil }

    func search(_ text: String = "") { closePanel(); question = nil; query = text; arrange(animated: false) }
    func closeSearch() { if query != nil { query = nil; arrange(animated: false) } }

    func newApp() {
        question = nil
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.prompt = "Choose"; p.message = "Choose the app's folder"
        let folder = p.runModal() == .OK ? p.url : nil
        var t = Tool(id: "", name: "")
        t.color = freeColor(tools)
        draft = Draft(tool: t, isNew: true, port: "")
        if let folder { use(folder) }
        closeSearch()
        panel = .form
    }
    func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.prompt = "Choose"
        if p.runModal() == .OK, let u = p.url { use(u) }
    }
    private func use(_ folder: URL) {
        guard var d = draft else { return }
        d.tool.dir = tilde(folder.path)
        if d.tool.name.isEmpty {
            let words = folder.lastPathComponent.replacingOccurrences(of: "[-_]+", with: " ", options: .regularExpression)
            d.tool.name = words.prefix(1).uppercased() + words.dropFirst()
        }
        d.found = suggestions(folder.path, taken: Set(tools.compactMap(\.port)))
        d.icon = IconFile.of(d.tool).flatMap(AppIcon.read)
        if d.tool.command.isEmpty, let s = d.found.first { d.tool.command = s.command; d.tool.kind = s.kind; d.port = s.port.map(String.init) ?? "" }
        draft = d
    }
    func edit(_ t: Tool) {
        closeSearch()
        if wide { select(t.id) }
        draft = Draft(tool: t, isNew: false, port: t.port.map(String.init) ?? "", icon: IconFile.of(t).flatMap(AppIcon.read))
        panel = .form
    }
    /// Uses a picture, none, or with nil whatever the project has.
    func setIcon(_ choice: String?) {
        guard var d = draft else { return }
        d.tool.icon = choice
        d.icon = IconFile.of(d.tool).flatMap(AppIcon.read)
        draft = d
    }
    func chooseIcon() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.png, .icns, .ico, .svg, .jpeg]; p.prompt = "Choose"
        if let d = draft, d.tool.dir != "~" { p.directoryURL = URL(fileURLWithPath: d.tool.path) }
        if p.runModal() == .OK, let u = p.url { setIcon(tilde(u.path)) }
    }
    func adopt(_ o: Outside) {
        var t = Tool(id: "", name: (o.dir as NSString).lastPathComponent)
        t.dir = tilde(o.dir); t.port = o.ports.first; t.color = freeColor(tools)
        let plain = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~/:=@%+,"))
        t.command = System.arguments(o.pid).map { $0.unicodeScalars.allSatisfy(plain.contains) && !$0.isEmpty ? $0 : shellQuote($0) }.joined(separator: " ")
        draft = Draft(tool: t, isNew: true, port: o.ports.first.map(String.init) ?? "")
        panel = .form
    }

    func save() {
        guard var d = draft, d.valid else { return }
        d.portError = nil
        let typed = d.port.trimmingCharacters(in: .whitespaces)
        if d.tool.kind == .server, !typed.isEmpty {
            guard let n = Int(typed) else { d.portError = "Must be a number"; draft = d; return }
            guard (1...65535).contains(n) else { d.portError = n > 0 ? "Must be below 65536" : "Must be above 0"; draft = d; return }
            d.tool.port = n
        } else { d.tool.port = nil }
        var t = d.tool
        let isNew = d.isNew, old = tool(t.id)
        t.name = t.name.trimmingCharacters(in: .whitespaces)
        let ok = change { list in
            if isNew { t.id = freeID(t.name, list); list.append(t) }
            else if let i = list.firstIndex(where: { $0.id == t.id }) { list[i] = t }
            else { throw Failure("\(t.name) is no longer in the list.") }
        }
        guard ok else { return }
        // What the user typed or accepted in this form is their approval.
        do { try Store.approve(t); memory = Store.memory() } catch { tell(error.localizedDescription) }
        if isNew { used(t.id) }
        closePanel()
        arrange()
        if wide { select(t.id) } else { selected = nil }
        if let old, isUp(t), old.spec != t.spec || old.port != t.port {
            tell("Saved. Restart \(t.name) to use it.", "Restart") { [weak self] in self?.restart(t) }
        }
        refresh()
    }

    // MARK: Keyboard

    /// Handles a key in the main window. Returns false to let the system have it.
    func key(_ e: NSEvent, typing: Bool) -> Bool {
        let c = e.charactersIgnoringModifiers?.lowercased() ?? "", cmd = e.modifierFlags.contains(.command), shift = e.modifierFlags.contains(.shift)
        let code = e.keyCode, up = code == 126, down = code == 125, enter = code == 36 || code == 76, escape = code == 53, delete = code == 51
        if question != nil {
            if escape { answer(false) } else if enter { answer(questionGo) }
            else if [48, 123, 124].contains(code) { questionGo.toggle() } else { return !cmd }
            return true
        }
        if escape {
            if panel != nil { closePanel() } else if query?.isEmpty == false { search() } else if query != nil { closeSearch() }
            else if selected != nil, !wide { selected = nil } else { return false }
            return true
        }
        var infoRow: Row?
        if case .info(let id) = panel { infoRow = ordered.first { $0.id == id } }
        let row = infoRow ?? (openRoot == nil ? rows.first { $0.id == selected } : nil)
        if cmd {
            switch (c, shift) {
            case ("f", false): search(); return true
            case ("n", false): newApp(); return true
            case (".", true), (">", _): stopAll(); return true
            case ("z", false) where !typing && notice?.action != nil: answerNotice(); return true
            default: break
            }
            guard !typing, let r = row else { return false }
            let t = r.tool
            switch (c, shift) {
            case (".", false): if words(r).contains(where: { $0.act == .stop }) { askStop(r) }
            case ("r", false): if t.map({ isUp($0) && $0.kind == .server }) ?? r.isVersion { restart(r) }
            case ("i", false): if !isCleaned(t) { showInfo(r) }
            case ("e", false): if let t, t.copyOf == nil { edit(t) }
            case ("c", false): guard NSApp.keyWindow?.firstResponder is NSTextView == false, infoRow == nil else { return false }; copyAddress(r)
            case ("h", true): if let t { isTucked(t) ? unhide(t) : hide(t) }
            default:
                guard delete, let t else { return false }
                remove(t)
            }
            return true
        }
        if panel != nil {
            if case .form = panel, enter { save(); return true }
            return false
        }
        if query != nil, enter { if let r = firstMatch { act(.main, r) }; return true }
        if up || down {
            guard !rows.isEmpty else { return true }
            let i = rows.firstIndex { $0.id == selected }
            select(rows[i.map { max(0, min(rows.count - 1, $0 + (down ? 1 : -1))) } ?? 0].id)
            return true
        }
        if typing { return false }
        if enter || code == 49, wide, openRoot != nil { startOpen(); return true }
        if enter || code == 49, let r = row { act(.main, r); return true }
        if let ch = e.characters, ch.count == 1, ch.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) }), !tools.isEmpty,
           !e.modifierFlags.contains(.control), !e.modifierFlags.contains(.option) {
            if query == nil { search(ch); freshSearch = true } else { query! += ch; arrange(animated: false) }
            return true
        }
        return false
    }
}
