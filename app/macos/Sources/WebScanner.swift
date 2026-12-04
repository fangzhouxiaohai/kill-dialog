import Cocoa
import ApplicationServices
import SafariServices

struct WebOverlay {
    var pid: pid_t
    var appName: String
    var bundleId: String
    var webArea: CGRect
    var region: CGRect
    var text: String
    var containerElement: AXUIElement?
    var closeButton: AXUIElement?
    var origin: String?
    var closeTitle: String
    var signature: String
    var hasFocusedInput: Bool
    var captureRegion: CGRect? = nil
    var hostWindow: AXUIElement? = nil
    var registrationOnly = false
    var confirmedBrowserOffer = false

    var meta: WindowMeta {
        var m = WindowMeta()
        m.title = String(text.prefix(40))
        m.role = "AXWebOverlay"
        m.subrole = "AXWebOverlay"
        m.x = region.minX; m.y = region.minY
        m.w = region.width; m.h = region.height
        m.layer = 1
        m.hasCloseButton = closeButton != nil
        m.webOrigin = origin
        m.hasFocusedInput = hasFocusedInput
        return m
    }
}

enum WebScanner {
    static let browserBundles: Set<String> = [
        "com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.google.Chrome", "com.google.Chrome.canary",
        "com.microsoft.edgemac", "com.brave.Browser", "com.vivaldi.Vivaldi", "com.operasoftware.Opera",
        "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "company.thebrowser.Browser",
        "com.microsoft.teams2", "com.bytedance.lark", "com.tencent.xinWeChat", "com.tinyspeck.slackmacgap",
        "com.microsoft.VSCode", "com.hnc.Discord", "com.figma.Desktop", "com.notion.id"
    ]

    static func usesExtension(_ bundle: String) -> Bool {
        BrowserPrompt.supports(bundle) || ["com.apple.safari", "com.apple.safaritechnologypreview", "company.thebrowser.browser"].contains(bundle.lowercased())
    }

    private static let safariStateLock = NSLock()
    private static var checkedSafariAt: TimeInterval = -.infinity
    private static var safariExtensionEnabled: Bool?

