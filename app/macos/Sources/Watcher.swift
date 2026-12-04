import Cocoa
import ApplicationServices

final class Watcher {
    static let shared = Watcher()

    private struct VisibleWindow {
        var id: CGWindowID
        var pid: pid_t
        var rect: CGRect
    }

    private struct Appearance {
        var first: Double
        var last: Double
        var initial: Bool
        var userInitiated: Bool
        var logged: Verdict?
        var acted = false
    }

    private let queue = DispatchQueue(label: "dev.killdialog.watch", qos: .utility)
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    private var states: [String: Appearance] = [:]
    private var baseline: Set<CGWindowID> = []
    private var observers: [pid_t: AXObserver] = [:]
    private var activeWebPID: pid_t?
    private var webReady = false
    private var initialPoll = true
    var eventHandler: ((Candidate) -> Void)?

    var running: Bool {
        lock.lock()
        defer { lock.unlock() }
        return timer != nil
    }

    func start() {
        lock.lock()
        defer { lock.unlock() }
        guard timer == nil else { return }
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now(), repeating: .milliseconds(1300), leeway: .milliseconds(200))
        source.setEventHandler { [weak self] in self?.scan() }
        timer = source
        source.resume()
    }

    func stop() {
        lock.lock()
        timer?.cancel()
        timer = nil
        lock.unlock()
        queue.async {
            for observer in self.observers.values {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            }
            self.observers.removeAll()
            self.states.removeAll()
            self.baseline.removeAll()
            self.activeWebPID = nil
            self.webReady = false
            self.initialPoll = true
        }
    }

    private func visibleWindows() -> [VisibleWindow] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let pid = item[kCGWindowOwnerPID as String] as? pid_t,
                  pid > 0, pid != ProcessInfo.processInfo.processIdentifier,
                  let id = item[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = item[kCGWindowBounds as String] as? [String: CGFloat],
                  let w = bounds["Width"], let h = bounds["Height"], w > 35, h > 25,
                  (item[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { return nil }
            return VisibleWindow(id: id, pid: pid,
                                 rect: CGRect(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0, width: w, height: h))
        }
    }

    private func scan() {
        guard running else { return }
        let windows = visibleWindows()
        let ids = Set(windows.map(\.id))
        if initialPoll { baseline = ids; initialPoll = false }
        baseline.formIntersection(ids)
        let config = Store.shared.config
        let pids = Set(windows.map(\.pid))
        for pid in Array(observers.keys) where !pids.contains(pid) && NSRunningApplication(processIdentifier: pid) == nil {
            if let observer = observers.removeValue(forKey: pid) {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            }
        }
        for pid in pids where observers[pid] == nil { attach(pid) }

        let now = ProcessInfo.processInfo.systemUptime
        states = states.filter { now - $0.value.last < 15 }
        guard config.mode != "off", !config.isPaused else {
            baseline.formUnion(ids)
            webReady = false
            return
        }
        for (pid, group) in Dictionary(grouping: windows, by: \.pid) {
            guard let app = NSRunningApplication(processIdentifier: pid),
                  app.activationPolicy != .prohibited else { continue }
            let newWindows = group.filter {
                !baseline.contains($0.id) && eligible("native|\($0.id)", now: now, maxAgeMs: config.maxAgeMs)
            }
            guard !newWindows.isEmpty else { continue }
            for element in AX.windows(of: pid) {
                let m = AX.meta(element, screen: AX.screenFrame, checkInput: false)
                let rect = CGRect(x: m.x, y: m.y, width: m.w, height: m.h)
                guard let visible = newWindows.first(where: { overlap(rect, $0.rect) > 0.8 }) else { continue }
                evaluateNative(element, app: app, key: "native|\(visible.id)", initial: false, now: now)
            }
        }

        guard let front = NSWorkspace.shared.frontmostApplication, WebScanner.supports(front) else { return }
        let pid = front.processIdentifier
        let firstScan = !webReady
        if pid != activeWebPID {
            activeWebPID = pid
            AX.enableManualAccessibility(pid)
        }
        let bundle = front.bundleIdentifier ?? ""
        if BrowserPrompt.supports(bundle), config.appEnabled[bundle] != false {
            scanBrowserPrompts(app: front, config: config, now: now)
        }
        let explicitOnly = WebScanner.requiresRegisteredRule(bundle: bundle, config: config)
        if explicitOnly && !Store.shared.rules.contains(where: {
            $0.enabled && $0.bundleId == bundle && ($0.source == "user_probe" || $0.targetKind == "web" || $0.screenshotText != nil || $0.source == "user_capture")
        }) {
            webReady = false
            return
        }
        let overlays = WebScanner.overlays(pid: pid, appName: front.localizedName ?? "",
                                           bundleId: front.bundleIdentifier ?? "", frontWindowOnly: true)
        webReady = true
        let present = Set(overlays.map(\.signature))
        states = states.filter { !$0.key.hasPrefix("web|\(pid)|") || present.contains($0.key) }
        for overlay in overlays {
            evaluate(key: overlay.signature, meta: overlay.meta, text: overlay.text, app: front,
                     scope: overlay.webArea, initial: firstScan, now: now, registrationOnly: explicitOnly || overlay.registrationOnly, confirmedOffer: overlay.confirmedBrowserOffer) {
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                    return Actuator.result(false, "浏览器已切到后台", Date())
                }
                if WebScanner.requiresRegisteredRule(bundle: bundle, config: Store.shared.config) && !explicitOnly {
                    return Actuator.result(false, "网页处理设置已改变", Date())
                }
                return WebScanner.close(overlay)
            }
        }
    }

    private func scanBrowserPrompts(app: NSRunningApplication, config: Config, now: Double) {
        let pid = app.processIdentifier, bundle = app.bundleIdentifier ?? ""
        let prefix = "chrome|\(pid)|"
        let targets = BrowserPrompt.roots(in: AX.windows(of: pid))
        var present = Set<String>()
        for target in targets {
            let key = prefix + "\(CFHash(target.root))|\(target.category.rawValue)"
            present.insert(key)
            guard config.categoryOn(target.category), states[key]?.acted != true else { continue }
            let latest = Store.shared.config
            let shouldClose = BrowserPrompt.permits(target.category, bundle: bundle, config: latest)
            guard latest.mode == "shadow" || shouldClose else { continue }
            var state = states[key] ?? Appearance(first: now, last: now, initial: false, userInitiated: false)
            state.last = now
            if shouldClose {
                guard running, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                      !isFullscreenPaused(latest), lastInputAgeMs() >= latest.userTriggerWindowMs else { continue }
            } else if state.logged != nil { states[key] = state; continue }
            let result = shouldClose ? BrowserPrompt.close(target) : nil
            state.acted = result != nil
            state.logged = .auto
            states[key] = state
            var meta = WindowMeta()
            meta.role = "AXBrowserPrompt"; meta.title = target.category.zh; meta.hasCloseButton = true
            let why = result?.detail ?? "已识别浏览器原生提示"
            let candidate = Candidate(id: UUID().uuidString, ts: Date().timeIntervalSince1970, ageMs: 0, pid: pid,
                appName: app.localizedName ?? "", bundleId: bundle, window: meta, score: 1, category: target.category,
                verdict: .auto, reason: why, acted: result != nil, actionResult: why, latencyMs: result?.latencyMs ?? 0)
            Store.shared.appendLog(LogEntry(id: candidate.id, ts: candidate.ts, appName: candidate.appName,
                bundleId: bundle, title: target.category.zh, text: "", category: target.category.zh, verdict: "auto",
                reason: why, acted: result != nil, ok: result?.ok ?? false, latencyMs: candidate.latencyMs, score: 1))
            DispatchQueue.main.async { self.eventHandler?(candidate) }
        }
        states = states.filter { !$0.key.hasPrefix(prefix) || present.contains($0.key) }
    }

    private func eligible(_ key: String, now: Double, maxAgeMs: Int) -> Bool {
        guard var state = states[key] else {
            states[key] = Appearance(first: now, last: now, initial: false, userInitiated: false)
            return true
        }
        state.last = now
        states[key] = state
        return now - state.first <= Double(maxAgeMs) / 1000 && !state.acted
    }

    private func attach(_ pid: pid_t) {
        guard let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy != .prohibited else { return }
        var observer: AXObserver?
        guard AXObserverCreate(pid, watcherCallback, &observer) == .success, let observer else { return }
        let appElement = AX.appElement(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.35)
        let raw = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXWindowCreatedNotification, kAXSheetCreatedNotification] {
            AXObserverAddNotification(observer, appElement, name as CFString, raw)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        observers[pid] = observer
    }

    fileprivate func received(_ element: AXUIElement) {
        queue.async {
            guard self.running else { return }
            let pid = AX.pidOf(element)
            guard let app = NSRunningApplication(processIdentifier: pid) else { return }
            let m = AX.meta(element, screen: AX.screenFrame, checkInput: false)
            guard ["AXSheet", "AXDialog"].contains(m.role) else {
                // Independent windows are keyed by their visible CG identifier in the scheduled scan.
                return
            }
            let key = "sheet|\(pid)|\(CFHash(element))"
            self.evaluateNative(element, app: app, key: key, initial: false, now: ProcessInfo.processInfo.systemUptime)
        }
    }

    private func evaluateNative(_ element: AXUIElement, app: NSRunningApplication, key: String, initial: Bool, now: Double) {
        // These browsers expose password offers and permissions as ordinary AX windows.
        // Their native chrome is handled only by the scoped prompt reader above.
        if WebScanner.usesExtension(app.bundleIdentifier ?? "") { return }
        var meta = AX.meta(element, screen: AX.screenFrame, checkInput: false)
        guard meta.w > 35, meta.h > 25, !AX.bool(element, kAXMinimizedAttribute),
              !AX.bool(element, kAXHiddenAttribute) else { return }
        let rect = CGRect(x: meta.x, y: meta.y, width: meta.w, height: meta.h)
        let screen = AX.screen(containing: rect)
        let edge = AX.edge(of: meta, screen: screen)
        let registered = Store.shared.rules.contains {
            $0.enabled && ($0.targetKind == "native" || $0.screenshotText?.isEmpty == false) && $0.bundleId == app.bundleIdentifier
        }
        guard registered || Judge.shared.isPopupShaped(meta, screenArea: screen.width * screen.height, edge: edge) ||
              Judge.shared.isCompactCorner(meta, screenArea: screen.width * screen.height, edge: edge) else { return }
        meta.hasCloseButton = meta.hasCloseButton || AX.findCloseButton(element) != nil
        meta.hasFocusedInput = AX.hasFocusedInput(element)
        let text = AX.text(of: element)
        evaluate(key: key, meta: meta, text: text, app: app, scope: screen, initial: initial, now: now) {
            Actuator.close(window: element, pid: app.processIdentifier)
        }
    }

    private func evaluate(key: String, meta: WindowMeta, text: String, app: NSRunningApplication,
                          scope: CGRect, initial: Bool, now: Double, registrationOnly: Bool = false, confirmedOffer: Bool = false, action: () -> Actuator.Result) {
        let config = Store.shared.config
        let focused = app.isActive && (meta.focused || meta.isDialogLike)
        let recentlyUsed = focused && lastInputAgeMs() < config.userTriggerWindowMs
        var state = states[key] ?? Appearance(first: now, last: now, initial: initial, userInitiated: recentlyUsed)
        if state.logged == nil && state.first == now { state.userInitiated = recentlyUsed }
        state.last = now
        defer { states[key] = state }
        guard !state.acted else { return }

        let ts = Date().timeIntervalSince1970
        var candidate = Candidate(id: UUID().uuidString, ts: ts, ageMs: confirmedOffer ? 0 : Int((now - state.first) * 1000),
                                  pid: app.processIdentifier, appName: app.localizedName ?? "",
                                  bundleId: app.bundleIdentifier ?? "", window: meta, text: text,
                                  edge: AX.edge(of: meta, screen: scope))
        Judge.shared.decide(&candidate, config: config, screenArea: scope.width * scope.height,
                            protectedReason: Judge.shared.protectionReason(candidate), userTriggered: !confirmedOffer && state.userInitiated)
        if registrationOnly && candidate.ruleId == nil { return }
        if meta.role == "AXWebOverlay", !meta.hasCloseButton, candidate.category == .cookieConsent,
           candidate.verdict != .neverTouch && config.appEnabled[candidate.bundleId] != false &&
           !config.isPaused && config.mode != "off" {
            candidate.verdict = .suggest
            candidate.reason = "已识别 Cookie 浮层，网页提供隐私选项"
        }
        let verdict = candidate.verdict
        var entry = LogEntry(id: candidate.id, ts: ts, appName: candidate.appName, bundleId: candidate.bundleId,
                             title: meta.title, text: verdict == .neverTouch ? "" : String(text.prefix(120)),
                             category: candidate.category?.zh ?? "—", verdict: verdict.rawValue,
                             reason: candidate.reason, acted: false, ok: false, latencyMs: 0, score: candidate.score)
        let latest = Store.shared.config
        if verdict == .auto, (!state.initial || confirmedOffer || candidate.ruleId != nil), !recentlyUsed, running,
           latest.mode == "auto", !latest.isPaused, latest.appEnabled[candidate.bundleId] != false,
           candidate.ruleId != nil || candidate.category.map(latest.categoryOn) ?? true,
           !isFullscreenPaused(latest) {
            state.acted = true
            let result = action()
            entry.acted = true; entry.ok = result.ok; entry.latencyMs = result.latencyMs
            entry.reason += " · " + result.detail
            candidate.acted = true; candidate.actionResult = result.detail; candidate.latencyMs = result.latencyMs
            if result.ok, let rule = candidate.ruleId { Store.shared.bumpHit(rule) }
        } else if state.logged == verdict || [.ignore, .outOfScope, .userInitiated].contains(verdict) {
            return
        }
        state.logged = verdict
        Store.shared.appendLog(entry)
        let delivered = candidate
        DispatchQueue.main.async { self.eventHandler?(delivered) }
    }

    private func isFullscreenPaused(_ config: Config) -> Bool {
        guard config.pauseInFullscreen, let app = NSWorkspace.shared.frontmostApplication,
              let window = AX.attr(AX.appElement(app.processIdentifier), kAXFocusedWindowAttribute),
              CFGetTypeID(window) == AXUIElementGetTypeID() else { return false }
        return AX.bool(window as! AXUIElement, "AXFullScreen")
    }

    private func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let intersection = a.intersection(b)
        let largest = max(a.width * a.height, b.width * b.height)
        return intersection.isNull || largest <= 0 ? 0 : intersection.width * intersection.height / largest
    }

    func lastInputAgeMs() -> Int {
        let seconds = [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]
            .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? 60
        return seconds.isFinite && seconds >= 0 && seconds < 3600 ? Int(seconds * 1000) : 60_000
    }
}

private func watcherCallback(observer: AXObserver, element: AXUIElement, notification: CFString,
                             refcon: UnsafeMutableRawPointer?) {
    guard let refcon else { return }
    Unmanaged<Watcher>.fromOpaque(refcon).takeUnretainedValue().received(element)
}
