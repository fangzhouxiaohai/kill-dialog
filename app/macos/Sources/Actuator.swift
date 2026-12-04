import Cocoa
import ApplicationServices

enum Actuator {
    struct Result {
        var ok: Bool
        var detail: String
        var latencyMs: Int
    }

    static func close(window: AXUIElement, pid: pid_t) -> Result {
        let start = Date()
        let app = NSRunningApplication(processIdentifier: pid)
        let meta = AX.meta(window, screen: AX.screenFrame)
        let candidate = Candidate(id: "", ts: 0, ageMs: 0, pid: pid, appName: app?.localizedName ?? "",
                                  bundleId: app?.bundleIdentifier ?? "", window: meta, text: AX.text(of: window))
        guard Judge.shared.protectionReason(candidate) == nil,
              ["AXWindow", "AXSheet", "AXDialog"].contains(meta.role) else {
            return result(false, "该窗口受保护或已失效", start)
        }
        var button = AX.findCloseButton(window)
        if button == nil, let raw = AX.attr(window, kAXCloseButtonAttribute),
           CFGetTypeID(raw) == AXUIElementGetTypeID() {
            let standard = raw as! AXUIElement
            if AX.bool(standard, kAXEnabledAttribute), AX.canPress(standard) { button = standard }
        }
        guard let button, AX.pidOf(button) == pid else { return result(false, "没有可用的关闭控件", start) }
        let status = AXUIElementPerformAction(button, kAXPressAction as CFString)
        return confirmClose(status, started: start) {
            app?.isTerminated == true || disappeared(window)
        }
    }

    static func confirmClose(_ status: AXError, started: Date, targetDisappeared: () -> Bool) -> Result {
        // A target can close or exit during the AX call, before replying to the action.
        // Verify the original window once, without pressing another control or retrying the click.
        for _ in 0..<12 {
            if targetDisappeared() { return result(true, "已关闭窗口", started) }
            usleep(50_000)
        }
        if targetDisappeared() { return result(true, "已关闭窗口", started) }
        let detail = status == .success ? "点按后窗口仍存在" : "关闭控件点按失败"
        return result(false, detail, started)
    }

    static func disappeared(_ element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value)
        if error == .invalidUIElement { return true }
        if error == .cannotComplete || error == .success {
            let pid = AX.pidOf(element)
            if pid > 0, NSRunningApplication(processIdentifier: pid)?.isTerminated == true { return true }
        }
        return AX.bool(element, kAXMinimizedAttribute) || AX.bool(element, kAXHiddenAttribute)
    }

    static func result(_ ok: Bool, _ detail: String, _ start: Date) -> Result {
        Result(ok: ok, detail: detail, latencyMs: Int(Date().timeIntervalSince(start) * 1000))
    }
}
