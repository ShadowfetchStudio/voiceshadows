import AppKit
import Darwin

/// Opt-in launch timing for performance baselines. Writes only when
/// VOICESHADOWS_LAUNCH_TRACE names a file; otherwise it does nothing.
enum LaunchTrace {
    private static let path = ProcessInfo.processInfo.environment["VOICESHADOWS_LAUNCH_TRACE"]
    @MainActor private static var marked: Set<String> = []

    static func processStart() -> Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return nil }
        let start = info.kp_proc.p_starttime
        return Date(timeIntervalSince1970: Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000)
    }

    @MainActor static func mark(_ event: String) {
        guard let path, !marked.contains(event), let start = processStart() else { return }
        marked.insert(event)
        let line = String(format: "%@ %.1f\n", event, Date().timeIntervalSince(start) * 1000)
        append(line, to: path)
    }

    // Opening a trace on a busy volume must not delay first paint or skew the
    // next measurement. Queue in capture order and never wait for I/O on exit.
    private static let writer = DispatchQueue(label: "VoiceShadows.launchTrace", qos: .utility)

    static func append(_ text: String, to path: String) {
        writer.async {
            let data = Data(text.utf8)
            let url = URL(fileURLWithPath: path)
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                guard (try? handle.seekToEnd()) != nil else { return }
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: url, options: .withoutOverwriting)
            }
        }
    }

    /// Appends every menu item with its key equivalent, so shortcut conflicts can be checked
    /// in the running app. Only with VOICESHADOWS_LAUNCH_TRACE set.
    @MainActor static func dumpMenus() {
        guard let path, let menu = NSApp.mainMenu else { return }
        var lines: [String] = []
        func walk(_ menu: NSMenu, _ prefix: String) {
            for item in menu.items where !item.isSeparatorItem {
                var key = item.keyEquivalent
                if !key.isEmpty {
                    let flags = item.keyEquivalentModifierMask
                    key = (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "")
                        + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + key
                }
                lines.append("menu \(prefix)\(item.title)\(key.isEmpty ? "" : " [\(key)]")")
                if let submenu = item.submenu { walk(submenu, prefix + item.title + " > ") }
            }
        }
        walk(menu, "")
        append(lines.joined(separator: "\n") + "\n", to: path)
    }
}
