// The invisible manager: watches Claude Code sessions and opens one octopus for each.
import AppKit
import CoreServices

// Layout: <data>/app/<source hash>/{Bouncopus.app, octo, icons/}
let root = Bundle.main.bundleURL.deletingLastPathComponent()
let dataDir = root.deletingLastPathComponent().deletingLastPathComponent()
let runDir = dataDir.appendingPathComponent("run")
func setting(_ name: String) -> String? {
    (try? String(contentsOf: dataDir.appendingPathComponent(name), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
}
let env = ProcessInfo.processInfo.environment
let claudePath = env["BOUNCOPUS_CLAUDE"] ?? setting("claude-path") ?? NSHomeDirectory() + "/.local/bin/claude"
let maxIcons = 10

let logURL = dataDir.appendingPathComponent("bouncopus.log")
func log(_ s: String) {
    guard let h = try? FileHandle(forWritingTo: logURL) else { return }
    h.seekToEndOfFile(); h.write(Data("\(Date().formatted(.iso8601)) \(s)\n".utf8)); try? h.close()
}

/// Runs a command without a shell. Returns nil on failure or timeout.
func run(_ exe: String, _ args: [String], timeout: Double) -> Data? {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: exe)
    p.arguments = args
    p.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
    p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    let kill = DispatchWorkItem { p.terminate() }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
    let d = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit(); kill.cancel()
    return p.terminationStatus == 0 ? d : nil
}

struct Agent: Decodable {
    let pid: Int32?, sessionId: String?, kind: String?, name: String?, status: String?, cwd: String?
    var title: String {
        if let n = name, !n.isEmpty { return n }
        return cwd.map { ($0 as NSString).lastPathComponent } ?? "Claude"
    }
}

enum Phase: String { case idle, work, jump }

/// The Dock label is the name of the .app file. Finder and the Dock show ":" in a file name as "/".
func fileName(_ title: String) -> String {
    var t = title.replacingOccurrences(of: ":", with: "\u{A789}").replacingOccurrences(of: "/", with: ":")
    t = t.components(separatedBy: .controlCharacters).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    while t.hasPrefix(".") { t.removeFirst() }
    while t.utf8.count > 200 { t.removeLast() }
    return t.isEmpty ? "Claude" : t
}

/// One Dock icon: its own .app bundle and process.
final class Slot {
    let index: Int, title: String
    private let proc = Process(), input = Pipe(), dir: URL
    private(set) var phase = Phase.idle
    private var closing = false

    init(index: Int, title: String, onClick: @escaping () -> Void, onQuit: @escaping () -> Void) throws {
        self.index = index; self.title = title
        dir = runDir.appendingPathComponent(UUID().uuidString)
        let c = dir.appendingPathComponent(fileName(title) + ".app").appendingPathComponent("Contents")
        let fm = FileManager.default
        try fm.createDirectory(at: c.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try fm.createDirectory(at: c.appendingPathComponent("Resources"), withIntermediateDirectories: true)
        let exe = c.appendingPathComponent("MacOS/octo")
        try fm.copyItem(at: root.appendingPathComponent("octo"), to: exe)
        try fm.copyItem(at: root.appendingPathComponent("icons/\(index).icns"), to: c.appendingPathComponent("Resources/icon.icns"))
        let info: [String: Any] = [
            "CFBundleIdentifier": "io.github.olgaysezgin.bouncopus.slot\(index)", "CFBundleExecutable": "octo",
            "CFBundleName": title, "CFBundleDisplayName": title, "CFBundlePackageType": "APPL",
            "CFBundleIconFile": "icon", "NSHighResolutionCapable": true, "OctoColor": index,
            "OctoNumber": setting("numbers") != nil]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: c.appendingPathComponent("Info.plist"))

        let out = Pipe()
        proc.executableURL = exe
        proc.standardInput = input; proc.standardOutput = out; proc.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async(execute: onClick)
        }
        proc.terminationHandler = { [weak self, dir] _ in
            try? FileManager.default.removeItem(at: dir)
            DispatchQueue.main.async { if let self, !self.closing { onQuit() } }
        }
        try proc.run()
    }

    func set(_ p: Phase) {
        guard p != phase else { return }
        phase = p
        try? input.fileHandleForWriting.write(contentsOf: Data("\(p.rawValue)\n".utf8))
    }
    func close() { closing = true; try? input.fileHandleForWriting.close() }
}

final class Session {
    var agent: Agent, slot: Slot?
    lazy var terminal = Terminal(pid: agent.pid!)
    var status = "", newTitleSince: Date?
    var dismissed = false // the user quit this icon: keep it closed until the next task
    init(_ a: Agent) { agent = a }
}

final class Manager: NSObject, NSApplicationDelegate {
    var sessions: [String: Session] = [:]
    let pollQ = DispatchQueue(label: "poll")
    var polling = false, dirty = false, lastPoll = Date.distantPast, emptyPolls = 0
    var calming = false, stream: FSEventStreamRef?

