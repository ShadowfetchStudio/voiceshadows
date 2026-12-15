import AppKit
import Darwin

/// Opt-in launch timing for performance baselines. Writes only when
/// VOICESHADOWS_LAUNCH_TRACE names a file; otherwise it does nothing.
enum LaunchTrace {
    private static let path = ProcessInfo.processInfo.environment["VOICESHADOWS_LAUNCH_TRACE"]
    nonisolated(unsafe) private static var marked: Set<String> = []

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
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: URL(fileURLWithPath: path))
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
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(Data((lines.joined(separator: "\n") + "\n").utf8))
            try? handle.close()
        }
    }
}
