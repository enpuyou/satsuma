import Foundation
import Darwin

// MARK: - Configuration

enum Kind: String, Codable, CaseIterable {
    case server   // long-running; started and stopped here
    case script   // one-shot; runs in a Terminal window
    case link     // a web address or a file; nothing to run
}

struct Tool: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var kind: Kind = .server
    var dir: String = "~"
    var command: String = ""
    var port: Int?
    var url: String?
    var env: [String: String]?
    var openWhenReady: Bool?
    var color: Int?      // 0 to 9, a place in the palette
    var hidden: Bool?
    var icon: String?    // a file, or "none"; without it, Satsuma looks for one
    var copyOf: String?  // set for another version of an app; those are remembered, not listed

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, name, kind, dir, command, port, url, env, openWhenReady, color, hidden, icon
    }

    init(id: String, name: String) { self.id = id; self.name = name }

    // Everything except the name is optional, so a hand-written entry can be short.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        id = slug(try c.decodeIfPresent(String.self, forKey: .id) ?? name)
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .server
        dir = try c.decodeIfPresent(String.self, forKey: .dir) ?? "~"
        command = try c.decodeIfPresent(String.self, forKey: .command) ?? ""
        port = try c.decodeIfPresent(Int.self, forKey: .port)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        env = try c.decodeIfPresent([String: String].self, forKey: .env)
        openWhenReady = try c.decodeIfPresent(Bool.self, forKey: .openWhenReady)
        color = try c.decodeIfPresent(Int.self, forKey: .color)
        hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden)
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
    }

    /// Everything that decides what a click runs or opens. A change here needs the user's approval.
    var spec: Spec { Spec(kind: kind, dir: dir, command: command, env: env?.isEmpty == true ? nil : env, url: url) }
    /// Entries without a colour still get a steady one.
    var shade: Int { (color ?? id.utf8.reduce(0) { $0 + Int($1) }) % 10 }

    var path: String { (dir as NSString).expandingTildeInPath }
}

struct Spec: Codable, Equatable {
    var kind: Kind, dir: String, command: String, env: [String: String]?, url: String?
}

/// What Satsuma remembers about an app, kept apart from the list so that editing the list can't approve anything.
struct Memory: Codable, Equatable {
    var used: Double?
    var approved: Spec?
    var copies: [Copy]?    // other versions that have been run from here
}

/// What was running when Satsuma last looked, so it can offer to start it again after the Mac restarts.
struct Session: Codable, Equatable {
    struct Up: Codable, Equatable { var id: String; var root: String? = nil; var port: Int? = nil }   // with a root, another version of the app `id`
    var boot: String, up: [Up]
}

/// Another version of an app, in a folder of its own.
struct Copy: Codable, Equatable { var id: String, root: String, port: Int? }

extension Tool {
    /// The same app run from another version's folder, on that version's port.
    func version(_ c: Copy) -> Tool {
        var t = self
        t.id = c.id; t.copyOf = id; t.hidden = nil; t.port = c.port
        let base = Version.of(path)?.root ?? path
        t.dir = tilde(c.root + (path.hasPrefix(base) ? String(path.dropFirst(base.count)) : ""))
        guard let old = port, let new = c.port, old != new else { return t }
        func swap(_ s: String) -> String { s.replacingOccurrences(of: "(?<!\\d)\(old)(?!\\d)", with: String(new), options: .regularExpression) }
        t.command = swap(command); t.url = url.map(swap); t.env = env?.mapValues(swap)
        if t.command == command, t.env == env { t.env = (env ?? [:]).merging(["PORT": String(new)]) { _, port in port } }
        return t
    }
}

struct Failure: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

func slug(_ s: String) -> String {
    let mapped = s.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }
    let parts = String(mapped).split(separator: "-")
    return parts.isEmpty ? "app" : parts.joined(separator: "-")
}

func tilde(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }
func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

enum Store {
    static let root: URL = {
        if let p = ProcessInfo.processInfo.environment["SATSUMA_HOME"] { return URL(fileURLWithPath: p) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".satsuma")
    }()
    static var config: URL { root.appendingPathComponent("apps.json") }
    static func log(_ id: String) -> URL { root.appendingPathComponent("logs/\(id).log") }
    static func record(_ id: String) -> URL { root.appendingPathComponent("run/\(id).json") }

