import Cocoa
import CoreGraphics
import QuartzCore
import ScreenCaptureKit
import Carbon
import ApplicationServices

private enum L10n {
    static let isZh: Bool = {
        guard let first = Locale.preferredLanguages.first else { return false }
        return first.lowercased().hasPrefix("zh")
    }()

    static var topDisplayName: String { isZh ? "Sculptor 4K 上屏" : "Sculptor 4K Top" }
    static var botDisplayName: String { isZh ? "Sculptor 4K 下屏" : "Sculptor 4K Bottom" }
    static var okButton: String { isZh ? "好" : "OK" }
    static var noMonitorTitle: String { isZh ? "未检测到 3840×4320 折叠双屏" : "No 3840×4320 Stacked Monitor Detected" }
    static var noMonitorBody: String {
        isZh ? "当前未找到纵向拼接模式的便携显示器（1920×2160 @2x）。"
             : "Could not find a vertically stitched 3840×4320 (1920×2160 @2x) external display."
    }
    static var permTitle: String { isZh ? "需要先授予「录屏与系统录音」权限" : "Screen Recording Permission Required" }
    static func permBody(_ detail: String) -> String {
        isZh ? "请在「系统设置 → 隐私与安全性 → 录屏与系统录音」中勾选允许 SculptorSplit（授权后重新打开并再次点击菜单栏『开启上下双 4K 独立显示器』即可）。\n\n底层信息：\(detail)"
             : "Please allow SculptorSplit in System Settings → Privacy & Security → Screen & System Audio Recording, then reopen the app and click Enable Dual 4K Displays again.\n\nDetail: \(detail)"
    }
    static var initFailTitle: String { isZh ? "创建虚拟 4K 显示器失败" : "Failed to Create Virtual 4K Displays" }
    static var statusActive: String {
        isZh ? "状态：已切分为上下 2× 4K (1920×1080 HiDPI)" : "Status: Active · 2× 4K (1920×1080 HiDPI)"
    }
    static var statusReady: String {
        isZh ? "状态：已识别 Sculptor 3840×4320（待切分）" : "Status: Ready · 3840×4320 Stitched Panel"
    }
    static var statusIdle: String {
        isZh ? "状态：未连接 3840×4320 拼接屏" : "Status: Waiting for 3840×4320 Monitor"
    }
    static var menuEnable: String {
        isZh ? "开启上下双 4K 独立显示器 (⌃⌥⌘Q)" : "Enable Dual 4K Displays (⌃⌥⌘Q)"
    }
    static var menuDisable: String {
        isZh ? "退出切分并恢复原单屏 (⌃⌥⌘Q)" : "Disable Split & Restore Single Screen (⌃⌥⌘Q)"
    }
    static var menuRescue: String {
        isZh ? "把旧窗口归拢到上下双屏" : "Gather Existing Windows to Dual Screens"
    }
    static var menuQuit: String {
        isZh ? "退出 SculptorSplit（恢复单屏）" : "Quit SculptorSplit (Restore Single)"
    }
}

final class StreamOutputHandler: NSObject, SCStreamOutput, SCStreamDelegate {
    let targetLayer: CALayer
    let onFirstFrame: () -> Void
    private var gotFirst = false

    init(targetLayer: CALayer, onFirstFrame: @escaping () -> Void) {
        self.targetLayer = targetLayer
        self.onFirstFrame = onFirstFrame
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let surfaceRef = CVPixelBufferGetIOSurface(pixelBuffer) else {
            return
        }
        let surface = surfaceRef.takeUnretainedValue()
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.targetLayer.contents = surface
            CATransaction.commit()
            if !self.gotFirst {
                self.gotFirst = true
                self.onFirstFrame()
            }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        NSLog("[SculptorSplit] SCStream stopped with error: \(error)")
    }
}

final class SplitController: NSObject {
    static let vendorTag: UInt32 = 0x5343

    private var topVD: CGVirtualDisplay?
    private var botVD: CGVirtualDisplay?
    private var physicalID: CGDirectDisplayID = 0

    private var topStream: SCStream?
    private var botStream: SCStream?
    private var topHandler: StreamOutputHandler?
    private var botHandler: StreamOutputHandler?

