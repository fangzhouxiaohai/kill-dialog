import Cocoa
import ApplicationServices

/// 一键探测：对当前屏幕做一次性全量扫描（忽略候选年龄与阈值，仍遵守硬保护）
/// 覆盖两类载体：① 独立窗口（原生/Electron 窗口）② 浏览器网页浮层（AXWebArea 里聚类出来的）
enum Probe {

    /// 关闭目标：要么是一个窗口，要么是网页里的一个"关闭"按钮
    struct Target {
        var pid: pid_t
        var window: AXUIElement?
        var button: AXUIElement?
        var region: CGRect = .zero
        var title: String = ""
        var overlay: WebOverlay?
    }

    static func run() -> (ProbeResult, [String: Target]) {
        let t0 = Date()
        let screen = AX.screenFrame
        let me = ProcessInfo.processInfo.processIdentifier
        var items: [(item: ProbeItem, target: Target, score: Double)] = []

        // 先用一次 CGWindowList 拿到"真的有窗口"的进程，避免对几十个后台agent做 AX 查询（每个都可能超时）
        let visiblePIDs: Set<pid_t> = {
            guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return [] }
            var set: Set<pid_t> = []
            for w in list {
                if let pid = w[kCGWindowOwnerPID as String] as? pid_t { set.insert(pid) }
            }
            return set
        }()

        for app in NSWorkspace.shared.runningApplications {
            let pid = app.processIdentifier
            guard pid != me, pid != 0 else { continue }
            guard visiblePIDs.contains(pid) else { continue }
            guard app.activationPolicy == .regular || app.activationPolicy == .accessory else { continue }
            let appName = app.localizedName ?? "pid \(pid)"
            let bundleId = app.bundleIdentifier ?? ""

            // ① 窗口
            for win in AX.windows(of: pid) where !WebScanner.usesExtension(bundleId) {
                var m = AX.meta(win, screen: screen, checkInput: false)
                guard m.w > 40, m.h > 40 else { continue }
                // 普通应用主窗口（非浮层、占屏大半）不可能是我们要找的弹窗：
                // 直接跳过对它的文案遍历——浏览器整页树往往几千节点，这是探测慢的主因
                let monitor = AX.screen(containing: CGRect(x: m.x, y: m.y, width: m.w, height: m.h))
                let area = monitor.width * monitor.height
                let edge = AX.edge(of: m, screen: monitor)
                guard Judge.shared.isPopupShaped(m, screenArea: area, edge: edge) else { continue }
                m.hasCloseButton = m.hasCloseButton || AX.findCloseButton(win) != nil
                m.hasFocusedInput = AX.hasFocusedInput(win)   // 只对像弹窗的窗口做这次较贵的检查
                let text = AX.text(of: win)
                var c = Candidate(id: UUID().uuidString, ts: Date().timeIntervalSince1970, ageMs: 0,
                                  pid: pid, appName: appName, bundleId: bundleId,
                                  window: m, text: text, edge: edge)
                let prot = Judge.shared.protectionReason(c)
                let (score, _, why) = Judge.shared.score(c, screenArea: area)
                let (cat, _, _) = Judge.shared.classify(text)
                c.score = score; c.category = cat; c.reason = why
                c.verdict = prot != nil ? .neverTouch : (score >= 0.85 ? .auto : (score >= 0.60 ? .suggest : .ignore))
                let title = m.title.isEmpty ? String(text.prefix(24)) : m.title
                items.append((makeItem(c, title: title.isEmpty ? "（无标题窗口）" : title,
                                       text: text, cat: cat, score: score, locked: prot,
                                       reason: prot ?? why, appName: appName),
                              Target(pid: pid, window: win), score))
            }

            // ② 网页浮层
            if WebScanner.supports(app) {
                for o in WebScanner.overlays(pid: pid, appName: appName, bundleId: bundleId) {
                    let m = o.meta
                    let edge = AX.edge(of: m, screen: o.webArea)
                    var c = Candidate(id: UUID().uuidString, ts: Date().timeIntervalSince1970, ageMs: 0,
                                      pid: pid, appName: appName, bundleId: bundleId,
                                      window: m, text: o.text, edge: edge)
                    let prot = Judge.shared.protectionReason(c) ?? (o.closeButton == nil ? "该浮层需要在网页上选择隐私选项" : nil)
                    let (score, _, why) = Judge.shared.score(c, screenArea: o.webArea.width * o.webArea.height)
                    let (cat, _, _) = Judge.shared.classify(o.text)
                    c.score = score; c.category = cat; c.reason = why
                    c.verdict = prot != nil ? .neverTouch : (score >= 0.85 ? .auto : (score >= 0.60 ? .suggest : .ignore))
                    let t = Target(pid: pid, window: nil, button: o.closeButton, region: o.region, title: o.closeTitle, overlay: o)
                    items.append((makeItem(c, title: String(o.text.prefix(28)),
                                           text: o.text, cat: cat, score: score, locked: prot,
                                           reason: (prot ?? why) + "（网页浮层）", appName: appName),
                                  t, score))
                }
            }
        }