    static func prepare() {
        for d in ["logs", "run"] {
            try? FileManager.default.createDirectory(at: root.appendingPathComponent(d),
                withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
    }

    static func load() throws -> [Tool] {
        guard FileManager.default.fileExists(atPath: config.path) else { return [] }
        do {
            let tools = try JSONDecoder().decode([Tool].self, from: Data(contentsOf: config))
            var seen = Set<String>()
            for t in tools where !seen.insert(t.id).inserted { throw Failure("Two apps in the list share the id “\(t.id)”.") }
            return tools
        } catch let e as Failure {
            throw e
        } catch {
            if let line = brokenLine() { throw Failure("The app list has a mistake on line \(line).") }
            throw Failure("The app list has an entry that can't be read.")
        }
    }

    private static func brokenLine() -> Int? {
        do { _ = try JSONSerialization.jsonObject(with: Data(contentsOf: config)); return nil } catch {
            let text = (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String ?? ""
            guard let r = text.range(of: "line \\d+", options: .regularExpression) else { return nil }
            return Int(text[r].dropFirst(5))
        }
    }

    // The app and the command line can both change the list, so every change locks it and starts from what is on disk.
    private static func locked<T>(_ body: () throws -> T) rethrows -> T {
        prepare()
        let fd = Darwin.open(root.appendingPathComponent("lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        flock(fd, LOCK_EX)
        defer { flock(fd, LOCK_UN); close(fd) }
        return try body()
    }

    static var previous: URL { root.appendingPathComponent("apps.previous.json") }

    static func edit(_ change: (inout [Tool]) throws -> Void) throws {
        try locked {
            let before = try load()
            var after = before
            try change(&after)
            guard after != before else { return }
            guard Set(after.map(\.id)).count == after.count else { throw Failure("Two apps can't share an id.") }
            let old = (try? Data(contentsOf: config)) ?? Data("[]".utf8)
            try encode(after, keeping: old).write(to: config, options: .atomic)
            try old.write(to: previous, options: .atomic)
        }
    }

    /// Puts the list back as it was before the last change. Running it again brings the change back.
    static func undo() throws {
        try locked {
            guard let old = try? Data(contentsOf: previous) else { throw Failure("There is nothing to undo.") }
            let now = (try? Data(contentsOf: config)) ?? Data("[]".utf8)
            try old.write(to: config, options: .atomic)
            try now.write(to: previous, options: .atomic)
        }
    }

    /// Fields that Satsuma doesn't know are kept as they were.
    private static func encode(_ tools: [Tool], keeping old: Data) throws -> Data {
        let raw = (try? JSONSerialization.jsonObject(with: old)) as? [[String: Any]] ?? []
        let known = Set(Tool.CodingKeys.allCases.map(\.rawValue))
        let rows = try tools.map { t -> [String: Any] in
            var d = try JSONSerialization.jsonObject(with: JSONEncoder().encode(t)) as? [String: Any] ?? [:]
            let mine = raw.first { slug($0["id"] as? String ?? $0["name"] as? String ?? "") == t.id } ?? [:]
            for (k, v) in mine where !known.contains(k) { d[k] = v }
            return d
        }
        return try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    // MARK: Memory

    private static var memoryFile: URL { root.appendingPathComponent("memory.json") }

    static func memory() -> [String: Memory] {
        (try? Data(contentsOf: memoryFile)).flatMap { try? JSONDecoder().decode([String: Memory].self, from: $0) } ?? [:]
    }

    static func remember(_ change: (inout [String: Memory]) -> Void) throws {
        try locked {
            var m = memory()
            change(&m)
            try JSONEncoder().encode(m).write(to: memoryFile, options: .atomic)
        }
    }

    /// Apps already in the list when approval first arrives count as approved.
    static func adoptExisting() {
        guard !FileManager.default.fileExists(atPath: memoryFile.path), let tools = try? load() else { return }
        try? remember { m in for t in tools { m[t.id] = Memory(approved: t.spec) } }
    }

    private static var sessionFile: URL { root.appendingPathComponent("session.json") }
    static func session() -> Session? { (try? Data(contentsOf: sessionFile)).flatMap { try? JSONDecoder().decode(Session.self, from: $0) } }
    static func save(_ s: Session) { try? JSONEncoder().encode(s).write(to: sessionFile, options: .atomic) }

    static func touch(_ id: String, _ time: Double = Date().timeIntervalSince1970) { try? remember { $0[id, default: Memory()].used = time } }
    static func approve(_ t: Tool) throws { try remember { $0[t.id, default: Memory()].approved = t.spec } }
    static func isApproved(_ t: Tool, _ m: [String: Memory]) -> Bool { m[t.id]?.approved == t.spec }

    /// The other versions that belong to the apps in the list, leaving out any whose folder is gone.
    static func copies(_ tools: [Tool], _ m: [String: Memory]) -> [Tool] {
        tools.filter { $0.kind == .server }.flatMap { t in
            (m[t.id]?.copies ?? []).filter { FileManager.default.fileExists(atPath: $0.root) }.map(t.version)
        }
    }
    /// The versions whose copy was removed after a week without use. They can be started again, or taken off the list.
    static func cleaned(_ tools: [Tool], _ m: [String: Memory]) -> [(tool: Tool, root: String)] {
        tools.filter { $0.kind == .server }.flatMap { t in
            (m[t.id]?.copies ?? []).filter { $0.root.hasPrefix(Made.home + "/") && !FileManager.default.fileExists(atPath: $0.root) }.map { (t.version($0), $0.root) }
        }
    }
    /// Remembers a version, and returns what it is called here.
    static func keep(_ id: String, root: String, port: Int?) throws -> String {
        var name = ""
        try remember { m in
            var list = m[id]?.copies ?? []
            if let i = list.firstIndex(where: { $0.root == root }) { name = list[i].id; list[i].port = port ?? list[i].port } else {
                let base = id + "@" + slug((root as NSString).lastPathComponent)
                var n = 2
                name = base
                while list.contains(where: { $0.id == name }) { name = "\(base)-\(n)"; n += 1 }
                list.append(Copy(id: name, root: root, port: port))
            }
            m[id, default: Memory()].copies = list
        }
        return name
    }
    static func drop(_ t: Tool) throws {
        guard let id = t.copyOf else { return }
        try remember { $0[id]?.copies?.removeAll { $0.id == t.id } }
    }

    static func tail(_ id: String, bytes: UInt64 = 24_000) -> String {
        guard let h = try? FileHandle(forReadingFrom: log(id)) else { return "" }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > bytes ? size - bytes : 0)
        let text = String(decoding: (try? h.readToEnd()) ?? Data(), as: UTF8.self)
        return text.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression)
    }
}

// MARK: - Reading the process table

struct Proc: Hashable {
    let pid: pid_t, parent: pid_t, group: pid_t
    let started: Double
    let zombie: Bool
}

enum System {
    static func processes() -> [pid_t: Proc] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(bitPattern: getuid())]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0 else { return [:] }
        size += size / 4
        var list = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride)
        size = list.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &list, &size, nil, 0) == 0 else { return [:] }
        var out: [pid_t: Proc] = [:]
        for k in list.prefix(size / MemoryLayout<kinfo_proc>.stride) {
            let t = k.kp_proc.p_un.__p_starttime
            out[k.kp_proc.p_pid] = Proc(pid: k.kp_proc.p_pid, parent: k.kp_eproc.e_ppid, group: k.kp_eproc.e_pgid,
                started: Double(t.tv_sec) + Double(t.tv_usec) / 1e6, zombie: Int32(k.kp_proc.p_stat) == SZOMB)
        }
        return out
    }