    func applicationDidFinishLaunching(_ n: Notification) {
        try? FileManager.default.removeItem(at: runDir) // left over from an earlier run
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        try? "\(getpid()) \(root.lastPathComponent)\n".write(to: dataDir.appendingPathComponent("pid"), atomically: true, encoding: .utf8)
        log("started")
        watch()
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            // The plugin was uninstalled: its data folder is gone.
            if !FileManager.default.fileExists(atPath: Bundle.main.bundlePath) { NSApp.terminate(nil) }
            self.poll()
        }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in self.calmFocused() }
        poll()
    }
    func applicationWillTerminate(_ n: Notification) {
        sessions.values.forEach { $0.slot?.close() }
        try? FileManager.default.removeItem(at: dataDir.appendingPathComponent("pid"))
    }

    func watch() {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/sessions").path
        var ctx = FSEventStreamContext()
        ctx.info = Unmanaged.passUnretained(self).toOpaque()
        let cb: FSEventStreamCallback = { _, info, _, _, _, _ in
            Unmanaged<Manager>.fromOpaque(info!).takeUnretainedValue().poll()
        }
        guard let s = FSEventStreamCreate(nil, cb, &ctx, [dir] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                                          0.2, FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents)) else { return }
        FSEventStreamSetDispatchQueue(s, .main); FSEventStreamStart(s); stream = s
    }

    /// Asks at most once a second and merges requests that arrive meanwhile.
    func poll() {
        if polling { dirty = true; return }
        polling = true
        let wait = max(0, 1 - Date().timeIntervalSince(lastPoll))
        pollQ.asyncAfter(deadline: .now() + wait) {
            let agents = run(claudePath, ["agents", "--json"], timeout: 10)
                .flatMap { try? JSONDecoder().decode([Agent].self, from: $0) }
            DispatchQueue.main.async {
                self.lastPoll = Date(); self.polling = false
                if let agents { self.update(agents) } else { log("could not read the session list") }
                if self.dirty { self.dirty = false; self.poll() }
            }
        }
    }

    func update(_ all: [Agent]) {
        let live = all.filter { $0.kind == "interactive" && $0.sessionId != nil && $0.pid != nil }
        // /clear changes the session id but not the process, so icons follow the pid.
        let ids = Set(live.map { "\($0.pid!)" })
        for (id, s) in sessions where !ids.contains(id) { s.slot?.close(); sessions[id] = nil; log("\(id) closed") }
        emptyPolls = live.isEmpty ? emptyPolls + 1 : 0
        if emptyPolls >= 2 { log("no sessions left, quitting"); NSApp.terminate(nil); return }

        for a in live {
            let id = "\(a.pid!)"
            let s = sessions[id] ?? Session(a)
            sessions[id] = s
            s.agent = a
            let old = s.status, now = a.status ?? "idle"
            s.status = now
            if now != old { log("\(id) \(old.isEmpty ? "-" : old) → \(now)"); s.dismissed = false }

            if s.slot == nil, now != "idle", !s.dismissed { open(s) }
            guard s.slot != nil else { continue }
            if now == "busy" { s.slot?.set(.work) }
            else if now != old { finished(s) } // done, failed, or waiting for an answer
            retitle(s)
        }
    }

    func open(_ s: Session, index: Int? = nil) {
        let used = Set(sessions.values.compactMap { $0.slot?.index })
        guard let i = index ?? (0..<maxIcons).first(where: { !used.contains($0) }) else { return }
        do {
            s.slot = try Slot(index: i, title: s.agent.title,
                              onClick: { [weak self, weak s] in if let s { self?.clicked(s) } },
                              onQuit: { [weak s] in s?.slot = nil; s?.dismissed = true })
        } catch { log("could not open an icon: \(error)") }
    }

    /// The Dock reads the label at launch only, so a title that settles for 3 s reopens the icon.
    func retitle(_ s: Session) {
        guard let slot = s.slot, slot.title != s.agent.title else { s.newTitleSince = nil; return }
        guard let since = s.newTitleSince else { s.newTitleSince = Date(); return }
        guard Date().timeIntervalSince(since) > 3 else { return }
        s.newTitleSince = nil
        let phase = slot.phase
        slot.close(); s.slot = nil
        open(s, index: slot.index)
        s.slot?.set(phase)
    }

    // MARK: focus

    func finished(_ s: Session) {
        s.slot?.set(.idle)
        s.terminal.isFocused { [weak s] focused in
            guard let s, s.status != "busy" else { return }
            log("\(s.agent.pid!) \(focused ? "is in view, stays still" : "bounces")")
            if !focused { s.slot?.set(.jump) }
        }
    }

    /// Stops the bouncing once the user has switched to that session's tab.
    func calmFocused() {
        guard !calming else { return }
        let waiting = sessions.values.filter { $0.slot?.phase == .jump && $0.terminal.isAppInFront }
        guard !waiting.isEmpty else { return }
        calming = true
        let group = DispatchGroup()
        for s in waiting {
            group.enter()
            s.terminal.isFocused { [weak s] focused in
                if focused, let s, s.slot?.phase == .jump { s.slot?.set(.idle); log("\(s.agent.pid!) was seen, stops") }
                group.leave()
            }
        }
        group.notify(queue: .main) { self.calming = false }
    }

    func clicked(_ s: Session) {
        if s.slot?.phase == .jump { s.slot?.set(.idle) }
        s.terminal.reveal()
    }
}

@main struct Main {
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        let fd = Darwin.open(dataDir.appendingPathComponent("lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else { return } // already running
        let app = NSApplication.shared, m = Manager()
        app.delegate = m
        app.setActivationPolicy(.accessory)
        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler { NSApp.terminate(nil) }
        term.resume()
        withExtendedLifetime((m, term)) { app.run() }
    }
}
