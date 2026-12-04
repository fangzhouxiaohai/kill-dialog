import Cocoa
import WebKit
import ApplicationServices
import Security
import Darwin

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, WKScriptMessageHandler {

    static var shared: AppDelegate!

    var statusItem: NSStatusItem!
    var window: NSWindow?
    var webView: WKWebView?
    private var globalKeyMonitor: Any?
    private var localKeyMonitor: Any?
    private var permissionTimer: Timer?
    private var initialPage = "overview"
    private var lastPermission: AX.PermissionStatus?
    private var lastTrust: Bool?
    private var lastWatching: Bool?
    private var requestedTrust = false
    private var returningFromPermissionSettings = false
    private var instanceLock: FileHandle?
    private var reopenObserver: NSObjectProtocol?
    private static let showExisting = Notification.Name("dev.killdialog.app.show-existing")
    private var logTimer: Timer?
    private var probeHits: [String: AXUIElement] = [:]
    private var probeTargets: [String: Probe.Target] = [:]
    private var lastProbe: [String: ProbeItem] = [:]
    private var capturePayload: CaptureController.Payload?
    private var captureOverlay: WebOverlay?
    private var captureWindow: AXUIElement?
    private var toasts: [String] = []
    private var activity: NSObjectProtocol?

    // MARK: 启动

    func applicationDidFinishLaunching(_ notification: Notification) {
        let diagnostic = ["--probe-test", "--close-test", "--capture-test"].contains { CommandLine.arguments.contains($0) }
        guard claimInstance(showWindow: !diagnostic) else { NSApp.terminate(nil); return }
        AppDelegate.shared = self
        // 常驻后台工具必须关掉 App Nap，否则无窗口时定时器/事件会被系统节流
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "monitor popups")
        buildStatusItem()
        installLocalHotkey()
        Watcher.shared.eventHandler = { [weak self] c in self?.pushCandidate(c) }
        refreshPermission()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.refreshPermission()
        }
        // 诊断用：--close-test com.apple.calculator —— 对指定应用的第一个窗口执行一次关闭
        if let i = CommandLine.arguments.firstIndex(of: "--close-test"), CommandLine.arguments.count > i + 1 {
            let bundle = CommandLine.arguments[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundle }),
                      let win = AX.windows(of: app.processIdentifier).first else {
                    FileHandle.standardError.write("close-test: app window not found\n".data(using: .utf8)!)
                    NSApp.terminate(nil); return
                }
                let r = Actuator.close(window: win, pid: app.processIdentifier)
                FileHandle.standardError.write("close-test: ok=\(r.ok) detail=\(r.detail) \(r.latencyMs)ms\n".data(using: .utf8)!)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
            }
        }
        // 诊断：--probe-test 打印一次探测结果后退出（不需要开界面）
        if CommandLine.arguments.contains("--probe-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                let t0 = Date()
                let tw = Date()
                _ = AX.windows(of: 1001).count                     // 预热
                let warm = Int(Date().timeIntervalSince(tw) * 1000)
                var webCount = 0
                let tw2 = Date()
                for app in NSWorkspace.shared.runningApplications {
                    guard WebScanner.supports(app) else { continue }
                    let b = app.bundleIdentifier ?? ""
                    webCount += WebScanner.overlays(pid: app.processIdentifier, appName: app.localizedName ?? "", bundleId: b).count
                }
                let webMs = Int(Date().timeIntervalSince(tw2) * 1000)
                let (r, _) = Probe.run()
                FileHandle.standardError.write("timing: webScan=\(webMs)ms overlays=\(webCount) warm=\(warm)ms total=\(Int(Date().timeIntervalSince(t0) * 1000))ms\n".data(using: .utf8)!)
                FileHandle.standardError.write("probe: \(r.items.count) items in \(r.tookMs)ms\n".data(using: .utf8)!)
                for it in r.items.prefix(12) {
                    let line = "  [\(it.locked ? "锁" : it.verdict)] \(String(format: "%.2f", it.score)) \(it.appName) | \(it.title.prefix(36)) | \(it.reason.prefix(40))\n"
                    FileHandle.standardError.write(line.data(using: .utf8)!)
                }
                exit(0)
            }
        }
        // 诊断：--capture-test x y w h（屏幕坐标，左上原点）验证"框选能不能识别"
        if let i = CommandLine.arguments.firstIndex(of: "--capture-test"), CommandLine.arguments.count > i + 4 {
            let v = (1...4).compactMap { Double(CommandLine.arguments[i + $0]) }
            if v.count == 4 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    let sel = CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
                    let c = CaptureController.shared
                    let payload = c.analyze(sel: sel)
                    FileHandle.standardError.write("capture-test: web=\(payload?.web ?? false) button=\(CaptureController.lastOverlay != nil) app=\(payload?.appName ?? "-") text=\(String((payload?.text ?? "-").prefix(60)))\n".data(using: .utf8)!)
                    exit(0)
                }
            }
        }
        // 只有显式带 --ask-permission 时才弹一次系统授权框（用于首次安装设置）
        if CommandLine.arguments.contains("--ask-permission") { requestTrustOnce() }
        let firstRun = !FileManager.default.fileExists(atPath: Store.shared.dataDir.appendingPathComponent("config.json").path)
        let defaults = UserDefaults.standard
        let introduce = firstRun && !defaults.bool(forKey: "didPresentInitialWindow")
        if !diagnostic && (introduce || CommandLine.arguments.contains("--show")) {
            if introduce { defaults.set(true, forKey: "didPresentInitialWindow") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.openMain(page: "overview") }
        }
    }

    private func claimInstance(showWindow: Bool) -> Bool {
        // Previous releases did not take a lock. Reuse an already launched older copy as well.
        let current = NSRunningApplication.current
        let existing = Self.otherInstances().first { app in
            guard app.isFinishedLaunching, let started = app.launchDate, let ours = current.launchDate else { return false }
            return started < ours || (started == ours && app.processIdentifier < current.processIdentifier)
        }
        let session = "dev.killdialog.app.\(getuid())"
        func showExisting(_ app: NSRunningApplication?) {
            guard showWindow else { return }
            DistributedNotificationCenter.default().postNotificationName(Self.showExisting,
                object: session, userInfo: nil, deliverImmediately: true)
            app?.activate(options: [.activateAllWindows])
        }
        if let existing { showExisting(existing); return false }
        switch MachineInstanceLock.take(at: "/private/tmp/dev.killdialog.app.instance.lock") {
        case .acquired(let file):
            instanceLock = file
        case .occupied:
            showExisting(Self.otherInstances().first)
            return false
        case .unavailable(let error):
            FileHandle.standardError.write(Data("KillDialog: cannot acquire instance lock (errno \(error))\n".utf8))
            return false
        }
        reopenObserver = DistributedNotificationCenter.default().addObserver(forName: Self.showExisting,
            object: session, queue: .main) { [weak self] _ in self?.openMain(page: "overview") }
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard statusItem != nil else { return }
        let force = returningFromPermissionSettings
        returningFromPermissionSettings = false
        refreshPermission(forceRefresh: force)
    }

    @discardableResult
    private func refreshPermission(forceRefresh: Bool = false) -> Bool {
        let detail = AX.permissionStatus(forceRefresh: forceRefresh)
        let trusted = detail.system || detail.windowRead
        let changed = lastPermission.map { $0 != detail } ?? true
        if changed {
            let event = lastPermission == nil ? "startup" : "change"
            let error = detail.error.map(String.init) ?? "none"
            let line = "ts=\(Int(Date().timeIntervalSince1970)) event=\(event) trusted=\(trusted) axTrusted=\(detail.system) windowRead=\(detail.windowRead) axError=\(error) pid=\(getpid()) ppid=\(getppid()) path=\(Bundle.main.bundlePath)\n"
            let url = Store.shared.dataDir.appendingPathComponent("perm.log")
            let fd = Darwin.open(url.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
            if fd >= 0 {
                let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                try? output.write(contentsOf: Data(line.utf8))
                try? output.close()
            }
            lastPermission = detail
        }
        if trusted && !Watcher.shared.running { Watcher.shared.start() }
        if !trusted && Watcher.shared.running { Watcher.shared.stop() }
        if lastTrust != trusted { updateGlobalHotkey(trusted) }
        let watching = Watcher.shared.running
        if changed || lastWatching != watching {
            lastTrust = trusted
            lastWatching = watching
            rebuildMenu()
            pushEvent("perm", ["trusted": trusted, "watching": watching])
        }
        return trusted
    }

    private func maxModeString(_ s: String) -> String { s.isEmpty ? "shadow" : s }

    // MARK: 托盘

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "shield.lefthalf.filled", accessibilityDescription: "Kill-Dialog")
            button.image?.isTemplate = true
            button.toolTip = "Kill-Dialog"
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        rebuildMenu()
    }

    func menuWillOpen(_ menu: NSMenu) { rebuildMenu() }

    private func rebuildMenu() {
        guard let menu = statusItem?.menu else { return }
        menu.removeAllItems()
        let cfg = Store.shared.config
        let stats = Store.shared.stats()
        let today = stats["today"] as? Int ?? 0
        let trusted = lastTrust ?? AX.isTrusted()

        let stateText: String
        if !trusted { stateText = "桌面监视未启动"
        } else if cfg.isPaused { stateText = "已暂停"
        } else if cfg.mode == "auto" { stateText = "保护中" }
        else if cfg.mode == "shadow" { stateText = "观察中" }
        else { stateText = "已关闭自动处理" }
        menu.addItem(info(stateText + " · 今日已关闭 \(today)"))
        if !trusted { menu.addItem(info("未授权辅助功能，点这里去授权 →", action: #selector(openPermission))) }
        menu.addItem(.separator())
        menu.addItem(action("一键探测当前屏幕", #selector(menuProbe), "P"))
        menu.addItem(action("一键截取一个区域", #selector(menuCapture), "S"))
        menu.addItem(.separator())
        let pauseTitle = cfg.paused ? "恢复监视" : "暂停 30 分钟"
        menu.addItem(action(pauseTitle, #selector(menuPause), "K"))
        let modeItem = action(cfg.mode == "auto" ? "切换到观察模式" : "切换到自动关闭", #selector(menuToggleMode), "")
        menu.addItem(modeItem)
        menu.addItem(.separator())
        menu.addItem(action("打开主界面", #selector(menuOpenMain), ""))
        menu.addItem(action(cfg.mode == "shadow" ? "打开「本可关闭」列表" : "打开事件日志", #selector(menuOpenLogs), ""))
        menu.addItem(.separator())
        menu.addItem(action("退出", #selector(menuQuit), "Q"))
    }

    private func info(_ title: String, action: Selector? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = action == nil ? nil : self
        i.isEnabled = action != nil
        return i
    }

    private func action(_ title: String, _ sel: Selector, _ key: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key.lowercased())
        if !key.isEmpty { i.keyEquivalentModifierMask = [.command, .shift] }
        i.target = self
        return i
    }

    @objc private func menuProbe() { runProbeUI() }
    @objc private func menuCapture() { startCapture() }
    @objc private func menuOpenLogs() { openMain(page: "logs") }
    @objc private func menuOpenMain() { openMain(page: "overview") }

    @objc private func menuPause() {
        var c = Store.shared.config
        if c.paused { c.paused = false; c.pauseUntil = 0 }
        else { c.paused = true; c.pauseUntil = Date().timeIntervalSince1970 + 1800 }
        Store.shared.saveConfig(c)
        rebuildMenu()
        pushEvent("state", ["paused": c.paused, "mode": c.mode])
    }

    @objc private func menuToggleMode() {
        var c = Store.shared.config
        c.mode = (c.mode == "auto") ? "shadow" : "auto"
        Store.shared.saveConfig(c)
        rebuildMenu()
        pushEvent("state", ["mode": c.mode])
    }

    @objc private func menuQuit() { NSApp.terminate(nil) }

    private func requestTrustOnce() {
        guard !requestedTrust, !refreshPermission(forceRefresh: true) else { return }
        requestedTrust = true
        AX.requestTrust()
    }

    @objc private func openPermission() {
        requestTrustOnce()
        returningFromPermissionSettings = true
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: 热键

    private func updateGlobalHotkey(_ trusted: Bool) {
        if trusted && globalKeyMonitor == nil {
            globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
                _ = self?.handleHotkey(e)
            }
        } else if !trusted, let monitor = globalKeyMonitor {
            NSEvent.removeMonitor(monitor)
            globalKeyMonitor = nil
        }
    }

    private func installLocalHotkey() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if self?.handleHotkey(e) == true { return nil }
            return e
        }
    }

    @discardableResult
    private func handleHotkey(_ e: NSEvent) -> Bool {
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard f.contains(.command), f.contains(.shift) else { return false }
        switch e.charactersIgnoringModifiers?.lowercased() {
        case "p": runProbeUI(); return true
        case "s": startCapture(); return true
        case "k": menuPause(); return true
        default: return false
        }
    }

    // MARK: 主窗口

    func openMain(page: String) {
        initialPage = page
        if window == nil { buildMainWindow() }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        pushEvent("navigate", ["page": page])
        refreshPermission()
    }

    private func buildMainWindow() {
        let rect = CGRect(x: 0, y: 0, width: 1360, height: 880)
        let w = NSWindow(contentRect: rect,
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Kill-Dialog"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = false
        w.backgroundColor = NSColor(calibratedRed: 0.055, green: 0.063, blue: 0.075, alpha: 1)
        w.minSize = CGSize(width: 1040, height: 660)
        w.center()

        let cfg = WKWebViewConfiguration()
        let ucc = WKUserContentController()
        ucc.add(self, name: "kd")
        cfg.userContentController = ucc
        cfg.preferences.setValue(true, forKey: "developerExtrasEnabled")

        let web = WKWebView(frame: rect, configuration: cfg)
        web.wantsLayer = true
        web.layer?.backgroundColor = NSColor(calibratedRed: 0.055, green: 0.063, blue: 0.075, alpha: 1).cgColor
        web.autoresizingMask = [.width, .height]
        w.contentView = web
        self.webView = web
        self.window = w

        if let html = Bundle.main.path(forResource: "index", ofType: "html", inDirectory: "ui") {
            let dir = URL(fileURLWithPath: html).deletingLastPathComponent()
            web.loadFileURL(URL(fileURLWithPath: html), allowingReadAccessTo: dir)
        }
    }

    // MARK: 探测 / 截取

    func runProbeUI() {
        guard AX.isTrusted() else {
            openMain(page: "settings")
            return
        }
        let (result, targets) = Probe.run()
        probeTargets = targets
        lastProbe = Dictionary(uniqueKeysWithValues: result.items.map { ($0.id, $0) })
        openMain(page: "overview")
        pushEvent("probe", jsonObj(result))
    }

    func startCapture() {
        guard AX.isTrusted() else { openMain(page: "settings"); return }
        window?.orderOut(nil)
        CaptureController.shared.begin { [weak self] payload in
            guard let self = self else { return }
            guard let p = payload else {
                self.openMain(page: "overview")
                self.flash("选区内没有可识别的弹窗")
                return
            }
            self.presentCapture(p, window: CaptureController.lastWindow, overlay: CaptureController.lastOverlay)
        }
    }

    func presentCapture(_ payload: CaptureController.Payload, window: AXUIElement?, overlay: WebOverlay?) {
        capturePayload = payload
        captureWindow = window
        captureOverlay = overlay
        openMain(page: "overview")
        pushEvent("capture", jsonObj(payload))
    }

    // MARK: 事件推送

    func flash(_ text: String) {
        pushEvent("toast", ["text": text])
    }

    func pushCandidate(_ c: Candidate) {
        var dict = jsonObj(c) as? [String: Any] ?? [:]
        dict["categoryZh"] = c.category?.zh ?? "—"
        dict["verdictZh"] = verdictZh(c.verdict)
        dict["edgeZh"] = Judge.shared.edgeZh(c.edge)
        pushEvent("candidate", dict)
    }

    private func verdictZh(_ v: Verdict) -> String {
        switch v {
        case .auto: return "自动关闭"
        case .suggest: return "建议关闭"
        case .ignore: return "忽略"
        case .neverTouch: return "硬保护"
        case .userInitiated: return "用户触发"
        case .outOfScope: return "范围外"
        }
    }

    func pushEvent(_ name: String, _ payload: Any) {
        let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
        let json = String(data: data, encoding: .utf8) ?? "{}"
        DispatchQueue.main.async {
            let n = self.jsonString(name)
            self.webView?.evaluateJavaScript("window.kd && window.kd._e(\(n), \(json));")
        }
    }

    private func jsonString(_ s: String) -> String {
        let d = (try? JSONEncoder().encode(s)) ?? Data("\"\"".utf8)
        return String(data: d, encoding: .utf8) ?? "\"\""
    }

    func jsonObj<T: Encodable>(_ v: T) -> Any {
        let d = (try? JSONEncoder().encode(v)) ?? Data("{}".utf8)
        return (try? JSONSerialization.jsonObject(with: d)) ?? [:]
    }

    // MARK: - JS 桥

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let method = body["m"] as? String else { return }
        let params = body["p"] as? [String: Any] ?? [:]
        let callId = body["id"] as? Int ?? -1
        let result = handle(method: method, params: params)
        if callId >= 0 {
            let data = (try? JSONSerialization.data(withJSONObject: result)) ?? Data("{}".utf8)
            let json = String(data: data, encoding: .utf8) ?? "{}"
            DispatchQueue.main.async {
                self.webView?.evaluateJavaScript("window.kd && window.kd._r(\(callId), \(json));")
            }
        }
    }

    private func handle(method: String, params: [String: Any]) -> Any {
        let store = Store.shared
        switch method {
        case "bootstrap":
            return [
                "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.2.2",
                "initialPage": initialPage,
                "trusted": refreshPermission(),
                "watching": Watcher.shared.running,
                "dataDir": store.dataDir.path,
                "config": jsonObj(store.config),
                "stats": store.stats(),
                "rules": jsonObj(store.rules),
                "logs": jsonObj(store.recent(60)),
                "suggestions": jsonObj(store.suggestions(12)),
                "categories": Category.allCases.map { ["id": $0.rawValue, "zh": $0.zh, "on": store.config.categoryOn($0)] }
            ]

        case "stats":
            return store.stats()

        case "logs":
            let filter = params["filter"] as? String ?? "all"
            var list = store.recent(400)
            switch filter {
            case "closed": list = list.filter { $0.acted && $0.ok }
            case "blocked": list = list.filter { $0.verdict == Verdict.neverTouch.rawValue }
            case "shadow": list = list.filter { $0.verdict == Verdict.auto.rawValue && !$0.acted }
            case "suggest": list = list.filter { $0.verdict == Verdict.suggest.rawValue }
            default: break
            }
            return ["items": jsonObj(list)]

        case "rules.list":
            return ["items": jsonObj(store.rules)]

        case "rules.toggle":
            if let id = params["id"] as? String, let on = params["enabled"] as? Bool {
                store.toggleRule(id, enabled: on)
            }
            return ["ok": true]

        case "rules.remove":
            if let id = params["id"] as? String { store.removeRule(id) }
            return ["ok": true]

        case "rules.add":
            if let r = makeRule(from: params) {
                store.addRule(r)
                return ["ok": true, "id": r.id, "title": r.title]
            }
            return ["ok": false]

        case "config.set":
            var c = store.config
            if let m = params["mode"] as? String { c.mode = m }
            if let t = params["threshold"] as? String { c.threshold = t }
            if let p = params["pauseInFullscreen"] as? Bool { c.pauseInFullscreen = p }
            if let fallback = params["browserWebFallback"] as? Bool { c.browserWebFallback = fallback }
            else if params["browserWebFallback"] is NSNull { c.browserWebFallback = nil }
            if let cats = params["categories"] as? [String: Bool] { c.categories = cats }
            if let apps = params["appEnabled"] as? [String: Bool] { c.appEnabled = apps }
            store.saveConfig(c)
            refreshPermission()
            rebuildMenu()
            return ["ok": true, "config": jsonObj(c)]

        case "pause":
            var c = store.config
            let minutes = params["minutes"] as? Int ?? 30
            if minutes <= 0 { c.paused = false; c.pauseUntil = 0 }
            else { c.paused = true; c.pauseUntil = Date().timeIntervalSince1970 + Double(minutes * 60) }
            store.saveConfig(c)
            rebuildMenu()
            return ["ok": true, "paused": c.paused]

        case "probe.run":
            guard AX.isTrusted() else { return ["error": "no-permission"] }
            let (result, targets) = Probe.run()
            probeTargets = targets
            lastProbe = Dictionary(uniqueKeysWithValues: result.items.map { ($0.id, $0) })
            return jsonObj(result)

        case "probe.act":
            return probeAct(params)

        case "apps.list":
            var items: [[String: Any]] = []
            let dayStart = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
            for app in NSWorkspace.shared.runningApplications {
                guard app.activationPolicy == .regular, let b = app.bundleIdentifier else { continue }
                if b.hasPrefix("dev.killdialog") { continue }
                let today = Store.shared.logs.filter { $0.bundleId == b && $0.ts >= dayStart }.count
                items.append(["name": app.localizedName ?? b, "bundleId": b, "today": today])
            }
            items.sort { ($0["name"] as? String ?? "") < ($1["name"] as? String ?? "") }
            return ["apps": items]

        case "capture.test":
            guard let p = capturePayload else { return ["ok": false, "detail": "没有待登记的截取"] }
            guard !p.locked else { return ["ok": false, "detail": p.lockReason] }
            if let overlay = captureOverlay {
                let result = WebScanner.close(overlay)
                Store.shared.appendLog(LogEntry(id: p.id, ts: Date().timeIntervalSince1970,
                                                appName: p.appName, bundleId: p.bundleId,
                                                title: p.windowTitle, text: String(p.text.prefix(120)),
                                                category: p.categoryZh, verdict: Verdict.auto.rawValue,
                                                reason: "截取登记前试关 · " + result.detail,
                                                acted: true, ok: result.ok, latencyMs: result.latencyMs, score: 1))
                return ["ok": result.ok, "detail": result.detail]
            }
            guard let win = captureWindow, let rule = p.rule(strict: "text") else {
                return ["ok": false, "detail": "原弹窗已经不在了"]
            }
            let pid = AX.pidOf(win)
            guard let app = NSRunningApplication(processIdentifier: pid) else {
                return ["ok": false, "detail": "原应用已经退出"]
            }
            let current = Candidate(id: p.id, ts: Date().timeIntervalSince1970, ageMs: 0,
                                    pid: pid, appName: app.localizedName ?? "", bundleId: app.bundleIdentifier ?? "",
                                    window: AX.meta(win, screen: AX.screenFrame), text: AX.text(of: win))
            guard rule.matches(current) else { return ["ok": false, "detail": "原弹窗已关闭或内容已变化"] }
            let r = Actuator.close(window: win, pid: pid)
            Store.shared.appendLog(LogEntry(id: p.id, ts: Date().timeIntervalSince1970,
                                            appName: p.appName, bundleId: p.bundleId,
                                            title: p.windowTitle, text: String(p.text.prefix(120)),
                                            category: p.categoryZh, verdict: Verdict.auto.rawValue,
                                            reason: "截取登记前试关", acted: true, ok: r.ok, latencyMs: r.latencyMs, score: 1.0))
            return ["ok": r.ok, "detail": r.detail]

        case "capture.import":
            guard let window else { return ["ok": false] }
            ScreenshotImport.pick(from: window, completion: { [weak self] lines in
                guard let self else { return }
                let (result, targets) = Probe.run()
                let matches = result.items.filter { item in
                    guard let target = targets[item.id] else { return false }
                    let text = target.overlay?.text ?? target.window.map { AX.text(of: $0) } ?? item.text
                    return ScreenshotText.matches(lines, text: item.title + " " + text)
                }
                if matches.count == 1, let item = matches.first, let target = targets[item.id] {
                    let rect = CGRect(x: item.x, y: item.y, width: item.w, height: item.h)
                    let app = NSRunningApplication(processIdentifier: target.pid)
                    let meta: WindowMeta
                    if let overlay = target.overlay { meta = overlay.meta }
                    else if let element = target.window { meta = AX.meta(element, screen: AX.screen(containing: rect)) }
                    else { return }
                    let text = target.overlay?.text ?? target.window.map { AX.text(of: $0) } ?? item.text
                    let candidate = Candidate(id: item.id, ts: Date().timeIntervalSince1970, ageMs: 0, pid: target.pid,
                                              appName: item.appName, bundleId: app?.bundleIdentifier ?? "", window: meta,
                                              text: text, edge: AX.edge(of: meta, screen: target.overlay?.webArea ?? AX.screen(containing: rect)))
                    let payload = CaptureController.shared.payload(for: candidate, rect: rect, web: target.overlay != nil)
                    self.presentCapture(payload, window: target.window, overlay: target.overlay)
                } else {
                    ScreenshotImport.chooseApplication(lines: lines, from: window) { rule in
                        Store.shared.addRule(rule)
                        self.pushEvent("navigate", ["page": "rules"])
                        self.flash("已加入自动关闭名单")
                    }
                }
            }, failure: { [weak self] message in self?.flash(message) })
            return ["ok": true]

        case "capture.begin":
            startCapture()
            return ["ok": true]

        case "capture.register":
            guard let p = capturePayload, !p.locked else { return ["ok": false] }
            let strict = params["strict"] as? String ?? "text"
            guard let rule = p.rule(strict: strict) else { return ["ok": false, "detail": "目标特征不足"] }
            let saved = store.addRule(rule)
            capturePayload = nil
            captureOverlay = nil
            captureWindow = nil
            return ["ok": true, "title": saved.title]

        case "permission.refresh", "app.restart":
            let trusted = refreshPermission(forceRefresh: true)
            return ["trusted": trusted, "watching": Watcher.shared.running]

        case "open.permission":
            openPermission()
            return ["ok": true]

        case "permission.diag":
            let detail = AX.permissionStatus()
            return ["trusted": detail.system || detail.windowRead,
                    "axTrusted": detail.system,
                    "axError": detail.error as Any,
                    "windowRead": detail.windowRead,
                    "pid": ProcessInfo.processInfo.processIdentifier,
                    "path": Bundle.main.bundlePath,
                    "cdhash": Self.cdhash(),
                    "launchedFromVolume": Bundle.main.bundlePath.hasPrefix("/Volumes/"),
                    "runningCopies": Self.runningCopies()]

        case "open.dataDir":
            NSWorkspace.shared.open(store.dataDir)
            return ["ok": true]

        case "clear.data":
            store.clearAll()
            return ["ok": true]

        case "close.candidate":
            if let id = params["id"] as? String, let win = probeHits[id] {
                let pid = AX.pidOf(win)
                let r = Actuator.close(window: win, pid: pid)
                return ["ok": r.ok, "detail": r.detail]
            }
            return ["ok": false, "detail": "窗口已不在"]

        default:
            return ["error": "unknown method \(method)"]
        }
    }

    private func probeAct(_ params: [String: Any]) -> Any {
        let ids = params["ids"] as? [String] ?? []
        let action = params["action"] as? String ?? "close"
        var closed = 0, failed = 0, rules = 0
        for id in ids {
            guard let item = lastProbe[id], let target = probeTargets[id] else { continue }
            switch action {
            case "close":
                var ok = false
                var detail = ""
                guard !item.locked else { failed += 1; continue }
                if let overlay = target.overlay {
                    let result = WebScanner.close(overlay)
                    ok = result.ok; detail = result.detail
                } else if let win = target.window {
                    let r = Actuator.close(window: win, pid: target.pid)
                    ok = r.ok; detail = r.detail
                }
                if ok { closed += 1 } else { failed += 1 }
                Store.shared.appendLog(LogEntry(
                    id: id, ts: Date().timeIntervalSince1970, appName: item.appName,
                    bundleId: "", title: item.title, text: item.text,
                    category: item.categoryZh, verdict: Verdict.auto.rawValue,
                    reason: "一键探测手动关闭 · " + detail, acted: true, ok: ok, latencyMs: 0, score: 1.0))
            case "addRule":
                if !item.locked, let r = ruleFromProbe(item) { Store.shared.addRule(r); rules += 1 }
            case "never":
                var c = Store.shared.config
                if let b = bundleOf(item.appName) { c.appEnabled[b] = false; Store.shared.saveConfig(c) }
            default: break
            }
        }
        rebuildMenu()
        return ["ok": true, "closed": closed, "failed": failed, "rules": rules]
    }

    private func bundleOf(_ appName: String) -> String? {
        NSWorkspace.shared.runningApplications.first { $0.localizedName == appName }?.bundleIdentifier
    }

    private func ruleFromProbe(_ item: ProbeItem) -> Rule? {
        guard let bundle = bundleOf(item.appName) else { return nil }
        var kw = item.text
        if let hit = Judge.keywords.values.flatMap({ $0 }).first(where: { item.text.localizedCaseInsensitiveContains($0) }) {
            kw = hit
        }
        return Rule(id: "probe-" + UUID().uuidString.prefix(8).lowercased(),
                    title: "探测：" + String(item.title.prefix(20)),
                    source: "user_probe", scope: bundle, bundleId: bundle,
                    windowTitleContains: "", textContains: String(kw.prefix(24)),
                    anchor: "", minW: 0, minH: 0,
                    category: Category(rawValue: item.category) ?? .marketing,
                    enabled: true, createdAt: Date().timeIntervalSince1970, hits: 0)
    }

    private func makeRule(from params: [String: Any]) -> Rule? {
        guard let bundle = params["bundleId"] as? String, !bundle.isEmpty else { return nil }
        return Rule(id: "rule-" + UUID().uuidString.prefix(8).lowercased(),
                    title: params["title"] as? String ?? "新规则",
                    source: params["source"] as? String ?? "user_probe",
                    scope: bundle, bundleId: bundle,
                    windowTitleContains: params["windowTitleContains"] as? String ?? "",
                    textContains: params["textContains"] as? String ?? "",
                    anchor: params["anchor"] as? String ?? "",
                    minW: params["minW"] as? Double ?? 0, minH: params["minH"] as? Double ?? 0,
                    category: Category(rawValue: params["category"] as? String ?? "marketing") ?? .marketing,
                    enabled: true, createdAt: Date().timeIntervalSince1970, hits: 0)
    }

    // 当前运行副本的签名哈希，供诊断辨别构建。
    static func cdhash() -> String {
        guard let url = Bundle.main.executableURL else { return "" }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let c = code else { return "" }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(c, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let d = info as? [String: Any],
              let cd = d[kSecCodeInfoUnique as String] as? Data else { return "" }
        return cd.map { String(format: "%02x", $0) }.joined()
    }

    private static func otherInstances() -> [NSRunningApplication] {
        guard let bundle = Bundle.main.bundleIdentifier else { return [] }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundle).filter {
            !$0.isTerminated && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
        }
    }

    static func runningCopies() -> [String] {
        otherInstances().map { "\($0.bundleURL?.path ?? Bundle.main.bundlePath) (PID \($0.processIdentifier))" }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openMain(page: "overview")
        return true
    }
}

private enum MachineInstanceLock {
    case acquired(FileHandle)
    case occupied
    case unavailable(Int32)

    static func take(at path: String) -> MachineInstanceLock {
        let flags = O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC
        var fd = Darwin.open(path, flags | O_CREAT | O_EXCL, 0o444)
        if fd >= 0 {
            // Other login sessions must be able to lock the file even with a restrictive umask.
            guard fchmod(fd, 0o444) == 0 else {
                let error = errno
                Darwin.close(fd)
                return .unavailable(error)
            }
        } else if errno == EEXIST {
            fd = Darwin.open(path, flags)
        }
        guard fd >= 0 else { return .unavailable(errno) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0 else { return .unavailable(errno) }
        guard (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1,
              (info.st_mode & 0o7777) == 0o444 else { return .unavailable(EINVAL) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            return errno == EWOULDBLOCK ? .occupied : .unavailable(errno)
        }
        return .acquired(file)
    }
}