    static let bootTime: Int = {
        var t = timeval(), n = MemoryLayout<timeval>.size
        sysctlbyname("kern.boottime", &t, &n, nil, 0)
        return t.tv_sec
    }()

    /// Different after every restart of the Mac.
    static let bootID: String = {
        var text = [CChar](repeating: 0, count: 64), n = 64
        return sysctlbyname("kern.bootsessionuuid", &text, &n, nil, 0) == 0 ? String(cString: text) : String(bootTime)
    }()

    /// Listening TCP ports by process.
    static func listeners() -> [pid_t: Set<Int>] {
        var out: [pid_t: Set<Int>] = [:], pid: pid_t = 0
        for line in run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpn"]).split(separator: "\n") {
            if line.first == "p" { pid = pid_t(line.dropFirst()) ?? 0 }
            else if line.first == "n", let p = line.split(separator: ":").last.flatMap({ Int($0) }) {
                out[pid, default: []].insert(p)
            }
        }
        return out
    }

    static func cwd(_ pid: pid_t) -> String? {
        var i = proc_vnodepathinfo()
        let n = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &i, n) == n else { return nil }
        return withUnsafeBytes(of: &i.pvi_cdir.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
    }

    static func executable(_ pid: pid_t) -> String {
        var b = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &b, 4096) > 0 ? String(cString: b) : ""
    }

    static func arguments(_ pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var b = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &b, &size, nil, 0) == 0, size > 4 else { return [] }
        let argc = Int(b.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        var i = 4
        while i < size, b[i] != 0 { i += 1 }
        while i < size, b[i] == 0 { i += 1 }
        var args: [String] = []
        while args.count < argc, i < size {
            let s = i
            while i < size, b[i] != 0 { i += 1 }
            args.append(String(decoding: b[s..<i], as: UTF8.self))
            i += 1
        }
        return args
    }

    private static let tick: Double = {
        var t = mach_timebase_info_data_t(); mach_timebase_info(&t)
        return Double(t.numer) / Double(t.denom) / 1e9
    }()

    static func usage(_ pid: pid_t) -> (cpu: Double, memory: UInt64) {
        var r = rusage_info_v2()
        let ok = withUnsafeMutablePointer(to: &r) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        return ok == 0 ? (Double(r.ri_user_time + r.ri_system_time) * tick, r.ri_phys_footprint) : (0, 0)
    }

    /// Runs a short command and returns its output, giving up after `timeout` seconds.
    static func run(_ path: String, _ args: [String], env: [String: String]? = nil, timeout: Double = 10) -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        if let env { p.environment = env }
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let timer = DispatchWorkItem { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        timer.cancel()
        return String(decoding: data, as: UTF8.self)
    }

    /// The environment of a normal terminal, so nvm, Homebrew, uv and pyenv are found.
    static let shellEnvironment: [String: String] = {
        let now = ProcessInfo.processInfo.environment
        var base: [String: String] = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "TERM": "xterm-256color", "LANG": "en_US.UTF-8"]
        for k in ["HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "SSH_AUTH_SOCK"] { base[k] = now[k] }
        let mark = "--satsuma-env--"
        let raw = run("/bin/zsh", ["-lic", "printf '%s' '\(mark)'; /usr/bin/env -0"], env: base)
        var out = base
        if let r = raw.range(of: mark) {
            for pair in raw[r.upperBound...].split(separator: "\0") {
                if let eq = pair.firstIndex(of: "=") { out[String(pair[..<eq])] = String(pair[pair.index(after: eq)...]) }
            }
        } else {
            out["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + base["PATH"]!
        }
        for k in ["PWD", "OLDPWD", "SHLVL", "_"] { out[k] = nil }
        return out
    }()
}

