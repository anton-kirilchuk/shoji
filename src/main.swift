// Shoji — a window that shows your desktop without the apps you chose to hide.
// It captures the whole display (menu bar, Dock, wallpaper included) and drops the
// named apps out of it. You share THIS window instead of "entire screen".

import Cocoa
import ScreenCaptureKit
import CoreMedia
import AVFoundation

let kHiddenKey = "shoji.hiddenBundleIDs"
let kFPSKey = "shoji.fps"
let kDockKey = "shoji.cleanDock"

// MARK: - Settings

final class Store {
    static let shared = Store()
    var hidden: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: kHiddenKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: kHiddenKey) }
    }
    /// Whether to remove hidden apps' icons from the Dock. On by default.
    var cleanDock: Bool {
        get { UserDefaults.standard.object(forKey: kDockKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: kDockKey) }
    }
    var fps: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: kFPSKey)
            return v == 0 ? 60 : v
        }
        set { UserDefaults.standard.set(newValue, forKey: kFPSKey) }
    }
}

// MARK: - The window

final class MirrorView: NSView {
    override var isFlipped: Bool { false }

    /// Display size in points — used to map Dock coordinates into frame fractions.
    var displaySize = CGSize(width: 1512, height: 982)
    /// Patch layers: the Dock is rebuilt out of them, without the hidden icons.
    private var patches: [CALayer] = []
    /// Layout fingerprint — while it holds, geometry is not recomputed.
    private var layoutKey = ""
    /// Frame counter, so the real rate is visible.
    private(set) var fps = 0
    private var frames = 0
    private var fpsSince = Date()
    /// Smoothed frame latency, milliseconds.
    private(set) var lagMs = 0
    private var lagAvg = 0.0

    func note(lag: Double) {
        guard lag.isFinite, lag >= 0, lag < 2 else { return }
        lagAvg = lagAvg == 0 ? lag : lagAvg * 0.9 + lag * 0.1
        lagMs = Int(lagAvg * 1000)
    }

    override func makeBackingLayer() -> CALayer {
        let l = CALayer()
        l.contentsGravity = .resizeAspect
        l.backgroundColor = NSColor.black.cgColor
        l.magnificationFilter = .trilinear
        return l
    }

    /// Where the frame sits inside the window.
    private var imageRect: CGRect {
        let v = bounds.size
        guard displaySize.width > 0, displaySize.height > 0 else { return bounds }
        let k = min(v.width / displaySize.width, v.height / displaySize.height)
        let w = displaySize.width * k, h = displaySize.height * k
        return CGRect(x: (v.width - w) / 2, y: (v.height - h) / 2, width: w, height: h)
    }

    /// Screen rect (points, origin top-left) -> fraction of the frame.
    /// A layer's origin is at the bottom, so Y is flipped.
    private func unit(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX / displaySize.width,
               y: 1 - r.maxY / displaySize.height,
               width: r.width / displaySize.width,
               height: r.height / displaySize.height)
    }

    /// Same rect -> position in the window, shifted right by dx screen points.
    private func place(_ r: CGRect, dx: CGFloat) -> CGRect {
        let img = imageRect
        let kx = img.width / displaySize.width
        let ky = img.height / displaySize.height
        return CGRect(x: img.minX + (r.minX + dx) * kx,
                      y: img.minY + (displaySize.height - r.maxY) * ky,
                      width: r.width * kx, height: r.height * ky)
    }

    /// While true the frame is not refreshed: viewers keep the last calm picture.
    var frozen = false

    func show(_ surface: IOSurface, dock: DockGeometry) {
        guard !frozen else { return }
        layer?.contents = surface
        rebuild(dock, surface)
        frames += 1
        let dt = Date().timeIntervalSince(fpsSince)
        if dt >= 1 { fps = Int(Double(frames) / dt); frames = 0; fpsSince = Date() }
    }

    private func rebuild(_ g: DockGeometry, _ surface: IOSurface) {
        // Nothing moved -> just swap the image inside the existing layers.
        let key = "\(g.dock)|\(g.hidden)|\(bounds.size)|\(displaySize)"
        if key == layoutKey && !patches.isEmpty {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            for l in patches { l.contents = surface }
            CATransaction.commit()
            return
        }
        layoutKey = key

        guard g.valid else {
            if !patches.isEmpty { patches.forEach { $0.removeFromSuperlayer() }; patches = [] }
            layoutKey = key
            return
        }
        // the Dock's backdrop is wider than the row of icons, so take a margin
        let pad: CGFloat = 16
        let band = CGRect(x: max(0, g.dock.minX - pad), y: max(0, g.dock.minY - pad),
                          width: g.dock.width + pad * 2,
                          height: min(displaySize.height - g.dock.minY + pad, g.dock.height + pad * 2))
        let hidden = g.hidden
        let total = hidden.reduce(0) { $0 + $1.width }
        let edge = total / 2

        // what to show (a piece of the screen) and where to put it
        var plan: [(src: CGRect, dst: CGRect)] = []

        // the pieces of Dock between hidden icons, sliding toward the centre
        var cut = band.minX
        var passed: CGFloat = 0
        for h in hidden {
            let piece = CGRect(x: cut, y: band.minY, width: max(0, h.minX - cut), height: band.height)
            if piece.width > 0.5 { plan.append((piece, place(piece, dx: edge - passed))) }
            passed += h.width
            cut = h.maxX
        }
        let tail = CGRect(x: cut, y: band.minY, width: max(0, band.maxX - cut), height: band.height)
        if tail.width > 0.5 { plan.append((tail, place(tail, dx: edge - passed))) }

        // The Dock got narrower, so strips opened at its edges. Cover them with
        // the real pixels next to the Dock — wallpaper, not a stretched sliver.
        if edge > 0.5 {
            let srcL = CGRect(x: max(0, band.minX - edge), y: band.minY, width: edge, height: band.height)
            let dstL = place(CGRect(x: band.minX, y: band.minY, width: edge, height: band.height), dx: 0)
            let srcR = CGRect(x: min(displaySize.width - edge, band.maxX), y: band.minY, width: edge, height: band.height)
            let dstR = place(CGRect(x: band.maxX - edge, y: band.minY, width: edge, height: band.height), dx: 0)
            plan.insert((srcR, dstR), at: 0)
            plan.insert((srcL, dstL), at: 0)
        }

        if patches.count != plan.count {
            patches.forEach { $0.removeFromSuperlayer() }
            patches = plan.map { _ in
                let l = CALayer()
                l.contentsGravity = .resize
                l.magnificationFilter = .nearest
                l.minificationFilter = .linear
                layer?.addSublayer(l)
                return l
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, item) in plan.enumerated() {
            let l = patches[i]
            l.contents = surface
            l.contentsRect = unit(item.src)
            l.frame = item.dst
        }
        CATransaction.commit()
    }
}

