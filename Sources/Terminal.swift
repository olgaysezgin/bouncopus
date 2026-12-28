// Finds the terminal a session runs in, and knows how to look at and select its tab.
// To add a terminal, add an entry to `scripts`.
import AppKit

struct TabScripts { let focusedTTY: String, reveal: String }

private let scripts: [String: TabScripts] = [
    "com.googlecode.iterm2": TabScripts(
        focusedTTY: "tell application id \"com.googlecode.iterm2\" to get tty of current session of current window",
        reveal: """
        on run argv
          tell application id "com.googlecode.iterm2"
            repeat with w in windows
              repeat with t in tabs of w
                repeat with s in sessions of t
                  if tty of s is item 1 of argv then
                    select w
                    select t
                    select s
                    activate
                    return "ok"
                  end if
                end repeat
              end repeat
            end repeat
          end tell
          error "not found"
        end run
        """),
    "com.apple.Terminal": TabScripts(
        focusedTTY: "tell application id \"com.apple.Terminal\" to get tty of selected tab of front window",
        reveal: """
        on run argv
          tell application id "com.apple.Terminal"
            repeat with w in windows
              repeat with t in tabs of w
                if tty of t is item 1 of argv then
                  set selected of t to true
                  set index of w to 1
                  activate
                  return "ok"
                end if
              end repeat
            end repeat
          end tell
          error "not found"
        end run
        """),
]

private let scriptQueue = DispatchQueue(label: "terminal")

final class Terminal {
    let bundleID: String?, tty: String?, inTmux: Bool

    init(pid: Int32) {
        let env = processEnvironment(pid, keys: ["__CFBundleIdentifier", "TMUX"])
        bundleID = env["__CFBundleIdentifier"]
        inTmux = env["TMUX"] != nil
        let t = run("/bin/ps", ["-o", "tty=", "-p", "\(pid)"], timeout: 2)
            .map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
        tty = t?.hasPrefix("tty") == true ? "/dev/" + t! : nil
        log("\(pid) runs in \(bundleID ?? "an unknown app")\(inTmux ? " (tmux)" : "")")
    }

    /// Inside tmux the session's tty belongs to tmux, not to a terminal tab.
    private var tabs: TabScripts? { inTmux || tty == nil ? nil : bundleID.flatMap { scripts[$0] } }

    var isAppInFront: Bool {
        bundleID != nil && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID
    }

    /// Calls back on the main queue. False when this terminal's tabs cannot be read.
    func isFocused(_ done: @escaping (Bool) -> Void) {
        guard isAppInFront, let tabs else { done(false); return }
        scriptQueue.async {
            let d = run("/usr/bin/osascript", ["-e", tabs.focusedTTY], timeout: 60)
            if d == nil { log("could not read the current tab (Automation permission?)") }
            let t = d.map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
            DispatchQueue.main.async { done(t != nil && t == self.tty && self.isAppInFront) }
        }
    }

    /// Selects the session's tab, or just brings its app to the front.
    func reveal() {
        guard let bundleID else { log("click: unknown terminal"); return }
        scriptQueue.async {
            if let tabs = self.tabs, run("/usr/bin/osascript", ["-e", tabs.reveal, self.tty!], timeout: 60) != nil {
                log("click: tab selected"); return
            }
            let ok = run("/usr/bin/open", ["-b", bundleID], timeout: 10) != nil
            log("click: \(ok ? "app brought to front" : "could not open \(bundleID)")")
        }
    }
}

/// Reads only the named variables from another process of this user.
func processEnvironment(_ pid: Int32, keys: Set<String>) -> [String: String] {
    var mib = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
    guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [:] }
    var buf = [UInt8](repeating: 0, count: size)
    guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 4 else { return [:] }
    // argc, executable path, padding, argc arguments, then KEY=VALUE strings.
    let argc = Int(buf.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
    var i = 4
    while i < size, buf[i] != 0 { i += 1 }
    while i < size, buf[i] == 0 { i += 1 }
    var found: [String: String] = [:], n = 0
    while i < size {
        let start = i
        while i < size, buf[i] != 0 { i += 1 }
        if n >= argc {
            if i == start { break }
            if let eq = buf[start..<i].firstIndex(of: UInt8(ascii: "=")) {
                let key = String(decoding: buf[start..<eq], as: UTF8.self)
                if keys.contains(key) { found[key] = String(decoding: buf[(eq + 1)..<i], as: UTF8.self) }
            }
        }
        n += 1; i += 1
    }
    return found
}
