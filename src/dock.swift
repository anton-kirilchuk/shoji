// Dock geometry: where it sits and where the hidden apps' icons are inside it.
// Needs Accessibility — there is no other way to get those coordinates.

import Cocoa
import ApplicationServices

struct DockGeometry {
    var dock: CGRect = .zero          // the whole Dock, screen points, origin top-left
    var hidden: [CGRect] = []         // icons to remove, left to right
    var valid: Bool { dock.width > 0 && !hidden.isEmpty }
}

final class DockReader {
    static let shared = DockReader()
    private(set) var geometry = DockGeometry()
    private var lastScan = Date.distantPast

    var accessGranted: Bool { AXIsProcessTrusted() }

    /// Ask for access — the system shows its dialog once.
    func askAccess() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    private func value(_ el: AXUIElement, _ attr: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success ? v : nil
    }

    private func rect(_ el: AXUIElement) -> CGRect? {
        guard let p = value(el, kAXPositionAttribute as String),
              let s = value(el, kAXSizeAttribute as String) else { return nil }
        var pt = CGPoint.zero, sz = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &pt)
        AXValueGetValue(s as! AXValue, .cgSize, &sz)
        return CGRect(origin: pt, size: sz)
    }

    /// Window titles of the hidden apps — their minimised tiles go too.
    private func windowTitles(of bundleIDs: Set<String>) -> Set<String> {
        var out = Set<String>()
        let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        let pids = NSWorkspace.shared.runningApplications
            .filter { bundleIDs.contains($0.bundleIdentifier ?? "") }
            .map { $0.processIdentifier }
        for w in list {
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  let name = w[kCGWindowName as String] as? String, !name.isEmpty else { continue }
            out.insert(name)
        }
        return out
    }

    /// Rescan at most once a second.
    func scan(hiddenBundleIDs: Set<String>, force: Bool = false) {
        guard force || Date().timeIntervalSince(lastScan) > 1.0 else { return }
        lastScan = Date()
        var g = DockGeometry()
        defer { geometry = g }

        guard accessGranted,
              let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else { return }

        let app = AXUIElementCreateApplication(dockApp.processIdentifier)
        guard let children = value(app, kAXChildrenAttribute as String) as? [AXUIElement],
              let list = children.first,
              let items = value(list, kAXChildrenAttribute as String) as? [AXUIElement],
              let listRect = rect(list)
        else { return }

        g.dock = listRect
        let titles = windowTitles(of: hiddenBundleIDs)

        for it in items {
            guard let r = rect(it) else { continue }
            var mine = false
            if let url = value(it, kAXURLAttribute as String) as? NSURL,
               let path = url.path,
               let b = Bundle(path: path), let bid = b.bundleIdentifier,
               hiddenBundleIDs.contains(bid) {
                mine = true
            }
            if !mine, let t = value(it, kAXTitleAttribute as String) as? String,
               !t.isEmpty, titles.contains(t) {
                mine = true          // a minimised window of a hidden app
            }
            if mine { g.hidden.append(r) }
        }
        g.hidden.sort { $0.minX < $1.minX }
    }
}
