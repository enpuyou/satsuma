import Foundation
// Starts and stops real processes in a temporary folder. Run with ./test.sh.
setbuf(stdout, nil)
var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok    \(what)" : "FAIL  \(what)"); if !ok { failures += 1 } }
let work = Store.root.appendingPathComponent("project"), engine = Engine()
try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
Store.prepare()

func tool(_ id: String, _ command: String, port: Int? = nil) -> Tool {
    var t = Tool(id: id, name: id); t.dir = work.path; t.command = command; t.port = port; return t
}
func wait(_ list: [Tool], _ id: String, _ seconds: Double = 8, until ok: (Status) -> Bool) -> Status {
    let end = Date().addingTimeInterval(seconds)
    while true {
        let s = engine.scan(list).status[id] ?? Status()
        if ok(s) || Date() > end { return s }
        usleep(150_000)
    }
}
func pids(_ marker: String) -> [String] {
    System.run("/usr/bin/pgrep", ["-f", marker]).split(separator: "\n").map(String.init)
}
let serve = "python3 -m http.server %d --bind 127.0.0.1"
func server(_ p: Int) -> String { serve.replacingOccurrences(of: "%d", with: "\(p)") }

// Start, find the port, refuse a second start, stop.
let web = tool("web", server(18431), port: 18431)
try engine.start(web)
var s = wait([web], "web") { $0.phase == .running }
check(s.phase == .running && s.ports == [18431], "a server starts and its port is found")
check(s.memory > 0, "memory use is measured")
check((try? engine.start(web)) == nil, "a second start is refused")
check(Engine().scan([web]).status["web"]?.phase == .running, "a fresh Satsuma recognises it as running")

// Two servers under one command, as with `make -j`.
let pair = tool("pair", "\(server(18432)) & \(server(18433)) & wait")
try engine.start(pair)
s = wait([pair], "pair") { $0.ports.count == 2 }
check(s.ports == [18432, 18433], "every port of a multi-process app is found")
try engine.stop(pair)
check(pids("http.server 1843[23]").isEmpty, "stopping takes down every child process")
check(engine.scan([pair]).status["pair"] == nil, "a stopped app shows as stopped, not failed")

// Port clash: the message names the app holding it.
let clash = tool("clash", server(18431), port: 18431)
try engine.start(clash)
s = wait([web, clash], "clash") { if case .failed = $0.phase { return true }; return false }
check(s.phase == .failed("Port 18431 is in use") && s.holder?.tool == "web" && s.holder?.name == "web", "a port clash names the other app")
check(Store.tail("clash").contains("Address already in use"), "the log keeps the app's own error")
try engine.stop(web)
check(pids("http.server 18431").isEmpty, "the server is gone after stop")

// Crash, clean exit, missing folder.
let crash = tool("crash", "echo broken; exit 3")
try engine.start(crash)
s = wait([crash], "crash") { if case .failed = $0.phase { return true }; return false }
check(s.phase == .failed("Stopped with code 3") && s.code == 3, "a crash reports its exit code")
let done = tool("done", "true")
try engine.start(done); usleep(500_000); _ = engine.scan([done])
check(engine.scan([done]).status["done"] == nil, "a clean exit is not a failure")
var lost = tool("lost", "true"); lost.dir = "/no/such/folder"
check((try? engine.start(lost)) == nil, "a missing folder is refused")

// A port held by a program that isn't in the list.
let foreign = Process(); foreign.executableURL = URL(fileURLWithPath: "/usr/bin/env")
foreign.arguments = ["python3", "-m", "http.server", "18434", "--bind", "127.0.0.1"]; foreign.currentDirectoryURL = work
foreign.standardOutput = FileHandle.nullDevice; foreign.standardError = FileHandle.nullDevice
try foreign.run()
while !System.listeners().values.contains(where: { $0.contains(18434) }) { usleep(100_000) }
let blocked = tool("blocked", server(18434), port: 18434)
try engine.start(blocked)
s = wait([blocked], "blocked") { $0.holder != nil }
check(s.holder?.tool == nil && s.holder?.outside?.pid == foreign.processIdentifier, "a port held by another program names that program")
if let o = s.holder?.outside { try engine.stop(o) }
check(Engine.waitUntilFree(18434) && !foreign.isRunning, "it can be stopped, and the port comes free")