// MARK: - Starting and stopping

/// Written when an app starts, so it can be recognised after Satsuma is quit and reopened.
struct Record: Codable {
    var pid: pid_t
    var started: Double
    var boot: Int
    var stopping = false
    var exit: Int32?
}

struct Outside: Identifiable, Equatable {
    let pid: pid_t
    let started: Double
    let ports: [Int]
    let dir: String
    let command: String
    var version: Version?
    var parent: String?    // the listed app that this is another copy of
    var memory: UInt64 = 0
    var id: pid_t { pid }
}

/// Whatever is using a port that an app needs.
struct Holder: Equatable { var port: Int, name: String, tool: String?, outside: Outside? }

enum Phase: Equatable { case stopped, starting, running, stopping, outside(Outside), failed(String) }

struct Status: Equatable {
    var phase: Phase = .stopped
    var ports: [Int] = []
    var cpu: Double = 0
    var memory: UInt64 = 0
    var since: Date?
    var code: Int32?       // how it ended, when it failed
    var holder: Holder?    // what has its port, when that is why it failed

    var isUp: Bool {
        switch phase { case .starting, .running, .stopping, .outside: return true; default: return false }
    }
}

struct Scan: Equatable {
    var status: [String: Status] = [:], outside: [Outside] = []
    var versions: [String: Version] = [:]   // by app
}

