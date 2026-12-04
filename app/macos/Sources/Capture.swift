import Cocoa
import ApplicationServices

/// 一键截取：全屏冻结层 → 拖拽框选 → 用无障碍"命中测试"反查区域内的窗口与文案 →
/// 交给界面登记为规则。**不做屏幕截图**，因此不需要屏幕录制权限（只依赖辅助功能）。
final class CaptureController {

    static let shared = CaptureController()

    struct Payload: Codable {
        var id: String
        var appName: String
        var bundleId: String
        var windowTitle: String
        var text: String
        var category: String
        var categoryZh: String
        var anchor: String
        var x: Double, y: Double, w: Double, h: Double
        var locked: Bool
        var lockReason: String
        var web: Bool = false
        var meta: WindowMeta

        func rule(strict: String) -> Rule? {
            guard !locked, !bundleId.isEmpty, meta.hasCloseButton else { return nil }
            let titleEvidence = web || CaptureIdentity.evidence(meta.title).isEmpty
                ? "" : CaptureIdentity.normalized(meta.title)
            let textEvidence = CaptureIdentity.evidence(text)
            guard !titleEvidence.isEmpty || !textEvidence.isEmpty else { return nil }
            let size = strict != "text"
            let identity = CaptureIdentity(kind: web ? "web" : "native", origin: meta.webOrigin,
                                          role: meta.role, subrole: meta.subrole, title: titleEvidence,
                                          text: textEvidence, width: size ? meta.w : nil, height: size ? meta.h : nil)
            return Rule(id: "cap-" + UUID().uuidString, title: "截取：" + String(windowTitle.prefix(28)),
                        source: "user_capture", scope: bundleId, bundleId: bundleId,
                        anchor: strict == "anchor" ? anchor : "",
                        category: Category(rawValue: category) ?? .marketing,
                        createdAt: Date().timeIntervalSince1970, capture: identity)
        }
    }

    /// 截取到的网页关闭按钮（不做 Codable，单独保存给"试关一下"用）
    static var lastOverlay: WebOverlay?
    static var lastWindow: AXUIElement?

    private var windows: [NSWindow] = []
    private var completion: ((Payload?) -> Void)?

    func begin(_ done: @escaping (Payload?) -> Void) {
        guard windows.isEmpty else { return }
        completion = done
        for screen in NSScreen.screens {
            let w = SelectionPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
            w.level = .screenSaver
            w.backgroundColor = .clear
            w.isOpaque = false
            w.hasShadow = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.ignoresMouseEvents = false
            w.hidesOnDeactivate = false
            let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.controller = self
            view.screenFrame = screen.frame
            w.contentView = view
            w.makeFirstResponder(view)
            w.makeKeyAndOrderFront(nil)
            windows.append(w)
        }
    }

    fileprivate func finish(rect: CGRect, screen: NSRect) {
        closeOverlays()
        guard rect.width > 24, rect.height > 24 else { completion?(nil); completion = nil; return }

        // NSView 坐标（左下原点）→ 屏幕坐标（左上原点，AX 使用的坐标系）
        let axX = screen.minX + rect.minX
        let axY = NSScreen.screens[0].frame.height - (screen.minY + rect.maxY)
        let sel = CGRect(x: axX, y: axY, width: rect.width, height: rect.height)
        CaptureController.lastOverlay = nil

        let done = completion
        completion = nil
        // Wait for the selection panels to leave the WindowServer hit-test order.
        DispatchQueue.main.async { done?(self.analyze(sel: sel)) }
    }

    func payload(for c: Candidate, rect: CGRect, web: Bool) -> Payload {
        var locked = Judge.shared.protectionReason(c)
        if !c.window.hasCloseButton { locked = locked ?? "此目标没有可用的关闭控件" }
        if c.bundleId.isEmpty { locked = locked ?? "无法识别目标应用" }
        if CaptureIdentity.evidence(c.text).isEmpty && (web || CaptureIdentity.evidence(c.window.title).isEmpty) {
            locked = locked ?? "此区域没有可用于再次识别的文字"
        }
        let category = Judge.shared.classify(c.window.title + " " + c.text).0
        let title = c.window.title.isEmpty ? String(c.text.prefix(40)) : c.window.title
        return Payload(id: c.id, appName: c.appName, bundleId: c.bundleId, windowTitle: title,
                       text: String(c.text.prefix(320)), category: category?.rawValue ?? "marketing",
                       categoryZh: category?.zh ?? "自定义", anchor: c.edge,
                       x: rect.minX, y: rect.minY, w: rect.width, h: rect.height,
                       locked: locked != nil, lockReason: locked ?? "", web: web, meta: c.window)
    }

