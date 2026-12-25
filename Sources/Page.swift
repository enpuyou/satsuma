import SwiftUI
import AppKit

/// One version of an app, as the wide window lists it. It has a row when it is in the list on the left.
struct Entry: Identifiable, Equatable {
    var id: String             // its folder, whether or not that is there yet
    var name: String, row: Row? = nil, choice: Choice? = nil, commit: String? = nil
    var up = false
}

extension Model {
    // MARK: What the page is about

    /// The list's selection always means something in the wide window, so one row is always selected.
    func setWide(_ on: Bool) {
        guard on != wide else { return }
        wide = on
        if on {
            if case .info(let id) = panel { panel = nil; select(id) }
            arrange(animated: false)
        } else { openRoot = nil; selected = nil }
    }

    func rowOf(_ id: String?) -> Row? { id.flatMap { id in ordered.first { $0.id == id } } }
    private func app(_ r: Row) -> String { r.parent?.id ?? r.id }

    func select(_ id: String) {
        guard wide, let r = rowOf(id) else { selected = id; return }
        let moved = app(r) != seat.app
        if selected != id { selected = id }
        if openRoot != nil { openRoot = nil }
        seat = (app(r), version(r)?.root)
        if r.tool.map(isFailed) == true { showsOutput = true } else if moved { showsOutput = false }
    }

    /// Opens a version on the page, whether or not it has a row.
    func open(root: String, of t: Tool) {
        closeSearch()
        if let r = ordered.first(where: { ($0.id == t.id || $0.parent?.id == t.id) && version($0)?.root == root }) { return select(r.id) }
        select(t.id)
        openRoot = root; showsOutput = false
        seat = (t.id, root)
    }

    /// Keeps the page on the same version when its row changes, comes or goes, and otherwise on the same app.
    func settle() {
        let list = rows
        if matched != query {
            matched = query
            if let r = firstMatch { return select(r.id) }
        }
        let mine = list.filter { app($0) == seat.app }
        if let root = openRoot {
            if let r = mine.first(where: { version($0)?.root == root }) { select(r.id) }
            else if mine.isEmpty { list.first.map { select($0.id) } }
            return
        }
        if let r = list.first(where: { $0.id == selected }) {
            if seat.root == nil || seat.app.isEmpty { seat = (app(r), version(r)?.root) }
            if r.tool.map(isFailed) == true, failedPage != r.id { failedPage = r.id; showsOutput = true }
            else if failedPage == r.id, r.tool.map(isUp) == true { failedPage = nil }
            return
        }
        guard let r = mine.first(where: { version($0)?.root == seat.root }) ?? mine.first ?? list.first else { selected = nil; return }
        select(r.id)
    }

    /// A click selects at once. The second click of a pair acts on what the first one chose, even if the page has moved meanwhile.
    func click(_ go: () -> Void, twice: @escaping () -> Void) {
        if (NSApp.currentEvent?.clickCount ?? 1) < 2 { clicked = twice; go() } else { clickedTwice() }
    }
    func clickedTwice() {
        guard (NSApp.currentEvent?.clickCount ?? 1) > 1 else { return }
        let run = clicked
        clicked = nil
        run?()
    }

    // MARK: Versions

    func isOn(_ r: Row) -> Bool { r.tool.map(isUp) ?? (pending[r.id].map { !$0.hasSuffix("topping") } ?? true) }