final class Engine {
    static var within: String?   // the tests look for servers only in folders of their own, not at the real ones
    private let lock = NSLock()
    private var lastCPU: [String: (time: Double, at: Date)] = [:]

    static func readRecord(_ id: String) -> Record? {
        (try? Data(contentsOf: Store.record(id))).flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
    }
    static func write(_ r: Record, _ id: String) throws {
        try JSONEncoder().encode(r).write(to: Store.record(id), options: .atomic)
    }
    static func forget(_ id: String) { try? FileManager.default.removeItem(at: Store.record(id)) }

    /// Every live process belonging to a record: its process group plus anything descended from it.
    static func members(_ r: Record, _ table: [pid_t: Proc]) -> [Proc] {
        guard r.boot == System.bootTime else { return [] }
        // The same number with a different start time is an unrelated process that reused it. While any
        // group member survives, the kernel does not hand the group's number out again.
        if let leader = table[r.pid], abs(leader.started - r.started) > 0.01 { return [] }
        var found = Set(table.values.filter { $0.group == r.pid || $0.pid == r.pid }.map(\.pid))
        addDescendants(&found, table)
        return found.compactMap { table[$0] }.filter { !$0.zombie }
    }

    private static func addDescendants(_ found: inout Set<pid_t>, _ table: [pid_t: Proc]) {
        var grew = true
        while grew {
            grew = false
            for p in table.values where !found.contains(p.pid) && found.contains(p.parent) {
                found.insert(p.pid); grew = true
            }
        }
    }

    func start(_ t: Tool) throws {
        lock.lock(); defer { lock.unlock() }
        Store.prepare()
        if let r = Engine.readRecord(t.id), !Engine.members(r, System.processes()).isEmpty {
            throw Failure("\(t.name) is already running.")
        }
        guard !t.command.trimmingCharacters(in: .whitespaces).isEmpty else { throw Failure("\(t.name) has no start command.") }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: t.path, isDirectory: &isDir), isDir.boolValue else {
            throw Failure("The folder \(t.dir) doesn't exist.")
        }

        if t.copyOf != nil, let root = Version.of(t.path)?.root { Made.used(root) }
        let log = Store.log(t.id), old = log.deletingPathExtension().appendingPathExtension("previous.log")
        try? FileManager.default.removeItem(at: old)
        try? FileManager.default.moveItem(at: log, to: old)

        var env = System.shellEnvironment
        env["PYTHONUNBUFFERED"] = "1"   // otherwise Python's output reaches the log only in large blocks
        env.merge(t.env ?? [:]) { _, mine in mine }

