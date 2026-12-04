import Cocoa
import ApplicationServices

/// macOS 平台薄胶水：所有无障碍（AX）与窗口元数据的读取都收在这里。
/// 原则：只读取与执行"官方无障碍动作"，不注入、不 hook 全局输入（见 01 号文档 §9.4）。
enum AX {

    // MARK: 权限

    typealias PermissionStatus = (system: Bool, windowRead: Bool, error: Int32?)
    private static let permissionLock = NSLock()
    private static var trustCache: (status: PermissionStatus, at: TimeInterval)?

    static func permissionStatus(forceRefresh: Bool = false) -> PermissionStatus {
        permissionLock.lock()
        defer { permissionLock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        if !forceRefresh, let cached = trustCache, now - cached.at < 2 { return cached.status }

        var status: PermissionStatus = (AXIsProcessTrusted(), false, nil)
        let workspace = NSWorkspace.shared
        let front = workspace.frontmostApplication.map { [$0] } ?? []
        let targets = front + NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder")
            + workspace.runningApplications
        var checked = Set<pid_t>()
        for app in targets where app.activationPolicy == .regular && !app.isTerminated {
            let pid = app.processIdentifier
            guard pid > 0, pid != getpid(), checked.insert(pid).inserted else { continue }
            let target = appElement(pid)
            AXUIElementSetMessagingTimeout(target, 0.15)
            var value: CFTypeRef?
            let error = AXUIElementCopyAttributeValue(target, kAXWindowsAttribute as CFString, &value)
            if error == .success, let windows = value as? [AXUIElement], !windows.isEmpty {
                status.windowRead = true
                status.error = nil
                break
            }
            if error != .success && (status.error == nil || error == .apiDisabled) { status.error = error.rawValue }
            if checked.count >= 4 { break }
        }
        trustCache = (status, now)
        return status
    }

    static func isTrusted(forceRefresh: Bool = false) -> Bool {
        let status = permissionStatus(forceRefresh: forceRefresh)
        return status.system || status.windowRead
    }

    static func requestTrust() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    // MARK: 基础取值

    static func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var ref: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(el, name as CFString, &ref)
        return err == .success ? ref : nil
    }

    static func string(_ el: AXUIElement, _ name: String) -> String {
        if let v = attr(el, name) {
            if let s = v as? String { return s }
            if let n = v as? NSNumber { return n.stringValue }
        }
        return ""
    }

    static func bool(_ el: AXUIElement, _ name: String) -> Bool {
        (attr(el, name) as? NSNumber)?.boolValue ?? false
    }

    static func point(_ el: AXUIElement, _ name: String) -> CGPoint? {
        guard let v = attr(el, name) else { return nil }
        guard CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        let av = v as! AXValue
        var p = CGPoint.zero
        return AXValueGetValue(av, .cgPoint, &p) ? p : nil
    }

    static func size(_ el: AXUIElement, _ name: String) -> CGSize? {
        guard let v = attr(el, name) else { return nil }
        guard CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        let av = v as! AXValue
        var s = CGSize.zero
        return AXValueGetValue(av, .cgSize, &s) ? s : nil
    }

    static func children(_ el: AXUIElement) -> [AXUIElement] {
        if let v = attr(el, kAXChildrenAttribute) as? [AXUIElement] { return v }
        return []
    }

    // MARK: 应用与窗口

    static func appElement(_ pid: pid_t) -> AXUIElement { AXUIElementCreateApplication(pid) }

    static func windows(of pid: pid_t) -> [AXUIElement] {
        if let v = attr(appElement(pid), kAXWindowsAttribute) as? [AXUIElement] { return v }
        return []
    }

    /// 唤醒 Chromium / Electron 的无障碍树（决定"能不能读到网页弹窗"的关键，见 01 号文档 §4.1）
    static func enableManualAccessibility(_ pid: pid_t) {
        let appEl = appElement(pid)
        let flag = kCFBooleanTrue as CFTypeRef
        AXUIElementSetAttributeValue(appEl, "AXManualAccessibility" as CFString, flag)
    }

    static func focusedPID() -> pid_t {
        if let app = NSWorkspace.shared.frontmostApplication { return app.processIdentifier }
        return 0
    }

    // MARK: 窗口元数据