    /// Every version of an app, running ones first. `few` leaves out all but the ones most likely to be wanted.
    func entries(_ t: Tool, few: Bool) -> [Entry] {
        let list = choices[t.id] ?? []
        var out: [Entry] = [], seen = Set<String>()
        for r in ordered where (r.id == t.id || r.parent?.id == t.id) && !isCleaned(r.tool) {
            let v = version(r), c = list.first { $0.version.root == v?.root }
            let id = v.map(\.root).flatMap { seen.insert($0).inserted ? $0 : nil } ?? r.id
            out.append(Entry(id: id, name: r.isVersion ? r.label : v?.name ?? r.name, row: r, choice: c, commit: v?.commit, up: isOn(r)))
        }
        guard out.contains(where: { $0.row?.id != t.id }) || list.count > 1 else { return [] }
        out += list.filter { !seen.contains($0.version.root) }.map { Entry(id: $0.version.root, name: $0.name, row: nil, choice: $0, commit: $0.version.commit) }

        func date(_ e: Entry) -> Double { e.commit.flatMap { notes[$0]?.date } ?? e.choice?.touched ?? 0 }
        func isUsual(_ e: Entry) -> Bool { e.choice?.kind == .usual || e.choice?.version.isMain == true }
        let up = out.filter(\.up), rest = out.filter { !$0.up }
        let usual = rest.filter(isUsual), releases = rest.filter { $0.choice?.kind == .release }
        let folders = rest.filter { e in !isUsual(e) && e.choice?.kind != .release }.sorted { date($0) > date($1) }
        let ready = folders.filter { $0.choice?.ready != false }
        // The latest release counts as recent only while it isn't already running.
        let last = list.first { $0.kind == .release }?.id
        let all = up + usual + releases.filter { $0.id == last } + ready + releases.filter { $0.id != last } + folders.filter { $0.choice?.ready == false }
        guard few else { return all }
        let near = Set(ready.prefix(5).map(\.id))
        let here = openID
        return all.filter { e in e.up || isUsual(e) || e.id == last || near.contains(e.id) || e.row != nil || e.id == here }
    }

    /// The folder of the open version, or the row itself when it has none.
    var openID: String? { openRoot ?? rowOf(selected).map { r in version(r)?.root ?? cleanedRoot(r) ?? r.id } }

    func menu(_ e: Entry, of t: Tool) -> [MenuLine] {
        if let r = e.row { return menu(r) }
        guard let c = e.choice else { return [] }
        let there = FileManager.default.fileExists(atPath: e.id)
        return [MenuLine(title: "Start", enabled: c.ready) { self.choose(c, of: t) }]
            + (there ? [.divider, MenuLine(title: "Show folder") { NSWorkspace.shared.reveal(URL(fileURLWithPath: e.id)) }] : [])
    }

    /// Starts, opens or runs a version, as a double click or Return does.
    func go(_ e: Entry, of t: Tool) {
        if let r = e.row { act(.main, r) } else if let c = e.choice, c.ready { choose(c, of: t) }
    }
    func startOpen() {
        guard let t = tool(selected ?? ""), let e = entries(t, few: false).first(where: { $0.id == openRoot }) else { return }
        go(e, of: t)
    }

    /// Reads what the page shows from Git: the open version first, then the last commit of each of the others.
    func readPage() async {
        guard let r = rowOf(selected), let t = r.parent ?? r.tool else { return }
        if let root = openRoot ?? cleanedRoot(r), !FileManager.default.fileExists(atPath: root) {
            if let c = choices[t.id]?.first(where: { $0.version.root == root }), !c.version.commit.isEmpty {
                let dir = t.path, commit = c.version.commit
                let new = await Task.detached { VersionDetail.of(dir, commit: commit) }.value
                if detail[root] != new { detail[root] = new }
            }
        } else if let root = openRoot ?? version(r)?.root {
            let new = await Task.detached { VersionDetail.of(root) }.value
            if detail[root] != new { detail[root] = new }
        }
        let dir = t.path
        let missing = Set(entries(t, few: false).compactMap(\.commit).filter { !$0.isEmpty && notes[$0] == nil })
        guard !missing.isEmpty else { return }
        let new = await Task.detached { Note.of(dir, Array(missing)) }.value
        if !new.isEmpty { notes.merge(new) { $1 } }
    }

    // MARK: Words