final class MirrorWindow: NSWindow {
    let view = MirrorView()
    init() {
        super.init(contentRect: NSRect(x: 160, y: 120, width: 1100, height: 700),
                   styleMask: [.titled, .closable, .miniaturizable, .resizable],
                   backing: .buffered, defer: false)
        title = "Shoji"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        styleMask.insert(.fullSizeContentView)
        view.wantsLayer = true
        contentView = view
        isReleasedWhenClosed = false
        // hide the traffic lights while unfocused: otherwise they sit on the Apple menu
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
                                               object: self, queue: .main) { [weak self] _ in self?.showButtons(false) }
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification,
                                               object: self, queue: .main) { [weak self] _ in self?.showButtons(true) }
        collectionBehavior = [.managed, .participatesInCycle]
        backgroundColor = .black
    }

    func showButtons(_ on: Bool) {
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(b)?.isHidden = !on
        }
    }
}

// MARK: - Capture

final class Capture: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "shoji.capture", qos: .userInteractive)
    private weak var target: MirrorView?
    private(set) var running = false
    var onStateChange: (() -> Void)?
    var onError: ((String) -> Void)?

    /// The hide list is passed in explicitly. Reading UserDefaults again here is
    /// not safe: a value written from outside the process arrives with a delay,
    /// so the filter would be rebuilt from a stale list.
    func start(into view: MirrorView, hidden: Set<String>? = nil) async {
        target = view
        do {
            let (filter, cfg) = try await buildFilter(hidden ?? Store.shared.hidden)
            let s = SCStream(filter: filter, configuration: cfg, delegate: self)
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            try await s.startCapture()
            stream = s
            running = true
            await MainActor.run { self.onStateChange?() }
        } catch {
            FileHandle.standardError.write("SHOJI ERROR: \(error)\n".data(using: .utf8)!)
            await MainActor.run { self.onError?(error.localizedDescription) }
        }
    }

    func stop() async {
        guard let s = stream else { return }
        try? await s.stopCapture()
        stream = nil
        running = false
        await MainActor.run { self.onStateChange?() }
    }

    /// Rebuild the filter when the hide list changes.
    ///
    /// `updateContentFilter` alone does NOT drop windows that are already open —
    /// the stream keeps showing them until it is restarted. So the stream is torn
    /// down and started again; it takes about a fifth of a second and is the only
    /// way the change actually takes effect.
    private var restarting = false

    func refilter(hidden: Set<String>? = nil) async {
        guard let view = target, !restarting else { return }
        restarting = true
        defer { restarting = false }

        if let s = stream {
            try? s.removeStreamOutput(self, type: .screen)
            try? await s.stopCapture()
            stream = nil
            running = false
            // let ScreenCaptureKit finish tearing the old session down
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        await start(into: view, hidden: hidden)
    }

    private func buildFilter(_ wanted: Set<String>) async throws -> (SCContentFilter, SCStreamConfiguration) {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first else {
            throw NSError(domain: "shoji", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "No display found"])
        }
        let me = Bundle.main.bundleIdentifier ?? "com.limitrovvv.shoji"
        var toHide = wanted
        toHide.insert(me)                       // always hide ourselves, or we get a hall of mirrors

        let excluded = content.applications.filter { toHide.contains($0.bundleIdentifier) }
        let filter = SCContentFilter(display: display,
                                     excludingApplications: excluded,
                                     exceptingWindows: [])

        await MainActor.run {
            self.target?.displaySize = CGSize(width: display.width, height: display.height)
        }
        let cfg = SCStreamConfiguration()
        // Retina is pointless here: every conferencing app re-compresses the picture,
        // and four times fewer pixels means four times less work per frame.
        cfg.width = display.width
        cfg.height = display.height
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(Store.shared.fps))
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        cfg.showsCursor = true
        cfg.queueDepth = 3
        cfg.scalesToFit = false
        if #available(macOS 14.0, *) { cfg.capturesAudio = false }
        return (filter, cfg)
    }

    // a frame arrived
    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        // A stream that was replaced can still deliver a few frames while it shuts
        // down. Those carry the OLD filter, so they would put hidden windows back
        // on screen. Anything that is not the current stream is dropped.
        guard stream === self.stream else { return }
        guard type == .screen, sb.isValid,
              let px = CMSampleBufferGetImageBuffer(sb),
              let surface = CVPixelBufferGetIOSurface(px)?.takeUnretainedValue()
        else { return }
        // frame status: skip incomplete ones
        if let att = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let raw = att.first?[.status] as? Int,
           let st = SCFrameStatus(rawValue: raw), st != .complete {
            return
        }
        let io = unsafeBitCast(surface, to: IOSurface.self)
        // how long the frame has been waiting: system timestamp -> our draw
        let stamp = CMSampleBufferGetPresentationTimeStamp(sb)
        let host = CMClockGetTime(CMClockGetHostTimeClock())
        let lag = CMTimeGetSeconds(CMTimeSubtract(host, stamp))
        DispatchQueue.main.async { [weak self] in
            self?.target?.note(lag: lag)
            self?.target?.show(io, dock: DockReader.shared.geometry)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        running = false
        DispatchQueue.main.async {
            self.onStateChange?()
            self.onError?(error.localizedDescription)
        }
    }
}