    private static func hasSafariExtension() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        safariStateLock.lock()
        let refresh = now - checkedSafariAt >= 12
        if refresh { checkedSafariAt = now }
        // Allow the first asynchronous reply a brief window; a missing plugin or
        // an unresponsive extension service then falls back to local AX scanning.
        let enabled = safariExtensionEnabled ?? (now - checkedSafariAt < 1)
        safariStateLock.unlock()
        if refresh {
            SFSafariExtensionManager.getStateOfSafariExtension(withIdentifier: "dev.killdialog.app.Extension") { state, _ in
                safariStateLock.lock()
                safariExtensionEnabled = state?.isEnabled ?? false
                safariStateLock.unlock()
            }
        }
        return enabled
    }

    static func requiresRegisteredRule(bundle: String, config: Config, safariExtension: Bool? = nil) -> Bool {
        guard usesExtension(bundle) else { return false }
        if let fallback = config.browserWebFallback { return !fallback }
        if bundle.lowercased() == "com.apple.safari" { return safariExtension ?? hasSafariExtension() }
        return true
    }

    static func supports(_ app: NSRunningApplication) -> Bool {
        if let id = app.bundleIdentifier, usesExtension(id) || browserBundles.contains(id) || id.localizedCaseInsensitiveContains("electron") {
            return true
        }
        return app.executableURL?.path.contains("Electron") ?? false
    }

    private struct Node {
        var element: AXUIElement
        var parent: Int?
        var role: String
        var kind: String
        var rect: CGRect
        var text: String
        var label: String?
        var focusedInput: Bool

        var semantic: Bool {
            let hints = role + kind
            return ["Dialog", "Alert", "Popover", "Tooltip", "Sheet"].contains { hints.localizedCaseInsensitiveContains($0) }
        }
    }

    static func overlays(pid: pid_t, appName: String, bundleId: String, captureRegion: CGRect? = nil,
                         frontWindowOnly: Bool = false, in targetWindow: AXUIElement? = nil) -> [WebOverlay] {
        var results: [WebOverlay] = []
        let windows: [AXUIElement]
        if let targetWindow { windows = [targetWindow] }
        else if frontWindowOnly {
            guard let focused = AX.attr(AX.appElement(pid), kAXFocusedWindowAttribute),
                  CFGetTypeID(focused) == AXUIElementGetTypeID() else { return [] }
            windows = [focused as! AXUIElement]
        } else {
            windows = Array(AX.windows(of: pid).prefix(4))
        }
        for window in windows where !AX.bool(window, kAXMinimizedAttribute) {
            let firstResult = results.count
            defer {
                for i in firstResult..<results.count { results[i].hostWindow = window }
            }
            var budget = 140
            guard let area = findWebArea(window, depth: 0, budget: &budget),
                  let document = frame(of: area), let windowRect = frame(of: window) else { continue }
            let viewport = document.intersection(windowRect)
            guard viewport.width > 120, viewport.height > 50 else { continue }
            let origin = webOrigin(area)
            let registered = Store.shared.rules.contains {
                $0.enabled && $0.bundleId == bundleId && ($0.targetKind == "web" || $0.screenshotText?.isEmpty == false)
            }
            var nodes: [Node] = []
            budget = 1400
            collect(area, parent: nil, depth: 0, budget: &budget, nodes: &nodes)

            let offers = browserOffers(nodes, viewport: viewport, pid: pid, appName: appName,
                                      bundleId: bundleId, origin: origin)
            results.append(contentsOf: offers)
            if let privacy = privacyPanel(nodes, viewport: viewport, pid: pid, appName: appName,
                                          bundleId: bundleId, origin: origin) {
                results.append(privacy)
            }
            for (idx, node) in nodes.enumerated() {
                guard let label = node.label, viewport.intersects(node.rect), AX.canPress(node.element) else { continue }
                if offers.contains(where: { $0.region.contains(CGPoint(x: node.rect.midX, y: node.rect.midY)) }) { continue }
                if results.contains(where: { $0.pid == pid && $0.closeButton == nil &&
                    $0.origin == origin && $0.region.contains(CGPoint(x: node.rect.midX, y: node.rect.midY)) }) { continue }
                let icon = node.rect.width <= 52 && node.rect.height <= 52
                    && label.range(of: "^(close|关闭|dismiss|[×✕✖x]$)", options: [.regularExpression, .caseInsensitive]) != nil
                    && node.rect.midX > viewport.minX + viewport.width * 0.17
                let skip = ["skip tour", "skip tutorial", "skip intro", "跳过教程", "跳过引导", "跳过导览"].contains(label.lowercased())
                let scopedClose = ["close banner", "close ad", "close tour", "close popup", "close dialog",
                                   "关闭广告", "关闭弹窗", "关闭横幅", "关闭引导"].contains(label.lowercased())
                let ordinaryAnchor = icon || skip || scopedClose
                var registrationOnly = false
                let explicitlyScoped = registered || captureRegion?.intersects(node.rect) == true
                var ancestor = node.parent
                var scope: Int?
                var localGroup: Int?
                while let index = ancestor {
                    let group = nodes[index]
                    if group.semantic, group.rect.width > 1, group.rect.height > 1 {
                        scope = index
                        break
                    }
                    if localGroup == nil, explicitlyScoped, group.role == "AXGroup" {
                        let rect = group.rect.intersection(viewport)
                        if !rect.isEmpty && rect.height >= 45 && rect.width >= 125 &&
                            rect.width * rect.height < viewport.width * viewport.height * 0.8 {
                            let children = nodes[index...].dropFirst().prefix { descendant($0.parent, of: index, nodes: nodes) }
                            if children.contains(where: { $0.role == "AXStaticText" && !$0.text.isEmpty }) {
                                localGroup = index
                            }
                        }
                    }
                    ancestor = group.parent
                }
                if scope == nil, let localGroup { scope = localGroup; registrationOnly = !ordinaryAnchor }
                let region: CGRect
                let context: [Node]
                if let scope {
                    region = nodes[scope].rect.intersection(viewport)
                    context = Array(nodes[scope...].prefix(while: { descendant($0.parent, of: scope, nodes: nodes) || CFEqual($0.element, nodes[scope].element) }))
                } else {
                    // Flattened AX trees have no modal ancestor. Anchor on adjacent text
                    // and require a top-right close icon or a narrow, explicit skip action.
                    guard ordinaryAnchor || explicitlyScoped else { continue }
                    registrationOnly = !ordinaryAnchor
                    let area = node.rect.insetBy(dx: -min(340, viewport.width * 0.42), dy: -170)
                    let around = icon ? CGRect(x: area.minX, y: node.rect.minY - 20,
                                              width: node.rect.width + (node.rect.minX - area.minX) + 20, height: 208)
                                      : area
                    region = around.intersection(viewport)
                    context = nodes.filter { region.intersects($0.rect) }
                }

                let text = context.reduce(into: [String]()) { parts, item in
                    if !item.text.isEmpty && !parts.contains(item.text) { parts.append(item.text) }
                }.joined(separator: " ")
                guard !region.isEmpty, !text.isEmpty,
                      scope != nil || Policy.classify(text) != nil || registered || captureRegion?.intersects(node.rect) == true else { continue }
                let focused = context.contains { $0.focusedInput }
                // Include the target element identity so the same coordinates in another tab can rearm.
                let identity = Int(bitPattern: CFHash(nodes[scope ?? idx].element))
                let signature = "web|\(pid)|\(identity)"
                let overlay = WebOverlay(pid: pid, appName: appName, bundleId: bundleId,
                                         webArea: viewport, region: region, text: String(text.prefix(4000)),
                                         containerElement: scope.map { nodes[$0].element }, closeButton: node.element, origin: origin, closeTitle: label, signature: signature,
                                         hasFocusedInput: focused, captureRegion: captureRegion, registrationOnly: registrationOnly)
                if let old = results.firstIndex(where: { $0.signature == signature }) {
                    if rank(label) > rank(results[old].closeTitle) { results[old] = overlay }
                } else {
                    results.append(overlay)
                }
            }
        }
        return results
    }

    static func close(_ overlay: WebOverlay) -> Actuator.Result {
        let start = Date()
        guard let originalButton = overlay.closeButton else {
            return Actuator.result(false, "该浮层只有隐私选项，需要在网页上选择", start)
        }
        let current = overlays(pid: overlay.pid, appName: overlay.appName, bundleId: overlay.bundleId,
                               captureRegion: overlay.captureRegion, in: overlay.hostWindow)
        guard let target = current.first(where: { $0.signature == overlay.signature && $0.origin == overlay.origin &&
                $0.closeButton.map { CFEqual($0, originalButton) } == true }),
              let button = target.closeButton, target.closeTitle == overlay.closeTitle,
              CaptureIdentity.evidence(target.text) == CaptureIdentity.evidence(overlay.text),
              Judge.shared.protectionReason(Candidate(id: "", ts: 0, ageMs: 0, pid: target.pid,
                  appName: target.appName, bundleId: target.bundleId, window: target.meta, text: target.text)) == nil else {
            return Actuator.result(false, "浮层已变化或受保护", start)
        }
        let status = AXUIElementPerformAction(button, kAXPressAction as CFString)
        let receiver = target.containerElement ?? button
        return Actuator.confirmClose(status, started: start) {
            if Actuator.disappeared(receiver) { return true }
            if let rect = frame(of: receiver) { return rect.isEmpty || !target.webArea.intersects(rect) }
            return false
        }
    }

    private static func webOrigin(_ area: AXUIElement) -> String? {
        let value = AX.attr(area, kAXURLAttribute)
        let url = value as? URL ?? (value as? String).flatMap(URL.init(string:))
        guard let url, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host?.lowercased() else { return nil }
        let port = url.port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(host)\(port)"
    }

    private static func offerKey(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .filter { $0.isLetter || $0.isNumber }
    }

    // Pair the decline with the download action in the same small panel. The
    // download link and any preference checkbox are evidence, never targets.
    private static func browserOffers(_ nodes: [Node], viewport: CGRect, pid: pid_t, appName: String,
                                      bundleId: String, origin: String?) -> [WebOverlay] {
        let declines: Set<String> = ["不使用chrome", "不用chrome", "不使用googlechrome", "继续使用当前浏览器",
            "dontusechrome", "dontusegooglechrome", "continuewithoutchrome", "staywithmybrowser", "staywithmycurrentbrowser"]
        let neutral: Set<String> = ["nothanks", "nothankyou", "notnow", "close", "dismiss", "不用了", "不谢谢", "暂不", "关闭"]
        let calls: Set<String> = ["下载chrome", "下载googlechrome", "获取chrome", "安装chrome", "下載chrome", "下載googlechrome",
            "downloadchrome", "downloadgooglechrome", "getchrome", "getgooglechrome", "switchtochrome", "trychrome"]
        func control(_ n: Node) -> Bool { ["AXButton", "AXLink"].contains(n.role) && viewport.intersects(n.rect) }
        let actions = nodes.indices.filter { control(nodes[$0]) && calls.contains(offerKey(nodes[$0].text)) }
        guard !actions.isEmpty else { return [] }
        var output: [WebOverlay] = []
        for index in nodes.indices where control(nodes[index]) {
            let decline = nodes[index]
            let label = offerKey(decline.text)
            guard declines.contains(label) || neutral.contains(label), AX.canPress(decline.element) else { continue }
            let headingKeys = ["choosechrome", "switchtochrome", "trychrome", "recommendsusingchrome", "recommendschrome",
                "选择chrome", "选择googlechrome", "使用chrome", "推荐chrome", "推薦chrome", "選擇chrome"]
            func candidate(_ entries: [Node], group: AXUIElement?, rect: CGRect, action: Node) -> WebOverlay? {
                let copy = entries.filter { ["AXHeading", "AXStaticText"].contains($0.role) }.map(\.text)
                guard !copy.isEmpty else { return nil }
                let heading = offerKey(copy.joined(separator: " "))
                guard declines.contains(label) || headingKeys.contains(where: heading.contains) else { return nil }
                let body = (copy + [decline.text, action.text]).joined(separator: " ")
                guard !Policy.isProtected(body), Policy.classify(body)?.0 == .appPromotion else { return nil }
                var item = WebOverlay(pid: pid, appName: appName, bundleId: bundleId, webArea: viewport, region: rect,
                    text: String(body.prefix(4000)), containerElement: group, closeButton: decline.element,
                    origin: origin, closeTitle: decline.text, signature: "web|\(pid)|\(CFHash(decline.element))",
                    hasFocusedInput: entries.contains(where: \.focusedInput))
                item.confirmedBrowserOffer = true
                return item
            }
            var ancestor = decline.parent
            var offer: WebOverlay?
            while let parent = ancestor {
                ancestor = nodes[parent].parent
                let container = nodes[parent], rect = container.rect.intersection(viewport)
                if container.role == "AXWebArea" && container.parent == nil { break }
                guard !rect.isEmpty, rect.width >= 120, rect.height >= 30,
                      rect.width * rect.height < 0.85 * viewport.width * viewport.height,
                      let action = actions.first(where: { descendant(nodes[$0].parent, of: parent, nodes: nodes) }) else { continue }
                let entries = nodes[parent...].dropFirst().prefix { descendant($0.parent, of: parent, nodes: nodes) }
                    .filter { rect.intersects($0.rect) }
                if let match = candidate(entries, group: container.element, rect: rect, action: nodes[action]) {
                    offer = match
                    break
                }
            }
            if offer == nil {
                // WebKit may flatten a plain div to sibling controls in AXWebArea.
                // Require both choices and a nearby, explicitly promotional heading.
                let neighbors = actions.map { nodes[$0] }.filter {
                    abs($0.rect.midY - decline.rect.midY) < 54 && abs($0.rect.midX - decline.rect.midX) < 460
                }
                if neighbors.count == 1, let action = neighbors.first {
                    let buttons = action.rect.union(decline.rect)
                    let headings = nodes.filter { node in
                        guard ["AXHeading", "AXStaticText"].contains(node.role), viewport.intersects(node.rect),
                              !node.rect.isEmpty, node.rect.width < 720, node.rect.height < 160,
                              headingKeys.contains(where: offerKey(node.text).contains) else { return false }
                        let gap = buttons.minY - node.rect.maxY
                        return gap >= -12 && gap < 245 && node.rect.maxX > buttons.minX - 80 && node.rect.minX < buttons.maxX + 80
                    }
                    // Safari exposes a heading and its static-text child separately.
                    let structural = headings.filter { $0.role == "AXHeading" }
                    let titles = structural.isEmpty ? headings : structural
                    if titles.count == 1, let heading = titles.first {
                        let rect = heading.rect.union(buttons).intersection(viewport)
                        offer = candidate(nodes.filter { !$0.rect.isEmpty && rect.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) },
                                          group: nil, rect: rect, action: action)
                    }
                }
            }
            if let offer, !output.contains(where: { $0.signature == offer.signature }) { output.append(offer) }
        }
        return output
    }

    // An accept button is evidence of a consent panel, never a dismissal target.
    private static func privacyPanel(_ nodes: [Node], viewport: CGRect, pid: pid_t, appName: String,
                                     bundleId: String, origin: String?) -> WebOverlay? {
        let controls = nodes.indices.filter { nodes[$0].role == "AXButton" && viewport.intersects(nodes[$0].rect) }
        let anchors = controls.filter { Policy.isPrivacyAction(nodes[$0].text) }
        for idx in anchors {
            let anchor = nodes[idx]
            var ancestor = anchor.parent
            while let index = ancestor {
                let group = nodes[index]
                ancestor = group.parent
                if group.role == "AXWebArea" { break }
                let region = group.rect.intersection(viewport)
                guard !region.isEmpty, group.semantic || region.width * region.height < viewport.width * viewport.height * 0.88,
                      region.height > 55, region.width >= 150 else { continue }
                let children = nodes[index...].dropFirst().prefix { descendant($0.parent, of: index, nodes: nodes) }
                let texts = children.filter { !$0.text.isEmpty && region.intersects($0.rect) }
                let description = texts.filter { $0.role == "AXStaticText" || $0.role == "AXHeading" }
                    .map(\.text).joined(separator: " ")
                guard description.localizedCaseInsensitiveContains("cookie") ||
                      description.contains("隐私偏好") else { continue }
                let body = String((description + " " + texts.filter { $0.role == "AXButton" }
                    .map(\.text).joined(separator: " ")).prefix(4000))
                guard Policy.classify(body)?.0 == .cookieConsent else { continue }
                let close = texts.first { $0.label != nil && AX.canPress($0.element) }
                return WebOverlay(pid: pid, appName: appName, bundleId: bundleId, webArea: viewport,
                                  region: region, text: body, containerElement: group.element, closeButton: close?.element, origin: origin,
                                  closeTitle: close?.label ?? "", signature: "web|\(pid)|\(CFHash(group.element))",
                                  hasFocusedInput: children.contains { $0.focusedInput })
            }
        }
        // Some browser providers flatten the notice, its two choice buttons, and
        // its paragraph into siblings directly below AXWebArea.
        for idx in anchors {
            let anchor = nodes[idx]
            let neighbors = anchors.map { nodes[$0] }.filter {
                abs($0.rect.midY - anchor.rect.midY) < max(50, anchor.rect.height) &&
                abs($0.rect.midX - anchor.rect.midX) < 480
            }
            guard Set(neighbors.map(\.text)).count >= 2 else { continue }
            let buttons = neighbors.reduce(CGRect.null) { $0.union($1.rect) }
            let paragraphs = nodes.filter { node in
                let dx = max(0, max(node.rect.minX - buttons.maxX, buttons.minX - node.rect.maxX))
                let gap = buttons.minY - node.rect.maxY
                return node.role == "AXStaticText" && viewport.intersects(node.rect) && dx < 50 &&
                    gap > -25 && gap < 250 && node.text.count > 16 &&
                    Policy.classify(node.text)?.0 == .cookieConsent
            }
            guard !paragraphs.isEmpty else { continue }
            let region = paragraphs.reduce(buttons) { $0.union($1.rect) }.intersection(viewport)
            let text = String((paragraphs + neighbors).map(\.text).joined(separator: " ").prefix(4000))
            return WebOverlay(pid: pid, appName: appName, bundleId: bundleId, webArea: viewport,
                              region: region, text: text, containerElement: nil, closeButton: nil,
                              origin: origin, closeTitle: "", signature: "web|\(pid)|\(CFHash(anchor.element))",
                              hasFocusedInput: false)
        }
        return nil
    }

    private static func rank(_ label: String) -> Int {
        label.range(of: "^(close|关闭|dismiss|[×✕✖x]$)", options: [.regularExpression, .caseInsensitive]) == nil ? 1 : 2
    }

    private static func descendant(_ parent: Int?, of ancestor: Int, nodes: [Node]) -> Bool {
        var next = parent
        while let index = next {
            if index == ancestor { return true }
            next = nodes[index].parent
        }
        return false
    }

    private static func collect(_ element: AXUIElement, parent: Int?, depth: Int, budget: inout Int, nodes: inout [Node]) {
        guard depth <= 26, budget > 0 else { return }
        budget -= 1
        // One IPC round trip for the structural attributes. The value of a text
        // field is never requested, including password and focused editors.
        let keys = [kAXRoleAttribute, kAXSubroleAttribute, kAXPositionAttribute, kAXSizeAttribute,
                    kAXFocusedAttribute, kAXChildrenAttribute]
        guard let values = attributes(element, keys: keys),
              let role = values[0] as? String else { return }
        let control = ["AXButton", "AXLink", "AXImage"].contains(role)
        let input = ["AXTextField", "AXTextArea", "AXSecureTextField", "AXComboBox"].contains(role)
        let readable = control || role == "AXHeading" || role == "AXStaticText" || role.contains("Dialog")
        let labels = readable ? attributes(element, keys: [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute])?
            .compactMap { $0 as? String }.filter { !$0.isEmpty } ?? [] : []
        var point = CGPoint.zero
        var size = CGSize.zero
        if CFGetTypeID(values[2] as CFTypeRef) == AXValueGetTypeID(),
           CFGetTypeID(values[3] as CFTypeRef) == AXValueGetTypeID() {
            _ = AXValueGetValue(values[2] as! AXValue, .cgPoint, &point)
            _ = AXValueGetValue(values[3] as! AXValue, .cgSize, &size)
        }
        let index = nodes.count
        nodes.append(Node(element: element, parent: parent, role: role, kind: values[1] as? String ?? "",
                          rect: CGRect(origin: point, size: size), text: String((labels.first ?? "").prefix(550)),
                          label: control ? labels.first(where: Policy.isDismiss) : nil,
                          focusedInput: input && (values[4] as? NSNumber)?.boolValue == true))
        var children = values[5] as? [AXUIElement] ?? []
        // CMPs and portal overlays are commonly appended after the full page.
        if depth < 2 { children.reverse() }
        for child in children {
            guard budget > 0 else { break }
            collect(child, parent: index, depth: depth + 1, budget: &budget, nodes: &nodes)
        }
    }

    private static func attributes(_ element: AXUIElement, keys: [String]) -> [Any]? {
        var result: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, keys as CFArray, [], &result) == .success,
              let values = result as? [Any], values.count == keys.count else { return nil }
        return values
    }

    private static func findWebArea(_ el: AXUIElement, depth: Int, budget: inout Int) -> AXUIElement? {
        guard depth <= 12, budget > 0 else { return nil }
        budget -= 1
        if AX.string(el, kAXRoleAttribute) == "AXWebArea" { return el }
        for child in AX.children(el) {
            if let found = findWebArea(child, depth: depth + 1, budget: &budget) { return found }
        }
        return nil
    }

    static func frame(of el: AXUIElement) -> CGRect? {
        guard let p = AX.point(el, kAXPositionAttribute), let s = AX.size(el, kAXSizeAttribute),
              p.x.isFinite, p.y.isFinite, s.width.isFinite, s.height.isFinite else { return nil }
        return CGRect(origin: p, size: s)
    }
}