        // 排序：可关闭（分高先）→ 建议 → 忽略 → 锁定；锁定永远置底
        items.sort { a, b in
            if a.item.locked != b.item.locked { return !a.item.locked }
            return a.item.score > b.item.score
        }
        // 同一浮层可能被多个按钮各聚类一次：按"同应用 + 区域重叠"去重，保留分高的
        var dedup: [(item: ProbeItem, target: Target, score: Double)] = []
        for x in items {
            let rect = CGRect(x: x.item.x, y: x.item.y, width: x.item.w, height: x.item.h)
            if let i = dedup.firstIndex(where: { previous in
                if let overlay = x.target.overlay {
                    return previous.target.overlay?.signature == overlay.signature
                }
                return previous.target.pid == x.target.pid && previous.item.locked == x.item.locked &&
                    previous.target.window != nil && containsMost(CGRect(x: previous.item.x, y: previous.item.y,
                         width: previous.item.w, height: previous.item.h), rect)
            }) {
                if x.score > dedup[i].score { dedup[i] = x }
            } else { dedup.append(x) }
        }
        let limited = Array(dedup.prefix(40))
        let result = ProbeResult(tookMs: Int(Date().timeIntervalSince(t0) * 1000),
                                 partial: !AX.isTrusted(),
                                 items: limited.map { $0.item })
        var targets: [String: Target] = [:]
        for x in limited { targets[x.item.id] = x.target }
        return (result, targets)
    }

    private static func containsMost(_ a: CGRect, _ b: CGRect) -> Bool {
        let inter = a.intersection(b)
        guard !inter.isNull else { return false }
        let i = inter.width * inter.height
        let small = min(a.width * a.height, b.width * b.height)
        return small > 0 && i / small > 0.55
    }

    private static func iou(_ a: CGRect, _ b: CGRect) -> Double {
        let inter = a.intersection(b)
        guard !inter.isNull else { return 0 }
        let i = inter.width * inter.height
        let u = a.width * a.height + b.width * b.height - i
        return u > 0 ? Double(i / u) : 0
    }

    private static func makeItem(_ c: Candidate, title: String, text: String, cat: Category?,
                                 score: Double, locked: String?, reason: String,
                                 appName: String) -> ProbeItem {
        ProbeItem(id: c.id, title: title, appName: appName, text: String(text.prefix(120)),
                  category: cat?.rawValue ?? "—", categoryZh: cat?.zh ?? "—",
                  score: score, verdict: c.verdict.rawValue,
                  locked: locked != nil, lockReason: locked ?? "", reason: reason,
                  x: c.window.x, y: c.window.y, w: c.window.w, h: c.window.h)
    }
}