    private var canvasWindow: NSWindow?
    private var topLayer: CALayer?
    private var botLayer: CALayer?
    private var cursorClampTimer: Timer?
    private var startupWatchdog: DispatchWorkItem?

    private let streamQueue = DispatchQueue(label: "com.suzaku.sculptorsplit.stream", qos: .userInteractive)
    private(set) var isSplitActive = false
    private var isTransitioning = false

    var onStateChanged: (() -> Void)?

    private let logicalW: CGFloat = 1920.0
    private let logicalH: CGFloat = 1080.0
    private let pixelW: Int = 3840
    private let pixelH: Int = 2160

    func findSculptorDisplay() -> CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return nil }
        for i in 0..<Int(count) {
            let id = ids[i]
            if CGDisplayVendorNumber(id) == Self.vendorTag { continue }
            let pw = CGDisplayPixelsWide(id)
            let ph = CGDisplayPixelsHigh(id)
            let b = CGDisplayBounds(id)
            // Match 3840x4320 (or UI looks like 1920x2160 / portrait stacked dual-16:9)
            if (pw == 3840 && ph == 4320) || (b.width == 1920 && b.height == 2160) || (ph >= 2000 && Double(ph) / Double(max(pw, 1)) > 1.05) {
                return id
            }
        }
        return nil
    }

    func toggleSplit() {
        if isTransitioning { return }
        if isSplitActive {
            stopSplit(reason: "用户手动退出")
        } else {
            startSplit()
        }
    }

    func startSplit() {
        guard !isSplitActive, !isTransitioning else { return }
        guard let d0 = findSculptorDisplay() else {
            showAlert(title: L10n.noMonitorTitle, message: L10n.noMonitorBody)
            return
        }

        isTransitioning = true
        // Step 1: Verify Screen Recording permission BEFORE creating virtual displays or covering screen!
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { [weak self] content, err in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if err != nil || content == nil {
                    self.isTransitioning = false
                    _ = CGRequestScreenCaptureAccess()
                    self.showAlert(
                        title: L10n.permTitle,
                        message: L10n.permBody(String(describing: err?.localizedDescription ?? "Unauthorized"))
                    )
                    return
                }
                self.activateVirtualDisplays(physicalDisplayID: d0)
            }
        }
    }

    private func make4KVirtualDisplay(name: String, productID: UInt32, serial: UInt32) -> CGVirtualDisplay? {
        let desc = CGVirtualDisplayDescriptor()
        desc.setDispatchQueue(DispatchQueue.main)
        desc.name = name
        desc.maxPixelsWide = UInt32(pixelW)
        desc.maxPixelsHigh = UInt32(pixelH)
        desc.sizeInMillimeters = CGSize(width: 344, height: 194)
        desc.vendorID = Self.vendorTag
        desc.productID = productID
        desc.serialNum = serial
        desc.redPrimary = CGPoint(x: 0.6400, y: 0.3300)
        desc.greenPrimary = CGPoint(x: 0.3000, y: 0.6000)
        desc.bluePrimary = CGPoint(x: 0.1500, y: 0.0600)
        desc.whitePoint = CGPoint(x: 0.3127, y: 0.3290)

        guard let vd = CGVirtualDisplay(descriptor: desc) else { return nil }
        let settings = CGVirtualDisplaySettings()
        settings.hiDPI = 1
        settings.modes = [
            CGVirtualDisplayMode(width: UInt32(pixelW), height: UInt32(pixelH), refreshRate: 60.0),
            CGVirtualDisplayMode(width: UInt32(logicalW), height: UInt32(logicalH), refreshRate: 60.0),
        ]
        guard vd.apply(settings) else { return nil }
        return vd
    }

    private func pickHiDPIMode(for displayID: CGDirectDisplayID) -> CGDisplayMode? {
        let opts = [kCGDisplayShowDuplicateLowResolutionModes as String: kCFBooleanTrue!] as CFDictionary
        guard let modes = CGDisplayCopyAllDisplayModes(displayID, opts) as? [CGDisplayMode] else { return nil }
        return modes.first(where: {
            $0.width == Int(logicalW) && $0.height == Int(logicalH) &&
            $0.pixelWidth == pixelW && $0.pixelHeight == pixelH
        }) ?? modes.first(where: {
            $0.width == Int(logicalW) && $0.height == Int(logicalH)
        })
    }

    private func activateVirtualDisplays(physicalDisplayID d0: CGDirectDisplayID) {
        guard let top = make4KVirtualDisplay(name: L10n.topDisplayName, productID: 0x4B01, serial: 1),
              let bot = make4KVirtualDisplay(name: L10n.botDisplayName, productID: 0x4B02, serial: 2) else {
            isTransitioning = false
            showAlert(title: L10n.initFailTitle, message: "CGVirtualDisplay returned nil.")
            return
        }

        self.physicalID = d0
        self.topVD = top
        self.botVD = bot
        self.isSplitActive = true
        self.onStateChanged?()

        // Allow WindowServer 0.45s to register display modes
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            self?.configureTopologyAndStreams()
        }
    }

    private func configureTopologyAndStreams() {
        guard isSplitActive, let top = topVD, let bot = botVD else { return }
        let topID = top.displayID
        let botID = bot.displayID
        let d0 = physicalID

        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let cfg = config else {
            stopSplit(reason: "CGBeginDisplayConfiguration 失败")
            return
        }

        // Disable any accidental mirroring
        CGConfigureDisplayMirrorOfDisplay(cfg, topID, kCGNullDirectDisplay)
        CGConfigureDisplayMirrorOfDisplay(cfg, botID, kCGNullDirectDisplay)
        CGConfigureDisplayMirrorOfDisplay(cfg, d0, kCGNullDirectDisplay)

        if let topMode = pickHiDPIMode(for: topID) {
            CGConfigureDisplayWithDisplayMode(cfg, topID, topMode, nil)
        }
        if let botMode = pickHiDPIMode(for: botID) {
            CGConfigureDisplayWithDisplayMode(cfg, botID, botMode, nil)
        }

        // Top 4K at (0, 0) [Primary], Bottom 4K at (0, 1080), Physical D0 parked diagonally at (1920, -2160)
        CGConfigureDisplayOrigin(cfg, topID, 0, 0)
        CGConfigureDisplayOrigin(cfg, botID, 0, Int32(logicalH))
        CGConfigureDisplayOrigin(cfg, d0, Int32(logicalW), -Int32(logicalH * 2))

        let err = CGCompleteDisplayConfiguration(cfg, .forSession)
        if err != .success {
            NSLog("[SculptorSplit] CGCompleteDisplayConfiguration error: \(err.rawValue)")
            stopSplit(reason: "显示器排列提交失败 (\(err.rawValue))")
            return
        }

        // Wait 0.4s for NSScreen geometry & SCShareableContent to reflect the new layout
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.buildCanvasAndStartCapture(topID: topID, botID: botID, d0: d0)
        }
    }

    private func buildCanvasAndStartCapture(topID: CGDirectDisplayID, botID: CGDirectDisplayID, d0: CGDirectDisplayID) {
        guard isSplitActive else { return }
        guard let d0Screen = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == d0
        }) else {
            stopSplit(reason: "未找到物理屏幕 NSScreen")
            return
        }

        let win = NSWindow(
            contentRect: d0Screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.isReleasedWhenClosed = false
        win.backgroundColor = .black
        win.isOpaque = true
        win.hasShadow = false
        win.ignoresMouseEvents = true
        win.level = .screenSaver
        win.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        win.setFrame(d0Screen.frame, display: false)

        let rootView = NSView(frame: NSRect(origin: .zero, size: d0Screen.frame.size))
        rootView.wantsLayer = true
        rootView.layer?.backgroundColor = NSColor.black.cgColor

        let halfH = d0Screen.frame.height / 2.0
        let fullW = d0Screen.frame.width

        let tLayer = CALayer()
        tLayer.frame = CGRect(x: 0, y: halfH, width: fullW, height: halfH)
        tLayer.contentsGravity = .resize
        tLayer.contentsScale = d0Screen.backingScaleFactor
        tLayer.magnificationFilter = .nearest
        tLayer.minificationFilter = .nearest

        let bLayer = CALayer()
        bLayer.frame = CGRect(x: 0, y: 0, width: fullW, height: halfH)
        bLayer.contentsGravity = .resize
        bLayer.contentsScale = d0Screen.backingScaleFactor
        bLayer.magnificationFilter = .nearest
        bLayer.minificationFilter = .nearest

        rootView.layer?.addSublayer(tLayer)
        rootView.layer?.addSublayer(bLayer)
        win.contentView = rootView

        self.canvasWindow = win
        self.topLayer = tLayer
        self.botLayer = bLayer

        // Watchdog: if both streams don't deliver their first frame within 4.5s, auto-rollback!
        var gotTop = false
        var gotBot = false
        let wd = DispatchWorkItem { [weak self] in
            guard let self = self, self.isSplitActive else { return }
            if !(gotTop && gotBot) {
                NSLog("[SculptorSplit] Watchdog triggered: gotTop=\(gotTop) gotBot=\(gotBot), rolling back!")
                self.stopSplit(reason: "虚拟屏画面流超时未就绪，已自动安全退回单屏")
            }
        }
        self.startupWatchdog = wd
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5, execute: wd)

        let checkReady = { [weak self] in
            guard let self = self, self.isSplitActive else { return }
            if gotTop && gotBot {
                self.startupWatchdog?.cancel()
                self.startupWatchdog = nil
                self.canvasWindow?.setFrame(d0Screen.frame, display: true)
                self.canvasWindow?.orderFrontRegardless()
                self.rescueWindowsFromParkedScreen()
                self.startCursorClampAndWarpCenter()
                self.isTransitioning = false
                NSLog("[SculptorSplit] Dual 4K split ACTIVE and streaming 60Hz IOSurface!")
            }
        }

        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { [weak self] content, err in
            DispatchQueue.main.async {
                guard let self = self, self.isSplitActive else { return }
                guard let content = content,
                      let scTop = content.displays.first(where: { $0.displayID == topID }),
                      let scBot = content.displays.first(where: { $0.displayID == botID }) else {
                    self.stopSplit(reason: "ScreenCaptureKit 未枚举到虚拟屏: \(String(describing: err))")
                    return
                }

                do {
                    let topFilter = SCContentFilter(display: scTop, excludingWindows: [])
                    let botFilter = SCContentFilter(display: scBot, excludingWindows: [])

                    let makeCfg = { () -> SCStreamConfiguration in
                        let c = SCStreamConfiguration()
                        c.width = self.pixelW
                        c.height = self.pixelH
                        c.minimumFrameInterval = CMTime(value: 1, timescale: 60)
                        c.queueDepth = 3
                        c.pixelFormat = kCVPixelFormatType_32BGRA
                        c.showsCursor = true
                        c.capturesAudio = false
                        return c
                    }

                    let th = StreamOutputHandler(targetLayer: tLayer) {
                        gotTop = true
                        checkReady()
                    }
                    let bh = StreamOutputHandler(targetLayer: bLayer) {
                        gotBot = true
                        checkReady()
                    }
                    self.topHandler = th
                    self.botHandler = bh

                    let ts = SCStream(filter: topFilter, configuration: makeCfg(), delegate: th)
                    let bs = SCStream(filter: botFilter, configuration: makeCfg(), delegate: bh)
                    try ts.addStreamOutput(th, type: .screen, sampleHandlerQueue: self.streamQueue)
                    try bs.addStreamOutput(bh, type: .screen, sampleHandlerQueue: self.streamQueue)

                    self.topStream = ts
                    self.botStream = bs

                    ts.startCapture { e in
                        if let e = e { DispatchQueue.main.async { self.stopSplit(reason: "上屏采集启动失败: \(e.localizedDescription)") } }
                    }
                    bs.startCapture { e in
                        if let e = e { DispatchQueue.main.async { self.stopSplit(reason: "下屏采集启动失败: \(e.localizedDescription)") } }
                    }
                } catch {
                    self.stopSplit(reason: "绑定采集流失败: \(error.localizedDescription)")
                }
            }
        }
    }

    private func startCursorClampAndWarpCenter() {
        CGWarpMouseCursorPosition(CGPoint(x: logicalW / 2.0, y: logicalH / 2.0))
        CGAssociateMouseAndMouseCursorPosition(1)

        cursorClampTimer?.invalidate()
        cursorClampTimer = Timer.scheduledTimer(withTimeInterval: 0.016, repeats: true) { [weak self] _ in
            guard let self = self, self.isSplitActive else { return }
            guard let loc = CGEvent(source: nil)?.location else { return }
            let maxX = self.logicalW
            let maxY = self.logicalH * 2.0
            if loc.x < 0 || loc.x >= maxX || loc.y < 0 || loc.y >= maxY {
                let cx = min(max(loc.x, 1.0), maxX - 2.0)
                let cy = min(max(loc.y, 1.0), maxY - 2.0)
                CGWarpMouseCursorPosition(CGPoint(x: cx, y: cy))
                CGAssociateMouseAndMouseCursorPosition(1)
            }
        }
    }

    func rescueWindowsFromParkedScreen(promptAccessibilityIfNeeded: Bool = false) {
        if promptAccessibilityIfNeeded {
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
        }
        guard AXIsProcessTrusted() else { return }
        let myPID = ProcessInfo.processInfo.processIdentifier
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.processIdentifier != myPID {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            var val: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &val) == .success,
                  let wins = val as? [AXUIElement] else { continue }
            for w in wins {
                var posRef: CFTypeRef?
                guard AXUIElementCopyAttributeValue(w, kAXPositionAttribute as CFString, &posRef) == .success,
                      let axPos = posRef else { continue }
                var pt = CGPoint.zero
                if AXValueGetValue(axPos as! AXValue, .cgPoint, &pt) {
                    if pt.x >= logicalW || pt.y < 0 {
                        var newPt = CGPoint(
                            x: min(max(pt.x - logicalW, 0), logicalW - 200),
                            y: min(max(pt.y + logicalH * 2.0, 28), logicalH * 2.0 - 120)
                        )
                        if let newVal = AXValueCreate(.cgPoint, &newPt) {
                            AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, newVal)
                        }
                    }
                }
            }
        }
    }

    func stopSplit(reason: String) {
        NSLog("[SculptorSplit] Stopping split (\(reason))...")
        startupWatchdog?.cancel()
        startupWatchdog = nil
        cursorClampTimer?.invalidate()
        cursorClampTimer = nil

        let ts = topStream
        let bs = botStream
        topStream = nil
        botStream = nil
        topHandler = nil
        botHandler = nil
        ts?.stopCapture(completionHandler: nil)
        bs?.stopCapture(completionHandler: nil)

        canvasWindow?.orderOut(nil)
        canvasWindow?.close()
        canvasWindow = nil
        topLayer = nil
        botLayer = nil

        topVD = nil
        botVD = nil
        isSplitActive = false
        isTransitioning = false
        onStateChanged?()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            CGWarpMouseCursorPosition(CGPoint(x: 960, y: 540))
            CGAssociateMouseAndMouseCursorPosition(1)
        }
    }

    private func showAlert(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: L10n.okButton)
        alert.runModal()
    }
}

