import Foundation

let usage = """
Usage: satsuma <command>

  list                          every app, whether it is running, and its folder
  start | stop | restart <app>  start and restart wait until the app is ready, or say why it isn't
  logs <app>                    output of its latest run
  add <folder> [name] [options] add an app; without --command, Satsuma works out how to start it
  set <app> [options]           change an app
  remove <app>                  take an app off the list; its files stay
  undo                          put the list back as it was before the last change
  check                         look for missing folders, shared ports and apps waiting for approval

Options: --name <text>  --command <text>  --dir <folder>  --port <number|none>  --env KEY=value
         --kind <app|script|link>  --url <address|none>  --open <yes|no>  --hidden <yes|no>
         --icon <file|none|auto>

An app that is new, or whose command, folder, environment or address changed, has to be approved
once in the Satsuma window before it can start.
"""

/// The command line, for scripts and coding agents.
func runCLI(_ args: [String]) -> Int32 {
    let engine = Engine()
    func say(_ s: String) { print(s) }
    do {
        guard args[0] != "help" else { say(usage); return 0 }
        Store.adoptExisting()
        if args[0] == "undo" { try Store.undo(); say("Put the list back as it was before the last change."); return 0 }
        let tools = try Store.load(), copies = Store.copies(tools, Store.memory()), all = tools + copies

        func find(_ list: [Tool]) throws -> Tool {
            guard args.count > 1 else { throw Failure("Name an app. See `satsuma list`.") }
            guard let t = list.first(where: { $0.id == args[1] || $0.id == slug(args[1]) || $0.name == args[1] }) else {
                throw Failure("There is no app called \(args[1]).")
            }
            return t
        }
        func describe(_ s: Status?) -> String {
            switch s?.phase ?? .stopped {
            case .stopped: return "stopped"
            case .starting: return "starting"
            case .running: return "running"
            case .stopping: return "stopping"
            case .outside(let o): return "running (started elsewhere, pid \(o.pid))"
            case .failed(let why): return "failed: \(why)" + (s?.holder.map { " by \($0.name)" } ?? "")
            }
        }
        func startServer(_ t: Tool) throws {
            guard t.kind == .server else { throw Failure("\(t.name) is a \(t.kind.rawValue). Open it from Satsuma.") }
            guard Store.isApproved(tools.first { $0.id == t.copyOf } ?? t, Store.memory()) else {
                throw Failure("\(t.name) is new or has changed. Click it in Satsuma to approve it first.")
            }
            if case .outside = engine.scan(all).status[t.id]?.phase { throw Failure("\(t.name) is already running.") }
            try engine.start(t)
            Store.touch(t.copyOf ?? t.id)
            // Wait to see how it went, so that whoever asked doesn't have to look again.
            let began = Date()
            while true {
                usleep(400_000)
                let s = engine.scan(all).status[t.id], waited = Date().timeIntervalSince(began)
                let lines = Store.tail(t.id).split(separator: "\n").suffix(15).joined(separator: "\n")
                let output = lines.isEmpty ? " It printed nothing." : " The end of its output:\n\(lines)"
                switch s?.phase ?? .stopped {
                case .failed: throw Failure("\(t.name) didn't stay up. \(describe(s).prefix(1).uppercased() + describe(s).dropFirst()).\(output)")
                case .stopped: throw Failure("\(t.name) ended by itself straight away.\(output)")
                case .running where t.port == nil ? waited > 2 : s!.ports.contains(t.port!) || waited > 20:
                    return say("started \(t.id)" + (address(t, s!).map { ", ready at \($0)" } ?? ""))
                default: break
                }
                if waited > 30 { return say("\(t.id) is running, but nothing has answered on port \(t.port ?? 0) after 30 seconds.\(output)") }
            }
        }
        func stopServer(_ t: Tool) throws {
            if case .outside(let o) = engine.scan(all).status[t.id]?.phase {
                throw Failure("\(t.name) was started elsewhere (pid \(o.pid)). Stop it from Satsuma.")
            }
            try engine.stop(t)
            say("stopped \(t.id)")
        }

        // MARK: Options

        func yes(_ v: String, _ flag: String) throws -> Bool {
            switch v { case "yes", "true": return true; case "no", "false": return false
            default: throw Failure("\(flag) takes yes or no.") }
        }
        func split(_ list: [String]) throws -> (plain: [String], options: [(String, String)]) {
            var plain: [String] = [], options: [(String, String)] = [], i = 0
            while i < list.count {
                if list[i].hasPrefix("--") {
                    guard i + 1 < list.count else { throw Failure("\(list[i]) needs a value.") }
                    options.append((list[i], list[i + 1])); i += 2
                } else { plain.append(list[i]); i += 1 }
            }
            return (plain, options)
        }
        func apply(_ options: [(String, String)], to t: inout Tool) throws {
            for (flag, v) in options {
                switch flag {
                case "--name":
                    guard !v.trimmingCharacters(in: .whitespaces).isEmpty else { throw Failure("The name can't be empty.") }
                    t.name = v
                case "--command": t.command = v
                case "--dir": t.dir = tilde(URL(fileURLWithPath: (v as NSString).expandingTildeInPath).standardizedFileURL.path)
                case "--url": t.url = v == "none" ? nil : v
                case "--icon": t.icon = v == "auto" ? nil : v
                case "--open": t.openWhenReady = try yes(v, flag)
                case "--hidden": t.hidden = try yes(v, flag) ? true : nil
                case "--port":
                    if v == "none" { t.port = nil; break }
                    guard let p = Int(v), (1...65535).contains(p) else { throw Failure("--port takes a number from 1 to 65535, or none.") }
                    t.port = p
                case "--kind":
                    guard let k = v == "app" ? .server : Kind(rawValue: v) else { throw Failure("--kind takes app, script or link.") }
                    t.kind = k
                case "--env":
                    guard let eq = v.firstIndex(of: "="), eq != v.startIndex else { throw Failure("--env takes KEY=value.") }
                    let value = String(v[v.index(after: eq)...])
                    t.env = t.env ?? [:]
                    t.env?[String(v[..<eq])] = value.isEmpty ? nil : value
                    if t.env?.isEmpty == true { t.env = nil }
                default: throw Failure("There is no option \(flag). See `satsuma help`.")
                }
            }
            if t.kind == .link {
                guard t.url?.isEmpty == false else { throw Failure("A link needs --url.") }
                return
            }
            guard !t.command.trimmingCharacters(in: .whitespaces).isEmpty else { throw Failure("\(t.name) needs --command.") }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: t.path, isDirectory: &isDir), isDir.boolValue else {
                throw Failure("The folder \(t.dir) doesn't exist.")
            }
            guard !isWorktree(t.path) else { throw Failure("\(t.dir) is a temporary worktree. Use the main project folder.") }
        }
        func sharing(_ t: Tool) -> String? {
            guard let p = t.port, let other = tools.first(where: { $0.id != t.id && $0.port == p }) else { return nil }
            return "Note: \(other.name) also uses port \(p), so only one of them can run at a time."
        }

        switch args[0] {
        case "list":
            let scan = engine.scan(all), memory = Store.memory()
            for t in all {
                let s = scan.status[t.id]
                let ports = (s?.ports ?? []).map { ":\($0)" }.joined(separator: " ")
                var state = t.kind == .server ? describe(s) : t.kind.rawValue
                if t.copyOf == nil, !Store.isApproved(t, memory) { state += ", waiting for approval" }
                if t.hidden == true { state += ", hidden" }
                let version = scan.versions[t.id].map { "on \($0.name)" } ?? ""
                say([t.id, t.name, state, ports, t.kind == .link ? t.url ?? "" : t.dir, version].joined(separator: "\t"))
            }
            for o in scan.outside {
                let what = o.parent.flatMap { id in tools.first { $0.id == id } }.map { "another copy of \($0.name)" } ?? "running"
                say(["(other)", "pid \(o.pid)", what, o.ports.map { ":\($0)" }.joined(separator: " "), tilde(o.dir),
                     o.version.map { "on \($0.name)" } ?? ""].joined(separator: "\t"))
            }
        case "start": try startServer(find(all))
        case "stop": try stopServer(find(all))
        case "restart":
            let t = try find(all)
            guard Store.isApproved(tools.first { $0.id == t.copyOf } ?? t, Store.memory()) else { throw Failure("\(t.name) has changed. Restart it from Satsuma to approve that first.") }
            try stopServer(t); try startServer(t)
        case "logs": say(Store.tail(try find(all).id))
        case "add":
            let (plain, options) = try split(Array(args.dropFirst()))
            var t = Tool(id: "", name: "")
            if let folder = plain.first {
                let dir = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath).standardizedFileURL.path
                t.dir = tilde(dir)
                t.name = plain.count > 1 ? plain[1] : (dir as NSString).lastPathComponent
                if !options.contains(where: { $0.0 == "--command" || $0.0 == "--url" }) {
                    guard let s = suggestions(dir, taken: Set(tools.compactMap(\.port))).first else {
                        throw Failure("Couldn't work out how to start \(tilde(dir)). Say how with --command.")
                    }
                    t.command = s.command; t.port = s.port; t.kind = s.kind
                }
            } else if !options.contains(where: { $0.0 == "--url" }) { throw Failure("Usage: satsuma add <folder> [name] [options]") }
            try apply(options, to: &t)
            guard !t.name.isEmpty else { throw Failure("Give it a --name.") }
            guard !tools.contains(where: { $0.id == slug(t.name) }) else {
                throw Failure("There is already an app called \(t.name). Change it with `satsuma set \(slug(t.name))`.")
            }
            t.id = slug(t.name)
            t.color = freeColor(tools)
            try Store.edit { $0.append(t) }
            Store.touch(t.id)
            say("added \(t.id): \(t.kind == .link ? t.url ?? "" : t.command)")
            sharing(t).map(say)
            if !Store.isApproved(t, Store.memory()) { say("It is waiting for approval: the user clicks it in Satsuma once.") }
        case "set":
            let old = try find(tools), (plain, options) = try split(Array(args.dropFirst(2)))
            guard plain.isEmpty, !options.isEmpty else { throw Failure("Usage: satsuma set <app> [options]. See `satsuma help`.") }
            var t = old
            try apply(options, to: &t)
            guard t != old else { say("\(t.id) is already set up that way."); return 0 }
            try Store.edit { list in
                guard let i = list.firstIndex(where: { $0.id == t.id }) else { throw Failure("\(t.name) is no longer in the list.") }
                try apply(options, to: &list[i])
            }
            say("changed \(t.id)")
            if t.port != old.port { sharing(t).map(say) }
            if engine.scan(all).status[t.id]?.isUp == true, t.spec != old.spec || t.port != old.port { say("It is still running the old way until it is restarted.") }
            if !Store.isApproved(t, Store.memory()) { say("It is waiting for approval: the user clicks it in Satsuma once.") }
        case "remove":
            let t = try find(tools)
            if engine.scan(all).status[t.id]?.isUp == true { throw Failure("\(t.name) is running. Stop it first.") }
            try Store.edit { $0.removeAll { $0.id == t.id } }
            say("removed \(t.id). Its files are untouched. `satsuma undo` brings it back.")
        case "check":
            let memory = Store.memory()
            var found: [String] = []
            for t in tools {
                if t.kind != .link, !FileManager.default.fileExists(atPath: t.path) { found.append("\(t.name): the folder \(t.dir) doesn't exist") }
                if !Store.isApproved(t, memory) { found.append("\(t.name): waiting for approval in Satsuma") }
            }
            for (port, list) in Dictionary(grouping: tools.filter { $0.port != nil }, by: { $0.port! }).sorted(by: { $0.key < $1.key }) where list.count > 1 {
                found.append("\(list.map(\.name).joined(separator: " and ")) share port \(port)")
            }
            say(found.isEmpty ? "Everything looks right." : found.joined(separator: "\n"))
        default:
            say(usage)
            return 2
        }
        return 0
    } catch {
        FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
        return 1
    }
}