    /// "22 min", "1 hr 22 min" or "2 d 14 hr".
    static func span(_ seconds: Double) -> String {
        let m = Int(seconds / 60)
        if m < 1 { return "less than a minute" }
        if m < 60 { return "\(m) min" }
        if m < 1440 { return "\(m / 60) hr" + (m % 60 > 0 ? " \(m % 60) min" : "") }
        return "\(m / 1440) d" + (m % 1440 >= 60 ? " \(m % 1440 / 60) hr" : "")
    }
    /// "5m", "16h" or "3d", for a column of ages.
    static func age(_ time: Double) -> String {
        let m = max(0, Int((Date().timeIntervalSince1970 - time) / 60))
        return m < 1 ? "now" : m < 60 ? "\(m)m" : m < 1440 ? "\(m / 60)h" : m < 1440 * 60 ? "\(m / 1440)d" : "\(m / 1440 / 30)mo"
    }

    /// How many apps Satsuma itself could stop. Anything started elsewhere isn't counted.
    var startedHere: Int { stoppable.count }
}

// MARK: - The page

/// The right side of the wide window. The open version sits in its place among the others, and the lit surface holds what is running.
struct PageView: View {
    @EnvironmentObject var model: Model
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var showAll = false
    @State private var scrolled: CGFloat = 0
    @State private var litHeight: CGFloat = 0
    let row: Row, tight: Bool