        var files: posix_spawn_file_actions_t?, attr: posix_spawnattr_t?
        posix_spawn_file_actions_init(&files); posix_spawnattr_init(&attr)
        defer { posix_spawn_file_actions_destroy(&files); posix_spawnattr_destroy(&attr) }
        posix_spawn_file_actions_addopen(&files, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&files, 1, log.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        posix_spawn_file_actions_adddup2(&files, 1, 2)
        posix_spawn_file_actions_addchdir_np(&files, t.path)
        var none = sigset_t(), all = sigset_t()
        sigemptyset(&none); sigfillset(&all)
        posix_spawnattr_setsigmask(&attr, &none)
        posix_spawnattr_setsigdefault(&attr, &all)
        // Its own session: it outlives Satsuma, and one signal reaches the whole group.
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT
            | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))

        var argv: [UnsafeMutablePointer<CChar>?] = (["/bin/zsh", "-c", t.command] as [String]).map { strdup($0) } + [nil]
        var envp: [UnsafeMutablePointer<CChar>?] = env.map { strdup("\($0)=\($1)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var pid: pid_t = 0
        let err = posix_spawn(&pid, "/bin/zsh", &files, &attr, &argv, &envp)
        guard err == 0 else { throw Failure("Couldn't start \(t.name): \(String(cString: strerror(err))).") }

        let began = System.processes()[pid]?.started ?? Date().timeIntervalSince1970
        do { try Engine.write(Record(pid: pid, started: began, boot: System.bootTime), t.id) }
        catch { kill(-pid, SIGKILL); throw error }   // without a record it could never be stopped from here
    }

    /// Asks everything to quit, waits, then forces whatever is left and says so. Blocks for up to about 8 seconds.
    @discardableResult func stop(_ t: Tool) throws -> Bool {
        lock.lock()
        guard var r = Engine.readRecord(t.id) else { lock.unlock(); return false }
        r.stopping = true
        try? Engine.write(r, t.id)
        lock.unlock()
        let forced = try Engine.terminate { Engine.members(r, $0) }
        lock.lock(); defer { lock.unlock() }
        waitpid(r.pid, nil, WNOHANG)
        Engine.forget(t.id)
        return forced
    }

    @discardableResult func stop(_ o: Outside) throws -> Bool {
        try Engine.terminate { table in
            guard let p = table[o.pid], abs(p.started - o.started) < 0.01 else { return [] }
            var found: Set<pid_t> = [o.pid]
            Engine.addDescendants(&found, table)
            return found.compactMap { table[$0] }.filter { !$0.zombie }
        }
    }

    private static func terminate(_ alive: ([pid_t: Proc]) -> [Proc]) throws -> Bool {
        // Remember what was there: once a parent exits, its children can no longer be found through it.
        var targets = Set(alive(System.processes()))
        func left() -> [Proc] {
            let now = System.processes()
            targets.formUnion(alive(now))
            return targets.filter { p in now[p.pid].map { $0.started == p.started && !$0.zombie } ?? false }
        }
        func wait(_ seconds: Double) -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { if left().isEmpty { return true }; usleep(100_000) }
            return left().isEmpty
        }
        left().forEach { kill($0.pid, SIGTERM) }
        if wait(6) { return false }
        left().forEach { kill($0.pid, SIGKILL) }
        if !wait(2) { throw Failure("Some processes would not stop: \(left().map { String($0.pid) }.joined(separator: ", ")).") }
        return true
    }

    /// Waits for a port to be let go, which can take a moment after its program has quit.
    static func waitUntilFree(_ port: Int, seconds: Double = 6) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while System.listeners().values.contains(where: { $0.contains(port) }) {
            if Date() > end { return false }
            usleep(200_000)
        }
        return true
    }

    func scan(_ tools: [Tool]) -> Scan {
        lock.lock(); defer { lock.unlock() }
        var out = Scan(), owned = Set<pid_t>(), exited: [(Tool, Record)] = []
        let ports = System.listeners(), table = System.processes()
        for t in tools where t.kind != .link { out.versions[t.id] = Version.of(t.path) }

        for t in tools {
            guard var r = Engine.readRecord(t.id) else { continue }
            let m = Engine.members(r, table)
            // After reading the table, so a process that dies in between is still caught, now or next time.
            var code: Int32 = 0
            if r.exit == nil, waitpid(r.pid, &code, WNOHANG) == r.pid {
                r.exit = (code & 0x7f) == 0 ? (code >> 8) & 0xff : 128 + (code & 0x7f)
                try? Engine.write(r, t.id)
            }
            if m.isEmpty { lastCPU[t.id] = nil; exited.append((t, r)); continue }
            owned.formUnion(m.map(\.pid))
            var s = Status(), cpu = 0.0
            s.since = Date(timeIntervalSince1970: r.started)
            s.ports = Set(m.flatMap { ports[$0.pid] ?? [] }).sorted()
            for p in m { let u = System.usage(p.pid); cpu += u.cpu; s.memory += u.memory }
            let now = Date()
            if let last = lastCPU[t.id], now.timeIntervalSince(last.at) > 0.2 {
                s.cpu = max(0, (cpu - last.time) / now.timeIntervalSince(last.at) * 100)
            }
            lastCPU[t.id] = (cpu, now)
            s.phase = r.stopping ? .stopping : (t.port != nil && s.ports.isEmpty) ? .starting : .running
            out.status[t.id] = s
        }

        let home = NSHomeDirectory()
        for (pid, open) in ports where !owned.contains(pid) {
            guard let p = table[pid], let dir = System.cwd(pid), dir.hasPrefix(Engine.within ?? home + "/"),
                  !dir.hasPrefix(home + "/Library/") else { continue }
            let exe = System.executable(pid)
            if exe.hasPrefix("/Applications/") || exe.hasPrefix("/System/") || exe.hasPrefix(home + "/Library/Application Support/")
                || (exe as NSString).lastPathComponent == "claude" || pid == getpid() { continue }
            let args = System.arguments(pid)
            var o = Outside(pid: pid, started: p.started, ports: open.sorted(), dir: dir, command: args.joined(separator: " "))
            o.version = Version.of(dir)
            o.memory = UInt64(System.usage(pid).memory)
            // One of our apps that was started some other way, such as from a terminal.
            // A version has its folder to itself, so there the port doesn't matter.
            if let t = tools.first(where: { t in t.kind == .server && t.port.map(open.contains) == true
                && (dir == t.path || dir.hasPrefix(t.path + "/")) && out.status[t.id] == nil
                && o.version?.root == out.versions[t.id]?.root })
                ?? tools.first(where: { t in t.copyOf != nil && out.status[t.id] == nil && o.version != nil && o.version?.root == out.versions[t.id]?.root }) {
                let u = System.usage(pid)
                out.status[t.id] = Status(phase: .outside(o), ports: o.ports, memory: u.memory,
                                          since: Date(timeIntervalSince1970: p.started))
            } else {
                // Another copy of a listed app: the same project, and if that isn't enough to tell, the same program.
                let same = tools.filter { t in t.kind == .server && t.copyOf == nil && o.version != nil && out.versions[t.id]?.project == o.version?.project
                    && out.versions[t.id]?.root != o.version?.root }   // a second server in the same folder isn't another version
                o.parent = (same.first { t in args.contains { $0.contains(".") && $0.count > 3 && t.command.contains(($0 as NSString).lastPathComponent) } } ?? same.first)?.id
                out.outside.append(o)
            }
        }
        out.outside.sort { ($0.dir, $0.pid) < ($1.dir, $1.pid) }

        for (t, r) in exited where out.status[t.id] == nil {
            if r.stopping || r.exit == 0 || r.boot != System.bootTime { Engine.forget(t.id); continue }
            var s = Status(phase: .failed(r.exit.map { "Stopped with code \($0)" } ?? "Stopped on its own"), code: r.exit)
            if let port = t.port, let pid = ports.first(where: { $0.value.contains(port) && !owned.contains($0.key) })?.key
                ?? ports.first(where: { $0.value.contains(port) })?.key {
                let app = tools.first { out.status[$0.id]?.ports.contains(port) == true }
                let program = System.executable(pid) as NSString
                let other = table[pid].map { Outside(pid: pid, started: $0.started, ports: [port], dir: System.cwd(pid) ?? "/",
                                                     command: System.arguments(pid).joined(separator: " ")) }
                s.phase = .failed("Port \(port) is in use")
                s.holder = Holder(port: port, name: app?.name ?? program.lastPathComponent, tool: app?.id, outside: app == nil ? other : nil)
            }
            out.status[t.id] = s
        }
        return out
    }
}

