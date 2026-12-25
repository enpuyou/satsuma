import Foundation
import CryptoKit

/// Which version of a project a folder holds. Read from Git's own files, so it costs almost nothing to check often.
struct Version: Equatable {
    var project: String    // shared by every copy of the project
    var root: String       // this copy's folder
    var branch: String?    // nil when a single commit is checked out
    var commit: String
    var isMain = false     // on the project's usual branch
    var label: String?     // what a folder that Satsuma made was made for, such as a release

    var name: String { branch ?? label ?? String(commit.prefix(7)) }

    static func of(_ dir: String) -> Version? {
        let files = FileManager.default
        func text(_ path: String) -> String? {
            (try? String(contentsOfFile: path, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func full(_ path: String, from base: String) -> String {
            URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: base, isDirectory: true)).standardizedFileURL.path
        }
        var root = URL(fileURLWithPath: dir).standardizedFileURL.path
        var isDir: ObjCBool = false
        while !files.fileExists(atPath: root + "/.git", isDirectory: &isDir) {
            if root == "/" || root == NSHomeDirectory() { return nil }
            root = (root as NSString).deletingLastPathComponent
        }
        var git = root + "/.git"
        if !isDir.boolValue {   // a worktree, whose .git file points to the real place
            guard let line = text(git), line.hasPrefix("gitdir: ") else { return nil }
            git = full(String(line.dropFirst(8)), from: root)
        }
        guard let head = text(git + "/HEAD") else { return nil }
        let shared = text(git + "/commondir").map { full($0, from: git) } ?? git
        var v = Version(project: shared, root: root, branch: nil, commit: head, label: Made.label(root))
        if head.hasPrefix("ref: ") {
            let ref = String(head.dropFirst(5))
            v.branch = ref.hasPrefix("refs/heads/") ? String(ref.dropFirst(11)) : ref
            v.commit = text(shared + "/" + ref) ?? text(shared + "/packed-refs")?.split(separator: "\n")
                .first { $0.hasSuffix(" " + ref) }.map { String($0.prefix(40)) } ?? ""
        }
        guard !v.commit.isEmpty else { return nil }   // nothing has been committed yet
        let usual = text(shared + "/refs/remotes/origin/HEAD").flatMap { $0.components(separatedBy: "refs/remotes/origin/").last }
        v.isMain = v.branch != nil && (usual.map { $0 == v.branch } ?? ["main", "master"].contains(v.branch))
        return v
    }
}

/// Folders that Satsuma makes for the usual branch and for releases, so they can run beside whatever the project's own
/// folder holds. They are Git worktrees without a branch, so no branch is ever taken or moved.
enum Made {
    static let home: String = {   // spelled as Version.of spells it, which leaves out /private
        let path = Store.root.appendingPathComponent("versions").path
        return path.hasPrefix("/private/") ? String(path.dropFirst(8)) : path
    }()
    static func folder(_ app: String, _ ref: String) -> String {
        "\(home)/\(app)/" + (ref.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "/%").inverted) ?? ref)
    }
    static func label(_ root: String) -> String? {
        root.hasPrefix(home + "/") ? (root as NSString).lastPathComponent.removingPercentEncoding : nil
    }

    static let shared = [".venv", "venv", "node_modules"]   // what a copy borrows from the project's folder
    static let week = 7 * 86_400.0

    /// Notes that a copy is in use. The folder's own date holds this, so nothing else has to be kept in step.
    static func used(_ root: String, _ time: Date = Date()) {
        if root.hasPrefix(home + "/") { try? FileManager.default.setAttributes([.modificationDate: time], ofItemAtPath: root) }
    }

    /// Removes the copies that haven't run for a week. One that is running stays, and so does one holding anything that
    /// isn't in Git: a change, a new file, something the app saved, or a commit that no branch or release has.
    @discardableResult static func clean(now: Date = Date()) -> [String] {
        let files = FileManager.default
        func inside(_ dir: String) -> [String] { ((try? files.contentsOfDirectory(atPath: dir)) ?? []).filter { !$0.hasPrefix(".") }.map { dir + "/" + $0 } }
        let roots = inside(home).flatMap(inside)
        guard !roots.isEmpty else { return [] }
        let busy = System.processes().keys.compactMap(System.cwd).map { $0.hasPrefix("/private/") ? String($0.dropFirst(8)) : $0 }
        return roots.filter { root in
            if busy.contains(where: { $0 == root || $0.hasPrefix(root + "/") }) { used(root, now); return false }
            func age() -> Double { ((try? files.attributesOfItem(atPath: root))?[.modificationDate] as? Date).map(now.timeIntervalSince) ?? 0 }
            guard age() > week, let v = Version.of(root), v.root == root, v.branch == nil, v.project != root + "/.git" else { return false }
            func git(_ args: String...) -> String { System.run("/usr/bin/git", ["--no-optional-locks", "-c", "core.hooksPath=/dev/null", "-C", root] + args, timeout: 60) }
            guard !git("for-each-ref", "--count=1", "--contains", v.commit, "refs/heads", "refs/tags", "refs/remotes").isEmpty else { return false }
            // The first line names the version, so an answer without it means that Git failed.
            let lines = git("status", "--porcelain", "--branch", "--untracked-files=all", "--ignored", "-z").split(separator: "\0").map(String.init)
            guard lines.first?.hasPrefix("## ") == true else { return false }
            var links: [(String, String)] = []
            for line in lines.dropFirst() {
                let path = String(line.dropFirst(3)), name = (path as NSString).lastPathComponent
                if line.hasPrefix("??") || line.hasPrefix("!!") {
                    if shared.contains(name), let to = try? files.destinationOfSymbolicLink(atPath: root + "/" + path) { links.append((root + "/" + path, to)); continue }
                    if line.hasPrefix("!!"), name == ".DS_Store" || path.contains("__pycache__/") { continue }
                }
                return false
            }
            guard age() > week else { return false }   // it may have been started meanwhile
            for l in links { try? files.removeItem(atPath: l.0) }
            // Without --force, Git itself refuses if anything would be lost.
            _ = System.run("/usr/bin/git", ["-c", "core.hooksPath=/dev/null", "--git-dir", v.project, "worktree", "remove", root], timeout: 60)
            guard files.fileExists(atPath: root) else { return true }
            for l in links { try? files.createSymbolicLink(atPath: l.0, withDestinationPath: l.1) }
            return false
        }
    }

    /// Makes the folder, or brings one that is there up to date if nothing in it was changed.
    static func prepare(_ t: Tool, _ ref: String) throws -> String {
        guard let mine = Version.of(t.path) else { throw Failure("\(t.name) isn't in a Git project.") }
        let files = FileManager.default, root = folder(t.id, ref)
        func git(_ dir: String, _ args: String...) -> String {
            System.run("/usr/bin/git", ["-c", "core.hooksPath=/dev/null", "-C", dir] + args, timeout: 120).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let commit = git(mine.root, "rev-parse", "--verify", "--quiet", ref + "^{commit}")
        guard !commit.isEmpty else { throw Failure("Git doesn't know \(ref) any more.") }
        if Version.of(root)?.root != root {
            try files.createDirectory(atPath: (root as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            _ = git(mine.root, "worktree", "prune")
            _ = git(mine.root, "worktree", "add", "--detach", root, commit)
        } else if Version.of(root)?.commit != commit, git(root, "status", "--porcelain", "-uno").isEmpty {
            _ = git(root, "checkout", "--detach", commit)
        }
        guard Version.of(root)?.root == root else { throw Failure("Git couldn't make a folder for \(ref).") }
        // Installed packages aren't kept in Git, so it shares the ones the app already uses.
        let place = root + String(t.path.dropFirst(mine.root.count))
        for name in shared where files.fileExists(atPath: t.path + "/" + name) && !files.fileExists(atPath: place + "/" + name) {
            try? files.createSymbolicLink(atPath: place + "/" + name, withDestinationPath: t.path + "/" + name)
        }
        used(root)
        return root
    }
}

/// A version that an app can be run from: the project's folder, one of its Git worktrees, or one that Satsuma can make.
struct Choice: Equatable, Identifiable {
    enum Kind { case usual, release, folder }
    let version: Version, touched: Double
    let ready: Bool    // whether what the app's command runs is there
    var kind = Kind.folder
    var ref: String?   // what to make it from
    var id: String { version.root }
    var name: String {
        version.branch == nil && version.label == nil ? "\((version.root as NSString).lastPathComponent) (\(version.name))" : version.name
    }

    /// Most recently changed first, with those that can't start yet at the end.
    static func of(_ t: Tool) -> [Choice] {
        guard t.kind == .server, let mine = Version.of(t.path) else { return [] }
        let files = FileManager.default, trees = mine.project + "/worktrees"
        var places = [(mine.project as NSString).lastPathComponent == ".git" ? (mine.project as NSString).deletingLastPathComponent : mine.root: mine.project]
        for name in (try? files.contentsOfDirectory(atPath: trees)) ?? [] {
            guard let link = try? String(contentsOfFile: "\(trees)/\(name)/gitdir", encoding: .utf8) else { continue }
            places[(link.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).deletingLastPathComponent] = "\(trees)/\(name)"
        }
        let program = t.command.split(separator: " ").first.map(String.init) ?? ""
        let own = program.contains("/") && !program.hasPrefix("/") && !program.hasPrefix("~") && !program.hasPrefix("$")
        let found = places.compactMap { root, git -> Choice? in
            guard !root.hasPrefix(Made.home + "/"), let v = Version.of(root), v.project == mine.project, v.root == root else { return nil }
            let dates = ["/logs/HEAD", "/HEAD"].compactMap { (try? files.attributesOfItem(atPath: git + $0))?[.modificationDate] as? Date }
            let there = root + String(t.path.dropFirst(mine.root.count)) + "/" + program
            return Choice(version: v, touched: dates.max()?.timeIntervalSince1970 ?? 0, ready: !own || files.fileExists(atPath: there))
        }.sorted { ($0.ready ? 1 : 0, $0.touched, $0.id) > ($1.ready ? 1 : 0, $1.touched, $1.id) }

        // The usual branch unless a folder already has it, then the latest releases.
        let refs = System.run("/usr/bin/git", ["--no-optional-locks", "-C", mine.root, "for-each-ref", "--sort=-version:refname",
            "--format=%(refname)%09%(objectname)%09%(symref)%09%(*objectname)", "refs/tags", "refs/heads", "refs/remotes/origin/HEAD"])
            .split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }.filter { $0.count == 4 }
        let far = refs.first { $0[0] == "refs/remotes/origin/HEAD" }?[2].components(separatedBy: "refs/remotes/origin/").last
        let heads = Set(refs.filter { $0[0].hasPrefix("refs/heads/") }.map { String($0[0].dropFirst(11)) })
        let usual = ([far].compactMap { $0 } + ["main", "master"]).first(where: heads.contains)
        func make(_ ref: String, _ commit: String, _ kind: Kind) -> Choice {
            let root = Made.folder(t.id, ref)
            let v = Version.of(root).flatMap { $0.root == root ? $0 : nil } ?? Version(project: mine.project, root: root, commit: commit, label: ref)
            return Choice(version: v, touched: 0, ready: !own || files.fileExists(atPath: t.path + "/" + program), kind: kind, ref: ref)
        }
        var made: [Choice] = []
        if let usual, !found.contains(where: { $0.version.branch == usual }) { made.append(make(usual, refs.first { $0[0] == "refs/heads/" + usual }?[1] ?? "", .usual)) }
        made += refs.filter { $0[0].hasPrefix("refs/tags/") }.prefix(20).map { make(String($0[0].dropFirst(10)), $0[3].isEmpty ? $0[1] : $0[3], .release) }
        return made + found
    }
}

/// When the code that a running program loaded last changed on disk.
enum CodeAge {
    /// Nil when it can't be known, or when the program picks up changes by itself.
    static func changed(_ root: String, command: String) -> Double? {
        if command.range(of: "\\b(dev|watch|nodemon)\\b|--reload|live-server", options: .regularExpression) != nil { return nil }
        // A Python server reads its pages from disk each time, so only the Python itself can be out of date.
        let python = command.contains("python") || command.contains(".py") || command.contains("flask") || command.contains("uvicorn")
        let kinds: Set<String> = python ? ["py"] : ["py", "js", "mjs", "cjs", "ts", "tsx", "jsx", "go", "rs", "rb", "java", "swift", "php"]
        let files = System.run("/usr/bin/git", ["--no-optional-locks", "-C", root, "ls-files", "-z"]).split(separator: "\0")
        var newest = 0.0
        for f in files where kinds.contains((f as NSString).pathExtension) && !f.lowercased().contains("test") {
            var info = stat()
            if lstat(root + "/" + f, &info) == 0 { newest = max(newest, Double(info.st_mtimespec.tv_sec)) }
        }
        return newest > 0 ? newest : nil
    }
}

/// The last commit of a version, as the list of versions shows it.
struct Note: Equatable {
    var subject: String, date: Double

    /// Reads many at once. A commit never changes, so each is only ever read once.
    static func of(_ root: String, _ commits: [String]) -> [String: Note] {
        guard !commits.isEmpty else { return [:] }
        let text = System.run("/usr/bin/git", ["--no-optional-locks", "-C", root, "log", "--no-walk", "--ignore-missing", "--format=%H%x09%ct%x09%s"] + commits)
        return text.split(separator: "\n").reduce(into: [:]) { all, line in
            let p = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            if p.count == 3, let date = Double(p[1]) { all[String(p[0])] = Note(subject: String(p[2]), date: date) }
        }
    }
}

/// What Info shows about a version. This asks Git itself, so it is only read when Info is open.
struct VersionDetail: Equatable {
    var commit: String, date: Double, subject: String, release: String?, changed: Int
    var past = 0, behind = 0, usual: String?    // how far it is from the project's usual branch

    /// The version in a folder or, given a commit, one that has no folder yet.
    static func of(_ root: String, commit: String? = nil) -> VersionDetail? {
        let at = commit ?? "HEAD"
        func git(_ args: String...) -> String {
            System.run("/usr/bin/git", ["--no-optional-locks", "-C", root] + args)
        }
        let parts = git("log", "-1", "--format=%h%x09%ct%x09%s", at).trimmingCharacters(in: .newlines).components(separatedBy: "\t")
        guard parts.count >= 3, let date = Double(parts[1]) else { return nil }
        let release = git("describe", "--tags", "--abbrev=0", at).trimmingCharacters(in: .whitespacesAndNewlines)
        var d = VersionDetail(commit: parts[0], date: date, subject: parts[2...].joined(separator: " "), release: release.isEmpty ? nil : release,
                              changed: commit != nil ? 0 : git("status", "--porcelain", "-uno").split(separator: "\n").count)
        let far = git("symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD").trimmingCharacters(in: .whitespacesAndNewlines)
        for name in [far.hasPrefix("origin/") ? String(far.dropFirst(7)) : "", "main", "master"] where !name.isEmpty {
            let n = git("rev-list", "--left-right", "--count", "refs/heads/\(name)...\(at)").split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
            if n.count == 2 { d.usual = name; d.behind = n[0]; d.past = n[1]; break }
        }
        return d
    }
}

/// Looks for the icon a project already has, near the top of its folder.
enum IconFile {
    private static let skip: Set<String> = ["node_modules", "venv", "env", "dist", "build", "out", "coverage", "htmlcov", "tests", "test", "docs",
                                            "vendor", "target", "site-packages", "Pods", "DerivedData", "examples", "__pycache__"]

    /// The file for an app: the one chosen by hand, none, or the best one found.
    static func of(_ t: Tool) -> String? {
        if t.icon == "none" { return nil }
        if let i = t.icon, !i.isEmpty {
            let path = (i as NSString).expandingTildeInPath
            return path.hasPrefix("/") ? path : t.path + "/" + path
        }
        return t.kind == .link ? nil : find(t.path)
    }

    static func find(_ dir: String) -> String? {
        guard dir != NSHomeDirectory(), dir != "/" else { return nil }
        var level = [dir], best: (score: Int, path: String)?, seen = 0
        for depth in 0..<4 {
            var next: [String] = []
            for folder in level {
                for name in ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted() where !name.hasPrefix(".") {
                    seen += 1
                    if seen > 6000 { return best?.path }
                    let path = folder + "/" + name
                    if let s = score(name) {
                        let total = s - depth * 4
                        if total > best?.score ?? 0, !isStock(path) { best = (total, path) }
                    } else if !name.contains("."), !skip.contains(name) || name.hasSuffix(".appiconset") { next.append(path) }
                }
            }
            level = next
        }
        return best?.path
    }

    /// The icon that new Next.js projects come with says nothing about the app.
    private static func isStock(_ path: String) -> Bool {
        guard path.hasSuffix(".ico"), let data = FileManager.default.contents(atPath: path) else { return false }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            == "2b8ad2d33455a8f736fc3a8ebf8f0bdea8848ad4c0db48a2833bd0f9cd775932"
    }

    private static func score(_ file: String) -> Int? {
        let name = file.lowercased() as NSString
        guard let type = ["icns": 6, "png": 4, "svg": 4, "ico": 3][name.pathExtension] else { return nil }
        let stem = name.deletingPathExtension
        guard let r = stem.range(of: "^(app-?_?icon|apple-touch-icon|icon|favicon|logo)", options: .regularExpression) else { return nil }
        let rest = stem[r.upperBound...]
        guard rest.isEmpty || rest.range(of: "^[-_@]?[0-9x@]+$", options: .regularExpression) != nil else { return nil }
        let kind = ["favicon": 16, "logo": 14][String(stem[r])] ?? 20
        let size = Int(rest.split(whereSeparator: { !$0.isNumber }).first ?? "") ?? 0
        return kind + type + (size == 0 ? 1 : size < 32 ? -6 : size >= 64 ? 1 : 0)
    }
}