    var body: some View {
        let app = row.parent ?? row.tool
        let entries = app.map { model.entries($0, few: !showAll) } ?? []
        let single = entries.isEmpty, output = single || model.showsOutput
        let open = entries.first { $0.id == model.openID } ?? Entry(id: model.openID ?? row.id, name: row.name, row: row, commit: model.version(row)?.commit, up: model.isOn(row))
        let lit = output ? open.up : entries.contains(where: \.up)
        VStack(spacing: 0) {
            head(single ? "" : app?.name ?? row.name, tabs: hasTabs(app), single: single)
                .background(lit && (output || scrolled < litHeight) ? Paint.paper : Paint.side)
            if output {
                OpenVersion(entry: open, app: app, title: single ? row.name : open.name, tight: tight, mid: false, single: single)
                    .background(lit ? Paint.paper : Paint.side)
                Paint.line.frame(height: 1)
                outputArea(open).padding(.leading, Edge.text).padding(.trailing, Edge.side)
            } else if let app { versions(entries, open, app) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Paint.side)
        .task(id: model.openID) {
            while !Task.isCancelled { await model.readPage(); try? await Task.sleep(for: .seconds(5)) }
        }
    }

    private func hasTabs(_ t: Tool?) -> Bool { t?.kind == .server || row.stray != nil }

    private func head(_ name: String, tabs: Bool, single: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(name).font(.version).foregroundStyle(Paint.quiet).lineLimit(1).help(name)
            Spacer(minLength: 0)
            if tabs {
                if !single { tab("Versions", !model.showsOutput) { model.showsOutput = false } }
                tab("Output", single || model.showsOutput) { model.showsOutput = true }
            }
        }
        .padding(.leading, Edge.text).padding(.trailing, Edge.side).frame(height: 44)
    }
    private func tab(_ text: String, _ on: Bool, _ go: @escaping () -> Void) -> some View {
        TextButton(text, color: on ? Paint.text : Paint.quiet, font: on ? .strong : .small, action: go).accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Versions

    private func versions(_ list: [Entry], _ open: Entry, _ app: Tool) -> some View {
        let up = list.filter(\.up).count, total = model.entries(app, few: false).count
        return VStack(spacing: 0) {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, e in
                            VStack(spacing: 0) {
                                if i == up, up > 0 { Paint.line.frame(height: 1); Color.clear.frame(height: 8) }
                                if e.id == open.id { OpenVersion(entry: e, app: app, title: e.name, tight: tight, mid: i > 0, single: false).transition(.opacity) }
                                else { VersionLine(entry: e, app: app, tight: tight).transition(.opacity) }
                                if i == up - 1 { Color.clear.frame(height: 8) }
                            }
                            .background(e.up ? Paint.paper : Paint.side)
                            .geometryGroup()
                            .zIndex(e.id == open.id ? 1 : 0)
                            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("page")).maxY } action: { y in if i == up - 1 { litHeight = y } }
                        }
                        if up == list.count { Paint.line.frame(height: 1) }
                    }
                    .coordinateSpace(.named("page"))
                    .animation(calm ? nil : Model.curve(0.25), value: list.map { $0.id + ($0.up ? "+" : "") + ($0.id == open.id ? "*" : "") })
                }
                .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in scrolled = y }
                .onChange(of: open.id) { withAnimation(calm ? nil : Model.curve(0.25)) { reader.scrollTo(open.id) } }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { model.clickedTwice() })   // wherever the second click of a pair lands
            if total > list.count || showAll {
                HStack(spacing: 14) {
                    Text(showAll ? "\(total) versions" : "\(list.count) versions shown").font(.small).foregroundStyle(Paint.quiet)
                    Spacer(minLength: 0)
                    TextButton(showAll ? "Show fewer" : "Show all \(total)") { showAll.toggle() }
                }
                .padding(.leading, Edge.text).padding(.trailing, Edge.side).frame(height: 30).padding(.bottom, 10)
                .background(Paint.side)
            }
        }
    }

    // MARK: Output

    @ViewBuilder private func outputArea(_ e: Entry) -> some View {
        let t = e.row?.tool
        if let t, t.kind == .server, !model.isOutside(t) { LogView(id: t.id, behind: Paint.side, top: 12).id(t.id) } else {
            Text(t?.kind == .link || t?.kind == .script ? "" : e.row == nil ? "It hasn’t been started from here, so there is no output yet."
                 : "Started elsewhere, so its output isn’t recorded.")
                .font(.version).foregroundStyle(Paint.quiet).padding(.top, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// A version that isn't open: its name, what was last done to it, and its port or age.
struct VersionLine: View {
    @EnvironmentObject var model: Model
    let entry: Entry, app: Tool, tight: Bool
    @State private var over = false

    var body: some View {
        let e = entry, on = over && !model.still && model.question == nil
        let words = on ? self.words : []
        let note = e.commit.flatMap { model.notes[$0] }
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(e.name).font(e.up ? .name : .version).foregroundStyle(e.up ? Paint.text : Paint.quiet).lineLimit(1).truncationMode(.middle)
                .frame(minWidth: 0, idealWidth: tight ? nil : 150, maxWidth: tight ? .infinity : 150, alignment: .leading)
            if !tight {
                Text(note?.subject ?? "").font(.small).foregroundStyle(Paint.quiet).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 16)
                    .help(note?.subject ?? "")
            }
            Text("").font(.small).frame(width: 0, height: 28)   // keeps the line still when the words appear
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                if words.isEmpty {
                    Text(says(note)).font(.small).foregroundStyle(e.row.flatMap(\.tool).map(model.isFailed) == true ? Paint.error : e.up ? Paint.text : Paint.quiet)
                } else {
                    ForEach(Array(words.enumerated()), id: \.offset) { i, w in TextButton(w.0, color: i == 0 ? Paint.text : Paint.quiet, action: w.1) }
                }
            }
            .fixedSize().padding(.leading, 12)
        }
        .padding(.leading, Edge.text).padding(.trailing, Edge.side).frame(height: 28)
        .background { (on ? (e.up ? Paint.hover.window : Paint.sideHover) : Color.clear).contentShape(Rectangle()) }
        .contentShape(Rectangle())
        .onTapGesture { model.click({ model.open(root: e.id, of: app) }, twice: { model.go(e, of: app) }) }
        .allowsWindowActivationEvents(true)
        .onHover { over = $0 }
        .overlay { MenuArea(rightClick: true, lines: { model.menu(e, of: app) }) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Version \(e.name)").accessibilityValue((e.up ? "Running, " : "") + says(note)).accessibilityAddTraits(.isButton)
        .accessibilityAction { model.open(root: e.id, of: app) }
        .accessibilityActions { ForEach(Array(self.words.enumerated()), id: \.offset) { _, w in Button(w.0, action: w.1) } }
    }

    private func says(_ note: Note?) -> String {
        if let r = entry.row {
            if model.isOn(r) || model.pending[r.id] != nil || model.flash[r.id] != nil { return model.says(r) }
            if r.tool.map(model.isFailed) == true { return "Failed" }
        }
        return note.map { Model.age($0.date) } ?? ""
    }
    private var words: [(String, () -> Void)] {
        guard let r = entry.row else { return entry.choice?.ready == true ? [("Start", { model.go(entry, of: app) })] : [] }
        return model.words(r).filter { [.main, .start, .stop].contains($0.act) }.map { w in (w.text, { model.act(w.act, r) }) }
    }
}

/// The version the page is about: its name, what can be done with it, and what is worth knowing, as sentences.
struct OpenVersion: View {
    @EnvironmentObject var model: Model
    let entry: Entry, app: Tool?, title: String, tight: Bool, mid: Bool, single: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(title).font(.system(size: tight ? 17 : 20, weight: .semibold)).tracking(-0.1).foregroundStyle(Paint.text)
                    .lineLimit(tight ? 3 : 2).help(title)
                Spacer(minLength: 0)
                actions
            }
            .padding(.top, tight ? 7 : 5).padding(.bottom, 3).frame(minHeight: 40, alignment: .top)
            .overlay(alignment: .topLeading) {
                Tile(icon: entry.row.flatMap(model.icon) ?? app.flatMap { model.icons[$0.id] }, shade: (app ?? entry.row?.tool)?.shade, tone: entry.row.map(tone) ?? .closed)
                    .offset(x: Edge.side - Edge.text, y: 11)
            }
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                ViewThatFits(in: .horizontal) { state(full: true).fixedSize(); state(full: false) }.lineLimit(1).frame(height: 20)
            }
            facts
        }
        .font(.version).foregroundStyle(Paint.quiet)
        .padding(.leading, Edge.text).padding(.trailing, Edge.side).padding(.top, mid ? 8 : 0).padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("window")).minY } action: { model.openTop = $0 + (mid ? 8 : 0) }
    }

    /// Only this copy counts here. An app that is closed while another version of it runs is still closed.
    private func tone(_ r: Row) -> Tile.Tone { model.isOn(r) || model.pending[r.id] != nil ? model.tone(r) : .closed }

    // MARK: Actions

    @ViewBuilder private var actions: some View {
        if let r = entry.row {
            let words = model.words(r).filter { ![.info, .hide, .unhide, .restart].contains($0.act) }
            let restarts = r.tool.map({ $0.kind == .server && model.isUp($0) }) ?? r.isVersion
            // In a small window Stop moves into More once Restart is what matters.
            let drop = tight && model.isOlder(r) && restarts
            if r.tool.map({ model.isFailed($0) && model.status($0).holder == nil }) == true, let t = r.tool {
                TextButton("Fix with Claude", color: Paint.text, font: .strong) { model.fixWithClaude(t) }
                ForEach(words, id: \.act) { w in TextButton(w.text) { model.act(w.act, r) } }
            } else {
                ForEach(Array(words.filter { !(drop && $0.act == .stop) }.enumerated()), id: \.element.act) { i, w in
                    TextButton(w.text, color: i == 0 && w.act != .stop ? Paint.text : Paint.quiet, font: i == 0 && w.act != .stop ? .strong : .small) { model.act(w.act, r) }
                }
            }
            if restarts, model.pending[r.id] == nil { TextButton("Restart") { model.restart(r) } }
            TextMenu(text: "More") { (drop ? [MenuLine(title: "Stop") { model.askStop(r) }, .divider] : []) + model.menu(r, more: true) }
        } else if let c = entry.choice, let app {
            if c.ready { TextButton("Start", color: Paint.text, font: .strong) { model.choose(c, of: app) } }
            if FileManager.default.fileExists(atPath: entry.id) { TextButton("Show folder") { NSWorkspace.shared.reveal(URL(fileURLWithPath: entry.id)) } }
        }
    }

    // MARK: Sentences

    private func bold(_ s: String) -> Text { Text(s).foregroundStyle(Paint.text) }

    private func state(full: Bool) -> Text {
        guard let r = entry.row else {
            guard entry.choice?.ready == true else {
                let program = app?.command.split(separator: " ").first.map(String.init) ?? "what it runs"
                return Text("It can’t start yet, because its folder has no \(program)")
            }
            return Text(FileManager.default.fileExists(atPath: entry.id) ? "Not running" : "Not running. Starting it makes a temporary copy")
        }
        let t = r.tool, d = model.detail[entry.id]
        let changes: Text = !full || d == nil ? Text("") : d!.changed == 0 ? Text(", with no uncommitted changes")
            : Text(", with ") + bold("\(d!.changed) uncommitted file\(d!.changed == 1 ? "" : "s")")
        if let f = model.pending[r.id] { return Text(f) }
        if let t, model.isFailed(t) { return Text(model.says(r)).foregroundStyle(Paint.error) + changes }
        if let began = model.started(r) {
            if t.map({ model.status($0).phase == .starting }) == true { return Text("Starting") }
            let port = r.stray?.ports.first ?? t.flatMap { t in model.status(t).ports.first { $0 == t.port } ?? model.status(t).ports.first }
            return Text(model.isOlder(r) ? "Running older code" : "Running") + (port.map { Text(" on ") + bold(String($0)) } ?? Text(""))
                + Text(" for ") + bold(Model.span(Date().timeIntervalSince1970 - began)) + changes
        }
        guard let t else { return Text("Not running") }
        if t.kind == .script { return Text(model.says(r).isEmpty ? "It runs in a Terminal window, so its output appears there" : model.says(r) + ". It runs in a Terminal window") }
        if t.kind == .link { return Text(model.isApproved(t) ? "A link to a page or a file" : "\(model.says(r)). Check what it opens before you use it") }
        if !model.isApproved(t) { return Text(model.memory[t.id]?.approved == nil ? "New. Check what it runs before you start it" : "Changed. Check what it runs now before you start it") }
        return Text("Not running") + changes
    }

    @ViewBuilder private var facts: some View {
        let d = model.detail[entry.id], note = entry.commit.flatMap { model.notes[$0] }
        if entry.commit != nil {
            HStack(spacing: 12) {
                let subject = d?.subject ?? note?.subject ?? ""
                Text(subject).lineLimit(1).help(subject)
                Spacer(minLength: 0)
                Text((d?.date ?? note?.date).map(Model.age) ?? "").font(.small).fixedSize()
            }
            .frame(height: 20)
        }
        if entry.row?.tool?.kind == .link { path("", entry.row?.tool?.url ?? "") } else {
            let there = entry.row != nil || FileManager.default.fileExists(atPath: entry.id)
            let far = distance(d, there)
            if there || !far.isEmpty || d == nil { path(far, there ? tilde(entry.row?.dir ?? entry.id) : "") }
        }
    }

    /// "63 commits past main, in " before the folder, or a whole sentence where there is no folder yet.
    private func distance(_ d: VersionDetail?, _ there: Bool) -> String {
        guard let d, let usual = d.usual else { return "" }
        let end = there ? ", in " : ""
        func count(_ n: Int) -> String { "\(n) commit\(n == 1 ? "" : "s")" }
        if entry.name == usual || (single && entry.row.flatMap(model.version)?.isMain == true) { return there ? "In " : "" }
        if d.past == 0, d.behind == 0 { return "The same as \(usual)\(end)" }
        if d.past == 0 { return "\(count(d.behind)) behind \(usual)\(end)" }
        return "\(count(d.past)) past \(usual)\(d.behind > 0 && !tight ? " and \(d.behind) behind" : "")\(end)"
    }
    private func path(_ before: String, _ path: String) -> some View {
        HStack(spacing: 0) {
            Text(before).fixedSize()
            Text(path).lineLimit(1).truncationMode(.head).textSelection(.enabled).help(path)
        }
        .frame(height: 20)
    }
}