// Something that ignores the polite request.
let stubborn = tool("stubborn", "trap '' TERM; while true; do sleep 1; done")
try engine.start(stubborn); usleep(500_000)
let began = Date(), forced = try engine.stop(stubborn)
check(engine.scan([stubborn]).status["stubborn"] == nil && Date().timeIntervalSince(began) < 9 && forced, "an app that ignores SIGTERM is forced to stop")

// A recycled process number must never be mistaken for ours.
let bystander = Process(); bystander.executableURL = URL(fileURLWithPath: "/bin/sleep"); bystander.arguments = ["60"]
try bystander.run()
let stale = tool("stale", "true")
try Engine.write(Record(pid: bystander.processIdentifier, started: 1, boot: System.bootTime), "stale")
try engine.stop(stale)
check(bystander.isRunning, "a stale record never stops an unrelated process")
bystander.terminate()

// Config.
try Data(#"[{"name":"My App","command":"npm run dev"},{"name":"Docs","kind":"link","url":"https://example.com"}]"#.utf8).write(to: Store.config)
let loaded = try Store.load()
check(loaded.map(\.id) == ["my-app", "docs"], "a short hand-written config loads")
try Data("[{".utf8).write(to: Store.config)
check((try? Store.load()) == nil, "broken JSON is reported rather than treated as empty")
check(suggestions(work.path, taken: []).isEmpty, "an empty folder gives no suggestions")
try Data(#"{"scripts":{"dev":"next dev -p 3030"}}"#.utf8).write(to: work.appendingPathComponent("package.json"))
check(suggestions(work.path, taken: []) == [Suggestion(command: "npm run dev", port: 3030)], "package.json gives a command and port")

// Changing the list: undo, unknown fields, two writers, approval.
try Data(#"[{"name":"My App","command":"npm run dev","note":"keep me"}]"#.utf8).write(to: Store.config)
Store.adoptExisting()
var one = try Store.load()[0]
check(Store.isApproved(one, Store.memory()), "apps already listed when approval arrives are approved")
try Store.edit { $0[0].name = "Renamed"; $0[0].hidden = true }
check(try String(contentsOf: Store.config, encoding: .utf8).contains("keep me"), "fields Satsuma doesn't know are kept")
one = try Store.load()[0]
check(one.id == "my-app" && Store.isApproved(one, Store.memory()), "renaming or hiding needs no approval")
try Store.edit { $0[0].command = "rm -rf nothing" }
check(!Store.isApproved(try Store.load()[0], Store.memory()), "a changed command needs approval")
try Store.undo()
check(try Store.load()[0].command == "npm run dev" && Store.isApproved(try Store.load()[0], Store.memory()), "undo puts the list back, still approved")
DispatchQueue.concurrentPerform(iterations: 20) { n in try? Store.edit { $0.append(Tool(id: "n\(n)", name: "n\(n)")) } }
check(try Store.load().count == 21, "twenty changes at once all survive")
check((try? Store.edit { $0.append(Tool(id: "n1", name: "twin")) }) == nil, "two apps can't share an id")
try Data("[\n{\"name\": \"a\"},\n{oops}\n]".utf8).write(to: Store.config)
do { _ = try Store.load(); check(false, "a broken list is reported") }
catch { check(error.localizedDescription == "The app list has a mistake on line 3.", "a broken list says which line: \(error.localizedDescription)") }
check((try? Store.edit { $0 = [] }) == nil, "a broken list is never overwritten")
check(isWorktree("/x/.claude/worktrees/a") && !isWorktree(work.path), "temporary worktrees are recognised")

// Versions and icons, in a real Git project with a second copy.
let home = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".satsuma-test-\(getpid())")
let main = home.appendingPathComponent("app").path, copy = home.appendingPathComponent("copy").path
try FileManager.default.createDirectory(atPath: main + "/web", withIntermediateDirectories: true)
func git(_ args: String...) { _ = System.run("/usr/bin/git", ["-C", main, "-c", "user.name=t", "-c", "user.email=t@example.com"] + args) }
git("init", "-b", "main"); try Data("x".utf8).write(to: URL(fileURLWithPath: main + "/a.txt"))
git("add", "."); git("commit", "-m", "First"); git("worktree", "add", "-b", "feature/two", copy)
let one1 = Version.of(main + "/web"), two = Version.of(copy)
check(one1?.name == "main" && two?.name == "feature/two" && one1?.project == two?.project && one1?.root != two?.root, "each copy knows its branch, and that they are one project")
check(one1?.isMain == true && two?.isMain == false, "and whether that is the usual one")
check(one1?.commit.count == 40, "and its commit")
git("pack-refs", "--all")
check(Version.of(copy)?.commit == two?.commit, "a packed branch is still read")
try Data("y".utf8).write(to: URL(fileURLWithPath: main + "/a.txt"))
try Data("print(1)".utf8).write(to: URL(fileURLWithPath: main + "/app.py")); git("add", "app.py")
let coded = CodeAge.changed(main, command: "python3 app.py") ?? 0
check(abs(coded - Date().timeIntervalSince1970) < 10, "it knows when the code last changed")
check(CodeAge.changed(main, command: "npm run dev") == nil && CodeAge.changed(copy, command: "python3 a.py") == nil, "but not for servers that reload, or without any code")
git("reset", "app.py")
let detail = VersionDetail.of(main)
check(detail?.subject == "First" && detail?.changed == 1 && detail?.release == nil, "details name the commit and count unsaved changes")
git("checkout", "--detach")
check(Version.of(main)?.branch == nil && Version.of(main)?.name.count == 7, "a single commit goes by its short number")
check(Version.of(work.path) == nil, "a folder without Git has no version")

func listed(_ id: String, _ port: Int) -> Tool { var t = Tool(id: id, name: id); t.dir = main; t.command = server(port); t.port = port; return t }
let twin = Process(); twin.executableURL = foreign.executableURL
twin.arguments = ["python3", "-m", "http.server", "18436", "--bind", "127.0.0.1"]; twin.currentDirectoryURL = URL(fileURLWithPath: copy)
twin.standardOutput = FileHandle.nullDevice; twin.standardError = FileHandle.nullDevice
try twin.run()
while !System.listeners().values.contains(where: { $0.contains(18436) }) { usleep(100_000) }
let seen = engine.scan([listed("site", 18436)])
let other = seen.outside.first { $0.pid == twin.processIdentifier }
check(other?.parent == "site" && other?.version?.name == "feature/two", "a second copy is recognised as another version of the app")
check(seen.status["site"] == nil, "even on the app's own port, it isn't mistaken for the app")
let beside = engine.scan([listed("site", 1), { var t = listed("same", 2); t.dir = copy; return t }()]).outside.first { $0.pid == twin.processIdentifier }
check(beside?.parent == "site", "a server beside an app in the same folder isn't a version of that one")
twin.terminate(); twin.waitUntilExit()

var base = listed("site", 8770); base.command = ".venv/bin/python app.py"; base.env = ["APP_PORT": "8770", "SIZE": "18770"]; base.dir = main + "/web"
let second = base.version(Copy(id: "site@copy", root: copy, port: 8801))
check(second.path == copy + "/web" && second.env == ["APP_PORT": "8801", "SIZE": "18770"] && second.copyOf == "site", "another version runs from its own folder, on its own port")
base.env = nil
check(base.version(Copy(id: "site@copy", root: copy, port: 8801)).env == ["PORT": "8801"], "and is told its port when nothing else says it")
base.dir = main
check(Choice.of(base).allSatisfy { !$0.ready } && Choice.of(base).filter { $0.kind == .folder }.count == 2, "a version without its Python environment is marked")

// Copies that haven't run for a week.
git("add", "."); git("commit", "-m", "Before copies")
func shell(_ dir: String, _ line: String) { _ = System.run("/bin/zsh", ["-c", "cd " + shellQuote(dir) + " && " + line]) }
shell(main, "git checkout -q -B main; git config user.name t; git config user.email t@t; mkdir -p .venv; echo keep > .venv/lib; printf '.venv/\\n__pycache__/\\nout/\\n' > .gitignore; git add .gitignore; git commit -qm ignore; git checkout -q -b side; for i in 1 2 3 4 5 6 7 8; do git tag c$i; done")
let app = listed("site", 1), names = (1...8).map { "c\($0)" }
let made = try names.map { try Made.prepare(app, $0) }
check(Made.clean().isEmpty, "a copy that was just made stays")
let old = Date().addingTimeInterval(-8 * 86_400)
shell(made[1], "echo x >> app.py"); shell(made[2], "echo x > new.txt"); shell(made[3], "mkdir out; echo x > out/result.csv")
shell(made[4], "git commit -q --allow-empty -m mine"); shell(made[5], "git checkout -q -b own")
shell(made[0], "mkdir __pycache__; echo x > __pycache__/a.pyc")
let sleeper = Process(); sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep"); sleeper.arguments = ["60"]; sleeper.currentDirectoryURL = URL(fileURLWithPath: made[6])
try sleeper.run(); usleep(200_000)
for r in made.dropLast() { Made.used(r, old) }
Made.used(made[7], Date().addingTimeInterval(-6 * 86_400)); Made.used(copy, old)
let gone = Made.clean()
func there(_ i: Int) -> Bool { FileManager.default.fileExists(atPath: made[i] + "/app.py") }
check(gone == [made[0]] && !there(0), "a copy unused for a week is removed")
check(FileManager.default.fileExists(atPath: main + "/.venv/lib"), "the packages it borrowed are not")
check(there(1) && there(2) && there(3), "one with a change, a new file or something the app saved stays")
check(there(4) && there(5), "so does one with a commit or a branch of its own")
check((try? FileManager.default.destinationOfSymbolicLink(atPath: made[1] + "/.venv")) != nil, "and it can still run")
check(there(6), "one that is running stays"); check(there(7), "and one used within the week")
sleeper.terminate(); sleeper.waitUntilExit()
check(Made.clean().isEmpty && there(6), "after it stops, its week starts again")
check(FileManager.default.fileExists(atPath: copy + "/a.txt") && FileManager.default.fileExists(atPath: main + "/app.py"), "folders Satsuma didn't make are never touched")
check((try? Made.prepare(app, "c1")) == made[0] && there(0), "a removed copy is made again when it is wanted")
shell(main, "git checkout -q main; rm .gitignore")

func file(_ path: String) throws {
    let u = URL(fileURLWithPath: main + "/" + path)
    try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("icon".utf8).write(to: u)
}
try file("node_modules/x/icon.icns"); try file("web/iconography.png"); try file("docs/logo.png")
check(IconFile.find(main) == nil, "other people's icons and similar names are left alone")
try file("web/favicon.ico"); check(IconFile.find(main) == main + "/web/favicon.ico", "a favicon is found")
try file("web/icon.png"); check(IconFile.find(main) == main + "/web/icon.png", "an app icon is preferred")
var chosen = listed("site", 1)
chosen.icon = "none"; check(IconFile.of(chosen) == nil, "it can be turned off")
chosen.icon = "web/favicon.ico"; check(IconFile.of(chosen) == main + "/web/favicon.ico", "or chosen")
try? FileManager.default.removeItem(at: home)
print(failures == 0 ? "All passed" : "\(failures) failed"); exit(failures == 0 ? 0 : 1)