    static func meta(_ win: AXUIElement, screen: CGRect, checkInput: Bool = true) -> WindowMeta {
        var m = WindowMeta()
        m.title = string(win, kAXTitleAttribute)
        m.role = string(win, kAXRoleAttribute)
        m.subrole = string(win, kAXSubroleAttribute)
        if let p = point(win, kAXPositionAttribute) { m.x = p.x; m.y = p.y }
        if let s = size(win, kAXSizeAttribute) { m.w = s.width; m.h = s.height }
        m.focused = bool(win, kAXFocusedAttribute)
        m.main = bool(win, kAXMainAttribute)
        if attr(win, kAXCloseButtonAttribute) != nil { m.hasCloseButton = true }
        m.hasFocusedInput = checkInput ? hasFocusedInput(win) : false
        // 用 CGWindow 的 layer 判断置顶浮层
        m.layer = layerFor(pid: pidOf(win), title: m.title, rect: CGRect(x: m.x, y: m.y, width: m.w, height: m.h))
        if m.subrole.contains("Floating") || m.subrole.contains("Dialog") { m.layer = max(m.layer, 1) }
        return m
    }

    static func pidOf(_ el: AXUIElement) -> pid_t {
        var pid: pid_t = 0
        AXUIElementGetPid(el, &pid)
        return pid
    }

    private static let cgLock = NSLock()
    private static var cgCache: (list: [[String: Any]], at: Date) = ([], .distantPast)