// MARK: - App

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let window = MirrorWindow()
    let capture = Capture()
    var statusItem: NSStatusItem!
    var apps: [SCRunningApplication] = []
    var state = ""
    var lastHidden: Set<String> = []

    func applicationDidFinishLaunching(_ n: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "Shoji"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        capture.onStateChange = { [weak self] in self?.updateTitle() }
        capture.onError = { [weak self] msg in self?.alert(msg) }

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        Task {
            await capture.start(into: window.view)
            await reloadApps()
        }
        // keep the list of running apps fresh
        Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            Task { await self?.reloadApps() }
        }
        // Dock geometry: hidden apps' icons leave the frame
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            // The list can also change from outside (defaults write, a script),
            // and such a change does not raise a notification inside the process,
            // so it is picked up by comparing here.
            let now = Store.shared.hidden
            if let self, now != self.lastHidden {
                self.lastHidden = now
                Task { await self.capture.refilter(hidden: now) }
            }
            DockReader.shared.scan(hiddenBundleIDs: Store.shared.cleanDock ? Store.shared.hidden : [])
            self?.updateTitle()
        }
        if Store.shared.cleanDock && !DockReader.shared.accessGranted { DockReader.shared.askAccess() }

        // Mission Control is drawn by macOS itself: a hidden app's tile is empty,
        // but its frame and name stay. The tell: the Dock process gains extra
        // windows (at rest it has two: the Dock itself and the wallpaper backdrop).
        let probe = DispatchQueue(label: "shoji.overlay", qos: .utility)
        Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            probe.async {
                let open = App.systemOverlayOpen()
                DispatchQueue.main.async { self?.setFrozen(open) }
            }
        }
    }

    /// Is a system window overlay open (Mission Control, Launchpad, App Exposé)?
    static func systemOverlayOpen() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else { return false }
        var dockWindows = 0
        for w in list where (w[kCGWindowOwnerName as String] as? String) == "Dock" { dockWindows += 1 }
        return dockWindows > 2
    }

    func setFrozen(_ on: Bool) {
        guard window.view.frozen != on else { return }
        window.view.frozen = on
        updateTitle()
    }

    func updateTitle() {
        let n = Store.shared.hidden.count
        let g = DockReader.shared.geometry
        let dockNote = DockReader.shared.accessGranted ? " · dock icons removed: \(g.hidden.count)" : " · Dock: no access"
        let freeze = window.view.frozen ? " · frame frozen" : ""
        let speed = capture.running ? " · \(window.view.fps) fps · \(window.view.lagMs) ms" : ""
        state = capture.running ? "hidden apps: \(n)\(dockNote)\(freeze)\(speed)" : "off"
        statusItem.button?.title = capture.running ? "Shoji ●" : "Shoji"
        // same line to a file, so the state can be read without opening the menu
        try? state.write(to: URL(fileURLWithPath: NSString(string: "~/Library/Caches/shoji.state").expandingTildeInPath),
                         atomically: true, encoding: .utf8)
    }

    // Error dialog at most once per launch: don't nag.
    var alertShown = false
    func alert(_ msg: String) {
        state = "no screen access"
        guard !alertShown else { return }
        alertShown = true
        let a = NSAlert()
        a.messageText = "Shoji"
        a.informativeText = msg + "\n\nIf this is about permissions, allow Screen Recording in System Settings, then restart Shoji."
        a.addButton(withTitle: "OK")
        a.runModal()
    }

    // the menu is rebuilt on every open, so the app list is always current
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let info = NSMenuItem(title: state.isEmpty ? "Shoji" : state, action: nil, keyEquivalent: "")
        info.isEnabled = false
        menu.addItem(info)
        menu.addItem(.separator())

        let toggle = NSMenuItem(title: capture.running ? "Pause Shoji" : "Resume Shoji",
                                action: #selector(toggleCapture), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)

        let show = NSMenuItem(title: "Show Window", action: #selector(showWindow), keyEquivalent: "")
        show.target = self
        menu.addItem(show)

        let dockItem = NSMenuItem(title: "Remove Their Dock Icons", action: #selector(toggleDock), keyEquivalent: "")
        dockItem.target = self
        dockItem.state = Store.shared.cleanDock ? .on : .off
        menu.addItem(dockItem)

        menu.addItem(.separator())
        let hdr = NSMenuItem(title: "Hide from viewers:", action: nil, keyEquivalent: "")
        hdr.isEnabled = false
        menu.addItem(hdr)

        let hidden = Store.shared.hidden
        let me = Bundle.main.bundleIdentifier ?? ""
        for app in apps where app.bundleIdentifier != me {
            let item = NSMenuItem(title: app.applicationName.isEmpty ? app.bundleIdentifier : app.applicationName,
                                  action: #selector(toggleApp(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = app.bundleIdentifier
            item.state = hidden.contains(app.bundleIdentifier) ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let fpsMenu = NSMenu()
        for f in [15, 30, 60] {
            let i = NSMenuItem(title: "\(f) fps", action: #selector(setFPS(_:)), keyEquivalent: "")
            i.target = self
            i.tag = f
            i.state = Store.shared.fps == f ? .on : .off
            fpsMenu.addItem(i)
        }
        let fpsItem = NSMenuItem(title: "Frame Rate", action: nil, keyEquivalent: "")
        menu.addItem(fpsItem)
        menu.setSubmenu(fpsMenu, for: fpsItem)

        let quit = NSMenuItem(title: "Quit Shoji", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(.separator())
        menu.addItem(quit)

        Task { [weak self] in await self?.reloadApps() }
    }

    func reloadApps() async {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        else { return }
        let list = content.applications
            .filter { !$0.applicationName.isEmpty }
            .sorted { $0.applicationName.localizedCaseInsensitiveCompare($1.applicationName) == .orderedAscending }
        await MainActor.run { self.apps = list }
    }

    @objc func toggleCapture() {
        Task {
            if capture.running { await capture.stop() }
            else { await capture.start(into: window.view) }
        }
    }

    @objc func showWindow() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func toggleApp(_ sender: NSMenuItem) {
        guard let bid = sender.representedObject as? String else { return }
        var h = Store.shared.hidden
        if h.contains(bid) { h.remove(bid) } else { h.insert(bid) }
        Store.shared.hidden = h
        lastHidden = h
        DockReader.shared.scan(hiddenBundleIDs: Store.shared.cleanDock ? h : [], force: true)
        updateTitle()
        Task { await capture.refilter(hidden: h) }
    }

    @objc func toggleDock() {
        Store.shared.cleanDock.toggle()
        if Store.shared.cleanDock && !DockReader.shared.accessGranted { DockReader.shared.askAccess() }
        DockReader.shared.scan(hiddenBundleIDs: Store.shared.cleanDock ? Store.shared.hidden : [], force: true)
        updateTitle()
    }

    @objc func setFPS(_ sender: NSMenuItem) {
        Store.shared.fps = sender.tag
        Task { await capture.refilter() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