// MARK: - Opening things

func address(_ t: Tool, _ s: Status) -> String? {
    if let u = t.url, !u.isEmpty { return u }
    guard t.kind == .server else { return nil }
    let port = t.port.flatMap { s.ports.contains($0) ? $0 : nil } ?? s.ports.first
    return port.map { "http://localhost:\($0)" }
}

/// Scripts often ask questions, so they get a real Terminal window.
func terminalScript(_ t: Tool) throws -> URL {
    Store.prepare()
    let f = Store.root.appendingPathComponent("run/\(t.id).command")
    let exports = (t.env ?? [:]).map { "export \($0)=\(shellQuote($1))\n" }.joined()
    try "#!/bin/zsh -li\ncd \(shellQuote(t.path)) || exit 1\nclear\n\(exports)\(t.command)\n"
        .write(to: f, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f.path)
    return f
}

// MARK: - Guessing how to start a folder

struct Suggestion: Hashable { var command: String; var port: Int?; var kind: Kind = .server }

func suggestions(_ dir: String, taken: Set<Int>) -> [Suggestion] {
    let fm = FileManager.default
    func has(_ f: String) -> Bool { fm.fileExists(atPath: dir + "/" + f) }
    func read(_ f: String) -> String { (try? String(contentsOfFile: dir + "/" + f, encoding: .utf8)) ?? "" }
    var out: [Suggestion] = []

    let make = read("Makefile")
    for target in ["dev", "start", "run", "serve"] where make.range(of: "(?m)^\(target)\\s*:", options: .regularExpression) != nil {
        out.append(.init(command: "make \(target)"))
    }
    if let j = try? JSONSerialization.jsonObject(with: Data(read("package.json").utf8)) as? [String: Any],
       let scripts = j["scripts"] as? [String: String] {
        let pm = has("pnpm-lock.yaml") ? "pnpm" : has("yarn.lock") ? "yarn" : has("bun.lock") || has("bun.lockb") ? "bun" : "npm"
        for s in ["dev", "start", "serve"] {
            guard let body = scripts[s] else { continue }
            var port = body.contains("next") ? 3000 : body.contains("vite") ? 5173 : nil
            if let r = body.range(of: "(-p|--port)[ =]\\d+", options: .regularExpression) {
                port = Int(body[r].filter(\.isNumber))
            }
            out.append(.init(command: "\(pm) run \(s)", port: port))
        }
    }
    let python = has(".venv/bin/python") ? ".venv/bin/python" : has("uv.lock") ? "uv run python" : "python3"
    if has("manage.py") { out.append(.init(command: "\(python) manage.py runserver", port: 8000)) }
    for f in ["app.py", "main.py", "server.py"] where has(f) {
        if read(f).contains("import streamlit") {
            out.append(.init(command: "\(python) -m streamlit run \(f) --server.headless true", port: 8501))
        } else { out.append(.init(command: "\(python) \(f)")) }
    }
    if ["docker-compose.yml", "docker-compose.yaml", "compose.yml", "compose.yaml"].contains(where: has) {
        out.append(.init(command: "docker compose up"))
    }
    if has("index.html") {
        let port = (8100...8999).first { !taken.contains($0) } ?? 8100
        out.append(.init(command: "python3 -m http.server \(port) --bind 127.0.0.1", port: port))
    }
    for f in ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted() where f.hasSuffix(".command") {
        out.append(.init(command: "./" + (f.contains(" ") ? shellQuote(f) : f), kind: .script))
    }
    return out
}

// MARK: - Checks shared by the form and the command line

/// Copies that Claude Code makes for a task are temporary, so they don't belong in the list.
func isWorktree(_ dir: String) -> Bool {
    if (dir + "/").contains("/.claude/worktrees/") { return true }
    let git = (try? String(contentsOfFile: dir + "/.git", encoding: .utf8)) ?? ""
    return git.contains("/.git/worktrees/")
}

func freeColor(_ tools: [Tool]) -> Int {
    let taken = Set(tools.map(\.shade))
    return (0..<10).first { !taken.contains($0) } ?? tools.count % 10
}

/// The next port after `port` that nothing uses or has been given.
func freePort(after port: Int, taken: Set<Int>) -> Int? {
    let used = System.listeners().values.reduce(taken) { $0.union($1) }
    return (port + 1 ..< min(port + 1000, 65536)).first { !used.contains($0) }
}

func freeID(_ name: String, _ tools: [Tool]) -> String {
    let base = slug(name)
    var id = base, n = 2
    while tools.contains(where: { $0.id == id }) { id = "\(base)-\(n)"; n += 1 }
    return id
}