    /// 用 CGWindowList 拿窗口层级（layer>0 通常是置顶浮层/工具窗）。
    /// 结果缓存 1 秒：一次探测要遍历上百个窗口，每次重建列表会慢到几秒。
    static func layerFor(pid: pid_t, title: String, rect: CGRect) -> Int {
        cgLock.lock()
        defer { cgLock.unlock() }
        if Date().timeIntervalSince(cgCache.at) > 1 || cgCache.list.isEmpty {
            cgCache = ((CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? [], Date())
        }
        let list = cgCache.list
        var best = 0
        for w in list {
            guard let wp = w[kCGWindowOwnerPID as String] as? pid_t, wp == pid else { continue }
            let layer = w[kCGWindowLayer as String] as? Int ?? 0
            guard layer > 0 else { continue }
            let b = w[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
            let wr = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            let intersection = wr.intersection(rect)
            if !intersection.isNull, rect.width * rect.height > 0,
               intersection.width * intersection.height >= 0.88 * max(rect.width * rect.height, wr.width * wr.height) {
                best = max(best, layer)
            }
        }
        return best
    }

    // MARK: 文本采集（用于内容判定）

    static func collectText(_ el: AXUIElement, depth: Int = 0, budget: inout Int, into out: inout [String]) {
        guard budget > 0, depth <= 6 else { return }
        budget -= 1
        let role = string(el, kAXRoleAttribute)
        if role == "AXWebArea" { return }
        if role == "AXStaticText" || role == "AXHeading" || role == "AXButton" || role == "AXLink" {
            let v = string(el, kAXValueAttribute)
            let t = string(el, kAXTitleAttribute)
            let d = string(el, kAXDescriptionAttribute)
            for s in [v, t, d] where !s.isEmpty {
                let excerpt = String(s.prefix(500))
                if !out.contains(excerpt) { out.append(excerpt) }
            }
        }
        for c in children(el) where budget > 0 {
            collectText(c, depth: depth + 1, budget: &budget, into: &out)
        }
    }

    static func text(of win: AXUIElement, maxChars: Int = 4000) -> String {
        var budget = 120
        var parts: [String] = []
        collectText(win, budget: &budget, into: &parts)
        let joined = parts.joined(separator: " ")
        return String(joined.prefix(maxChars))
    }

    // MARK: 关闭控件

    static func canPress(_ el: AXUIElement) -> Bool {
        var actions: CFArray?
        guard AXUIElementCopyActionNames(el, &actions) == .success else { return false }
        return (actions as? [String])?.contains(kAXPressAction as String) ?? false
    }

    static func dismissLabel(_ el: AXUIElement) -> String? {
        [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute]
            .map { string(el, $0) }.first(where: Policy.isDismiss)
    }

    static func findCloseButton(_ el: AXUIElement) -> AXUIElement? {
        var budget = 220
        func find(_ node: AXUIElement, depth: Int) -> AXUIElement? {
            guard depth <= 12, budget > 0 else { return nil }
            budget -= 1
            let role = string(node, kAXRoleAttribute)
            // A window close must never select a control in its web document or an embedded child dialog.
            if depth > 0 && ["AXWebArea", "AXSheet", "AXDialog", "AXWindow"].contains(role) { return nil }
            if role == "AXButton", dismissLabel(node) != nil, canPress(node) { return node }
            for child in children(node) {
                if let match = find(child, depth: depth + 1) { return match }
            }
            return nil
        }
        return find(el, depth: 0)
    }

    static func hasFocusedInput(_ el: AXUIElement) -> Bool {
        var budget = 160
        return scanFocusedInput(el, depth: 0, budget: &budget)
    }

    private static func scanFocusedInput(_ el: AXUIElement, depth: Int, budget: inout Int) -> Bool {
        guard depth <= 8, budget > 0 else { return false }
        budget -= 1
        let role = string(el, kAXRoleAttribute)
        if role == "AXTextField" || role == "AXTextArea" || role == "AXSecureTextField" || role == "AXComboBox" {
            if bool(el, kAXFocusedAttribute) { return true }
        }
        for c in children(el) {
            if scanFocusedInput(c, depth: depth + 1, budget: &budget) { return true }
        }
        return false
    }

    // MARK: 命中选择（一键截取用）

    static func element(at point: CGPoint) -> AXUIElement? {
        let sys = AXUIElementCreateSystemWide()
        var el: AXUIElement?
        let err = AXUIElementCopyElementAtPosition(sys, Float(point.x), Float(point.y), &el)
        return err == .success ? el : nil
    }

    static func containingWindow(_ el: AXUIElement) -> AXUIElement? {
        var cur: AXUIElement? = el
        var guardCount = 0
        while let c = cur, guardCount < 12 {
            guardCount += 1
            let role = string(c, kAXRoleAttribute)
            if role == "AXWindow" || role == "AXSheet" || role == "AXDialog" { return c }
            let parent = attr(c, kAXParentAttribute) as! AXUIElement?
            cur = parent
        }
        return nil
    }

    // MARK: 几何 → 位置锚定

    static func edge(of m: WindowMeta, screen: CGRect) -> String {
        let dLeft = m.x - screen.minX
        let dRight = screen.maxX - (m.x + m.w)
        let dTop = m.y - screen.minY
        let dBottom = screen.maxY - (m.y + m.h)
        let nearL = abs(dLeft) < 32, nearR = abs(dRight) < 32, nearT = abs(dTop) < 32, nearB = abs(dBottom) < 32
        if m.area < screen.width * screen.height * 0.075 {
            if abs(dBottom) < 220 && abs(dRight) < 220 { return "corner_br" }
            if abs(dBottom) < 220 && abs(dLeft) < 220 { return "corner_bl" }
            if abs(dTop) < 220 && abs(dRight) < 220 { return "corner_tr" }
            if abs(dTop) < 220 && abs(dLeft) < 220 { return "corner_tl" }
        }
        if nearR && m.h > screen.height * 0.5 { return "right" }
        if nearL && m.h > screen.height * 0.5 { return "left" }
        if nearB && m.w > screen.width * 0.5 { return "bottom" }
        if nearT && m.w > screen.width * 0.5 { return "top" }
        if nearR { return "right" }
        if nearL { return "left" }
        if nearT { return "top" }
        if nearB { return "bottom" }
        let cx = m.x + m.w / 2, cy = m.y + m.h / 2
        if abs(cx - screen.midX) < 260 && abs(cy - screen.midY) < 260 { return "center" }
        return "none"
    }

    static func screen(containing rect: CGRect) -> CGRect {
        let desktopTop = NSScreen.screens.first?.frame.maxY ?? screenFrame.maxY
        let frames = NSScreen.screens.map { CGRect(x: $0.frame.minX, y: desktopTop - $0.frame.maxY,
                                                 width: $0.frame.width, height: $0.frame.height) }
        func overlap(_ frame: CGRect) -> CGFloat {
            let area = frame.intersection(rect)
            return area.isNull ? 0 : area.width * area.height
        }
        return frames.max { overlap($0) < overlap($1) } ?? screenFrame
    }

    static var screenFrame: CGRect {
        NSScreen.screens.first?.frame ?? CGRect(x: 0, y: 0, width: 1728, height: 1117)
    }
}