    func analyze(sel: CGRect) -> Payload? {
        Self.lastOverlay = nil
        Self.lastWindow = nil
        // The foreground element at the selection owns this capture. A browser behind
        // another app must never supply a popup merely because their rectangles overlap.
        guard let hit = AX.element(at: CGPoint(x: sel.midX, y: sel.midY)) else { return nil }
        let pid = AX.pidOf(hit)
        guard pid != ProcessInfo.processInfo.processIdentifier,
              let app = NSRunningApplication(processIdentifier: pid) else { return nil }
        let bundle = app.bundleIdentifier ?? ""
        let name = app.localizedName ?? bundle
        let window = AX.containingWindow(hit)
        if WebScanner.supports(app) {
            let overlays = WebScanner.overlays(pid: pid, appName: name, bundleId: bundle, captureRegion: sel)
            let ranked = overlays.compactMap { overlay -> (WebOverlay, CGFloat)? in
                let intersection = sel.intersection(overlay.region)
                guard !intersection.isNull,
                      intersection.width * intersection.height >= sel.width * sel.height * 0.45 else { return nil }
                if let window, let button = overlay.closeButton, let owner = AX.containingWindow(button),
                   !CFEqual(window, owner) { return nil }
                let union = sel.width * sel.height + overlay.region.width * overlay.region.height -
                            intersection.width * intersection.height
                return (overlay, intersection.width * intersection.height / max(1, union))
            }.sorted { $0.1 > $1.1 }
            if let (web, score) = ranked.first, ranked.count == 1 || ranked[1].1 < score * 0.85 {
                Self.lastOverlay = web
                let c = Candidate(id: UUID().uuidString, ts: Date().timeIntervalSince1970, ageMs: 0,
                                  pid: pid, appName: name, bundleId: bundle, window: web.meta,
                                  text: web.text, edge: AX.edge(of: web.meta, screen: web.webArea))
                return payload(for: c, rect: sel, web: true)
            }
        }

        guard let window else { return nil }
        var meta = AX.meta(window, screen: AX.screenFrame)
        let frame = CGRect(x: meta.x, y: meta.y, width: meta.w, height: meta.h)
        let screen = AX.screen(containing: frame)
        let edge = AX.edge(of: meta, screen: screen)
        let explicitDismiss = AX.findCloseButton(window) != nil
        let intersection = frame.intersection(sel)
        let selectedMost = !intersection.isNull && intersection.width * intersection.height >= meta.area * 0.55
        let separatePanel = !WebScanner.supports(app) && selectedMost && explicitDismiss
            && meta.area <= screen.width * screen.height * 0.40
        // Never turn a small selection in a normal browser or document into a rule
        // for its entire host window.
        guard meta.isDialogLike || separatePanel ||
              (!WebScanner.supports(app) && Judge.shared.isPopupShaped(meta, screenArea: screen.width * screen.height, edge: edge)) else {
            return nil
        }
        meta.hasCloseButton = meta.hasCloseButton || explicitDismiss
        let c = Candidate(id: UUID().uuidString, ts: Date().timeIntervalSince1970, ageMs: 0,
                          pid: pid, appName: name, bundleId: bundle, window: meta,
                          text: AX.text(of: window), edge: edge)
        Self.lastWindow = window
        return payload(for: c, rect: sel, web: false)
    }

    fileprivate func cancel() {
        closeOverlays()
        completion?(nil)
        completion = nil
    }

    private func closeOverlays() {
        for w in windows { w.orderOut(nil) }
        windows.removeAll()
    }
}

// MARK: - 框选视图

private final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class SelectionView: NSView {
    weak var controller: CaptureController?
    var screenFrame: NSRect = .zero
    private var start: CGPoint?
    private var current: CGPoint?

    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.28).setFill()
        bounds.fill()
        if let s = start, let c = current {
            let r = CGRect(x: min(s.x, c.x), y: min(s.y, c.y),
                           width: abs(c.x - s.x), height: abs(c.y - s.y))
            NSColor.white.withAlphaComponent(0.10).setFill()
            r.fill()
            NSColor(calibratedRed: 0.21, green: 0.69, blue: 0.54, alpha: 1).setStroke()
            let path = NSBezierPath(rect: r)
            path.lineWidth = 2
            path.stroke()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
                .foregroundColor: NSColor.white
            ]
            let label = "\(Int(r.width)) × \(Int(r.height))"
            label.draw(at: CGPoint(x: r.minX + 6, y: r.maxY + 6), withAttributes: attrs)
        }
    }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
        current = start
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        guard let s = start, let c = current else { return cancel() }
        let r = CGRect(x: min(s.x, c.x), y: min(s.y, c.y),
                       width: abs(c.x - s.x), height: abs(c.y - s.y))
        controller?.finish(rect: r, screen: screenFrame)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { cancel() } else { super.keyDown(with: event) }
    }

    private func cancel() { controller?.cancel() }
}