private var globalHotKeyController: SplitController?

private func carbonHotKeyCallback(nextHandler: EventHandlerCallRef?, event: EventRef?, userData: UnsafeMutableRawPointer?) -> OSStatus {
    DispatchQueue.main.async {
        globalHotKeyController?.toggleSplit()
    }
    return noErr
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let controller = SplitController()
    var statusItem: NSStatusItem!
    var toggleMenuItem: NSMenuItem!
    var statusMenuItem: NSMenuItem!
    var hotKeyRef: EventHotKeyRef?

    func applicationDidFinishLaunching(_ notification: Notification) {
        globalHotKeyController = controller
        registerGlobalHotKey()
        setupStatusBar()
        setupSignalHandlers()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        controller.onStateChanged = { [weak self] in
            self?.refreshMenu()
        }

        if CommandLine.arguments.contains("--auto-split") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.controller.startSplit()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if controller.isSplitActive {
            controller.stopSplit(reason: "应用退出")
        }
    }

    @objc private func screensChanged() {
        if controller.isSplitActive && controller.findSculptorDisplay() == nil {
            controller.stopSplit(reason: "便携双屏已拔出")
        } else {
            refreshMenu()
        }
    }

    private func makeMenuBarIcon(active: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: false) { _ in
            let topRect = NSRect(x: 2.0, y: 10.0, width: 14.0, height: 6.2)
            let botRect = NSRect(x: 2.0, y: 1.8, width: 14.0, height: 6.2)

            let topPath = NSBezierPath(roundedRect: topRect, xRadius: 1.6, yRadius: 1.6)
            let botPath = NSBezierPath(roundedRect: botRect, xRadius: 1.6, yRadius: 1.6)
            topPath.lineWidth = 1.35
            botPath.lineWidth = 1.35

            NSColor.black.setStroke()
            topPath.stroke()
            botPath.stroke()

            if active {
                NSColor.black.withAlphaComponent(0.28).setFill()
                topPath.fill()
                botPath.fill()

                // Crisp center split beam
                let splitLine = NSBezierPath()
                splitLine.move(to: NSPoint(x: 0.8, y: 9.0))
                splitLine.line(to: NSPoint(x: 17.2, y: 9.0))
                splitLine.lineWidth = 1.2
                splitLine.stroke()
            } else {
                // Dashed center line in standby mode
                let splitLine = NSBezierPath()
                let pattern: [CGFloat] = [2.0, 1.5]
                splitLine.setLineDash(pattern, count: 2, phase: 0)
                splitLine.move(to: NSPoint(x: 1.5, y: 9.0))
                splitLine.line(to: NSPoint(x: 16.5, y: 9.0))
                splitLine.lineWidth = 1.0
                splitLine.stroke()
            }
            return true
        }
        img.isTemplate = true
        return img
    }

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = makeMenuBarIcon(active: false)
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.title = ""

        let menu = NSMenu()
        statusMenuItem = NSMenuItem(title: L10n.statusIdle, action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)
        menu.addItem(.separator())

        toggleMenuItem = NSMenuItem(title: L10n.menuEnable, action: #selector(onToggle), keyEquivalent: "")
        toggleMenuItem.target = self
        menu.addItem(toggleMenuItem)

        let rescueItem = NSMenuItem(title: L10n.menuRescue, action: #selector(onRescueWindows), keyEquivalent: "")
        rescueItem.target = self
        menu.addItem(rescueItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: L10n.menuQuit, action: #selector(onQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        refreshMenu()
    }

    private func refreshMenu() {
        if controller.isSplitActive {
            statusItem.button?.image = makeMenuBarIcon(active: true)
            statusItem.button?.title = " 2×4K"
            statusMenuItem.title = L10n.statusActive
            toggleMenuItem.title = L10n.menuDisable
        } else {
            statusItem.button?.image = makeMenuBarIcon(active: false)
            statusItem.button?.title = ""
            let found = controller.findSculptorDisplay() != nil
            statusMenuItem.title = found ? L10n.statusReady : L10n.statusIdle
            toggleMenuItem.title = L10n.menuEnable
        }
    }

    @objc private func onToggle() {
        controller.toggleSplit()
    }

    @objc private func onRescueWindows() {
        controller.rescueWindowsFromParkedScreen(promptAccessibilityIfNeeded: true)
    }

    @objc private func onQuit() {
        if controller.isSplitActive {
            controller.stopSplit(reason: "退出应用")
        }
        NSApp.terminate(nil)
    }

    private func registerGlobalHotKey() {
        // Ctrl + Option + Cmd + Q (kVK_ANSI_Q = 12)
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), carbonHotKeyCallback, 1, &eventType, nil, nil)
        let hotKeyID = EventHotKeyID(signature: OSType(0x53435350), id: 1)
        let mods = UInt32(cmdKey | optionKey | controlKey)
        RegisterEventHotKey(UInt32(kVK_ANSI_Q), mods, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    private func setupSignalHandlers() {
        signal(SIGTERM, SIG_IGN)
        signal(SIGINT, SIG_IGN)
        let srcTerm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        srcTerm.setEventHandler { [weak self] in
            self?.controller.stopSplit(reason: "SIGTERM")
            NSApp.terminate(nil)
        }
        srcTerm.resume()
        Self.signalSources.append(srcTerm)
    }
    private static var signalSources: [DispatchSourceSignal] = []
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
