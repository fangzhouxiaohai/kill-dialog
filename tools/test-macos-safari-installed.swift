// External acceptance client. Only the Safari chrome controls for the new
// private window are actuated. No watcher or product modules are linked.
import Cocoa
import ApplicationServices

@main
enum InstalledSafariTest {
    struct Failure: Error, CustomStringConvertible { let description: String; init(_ text: String) { description = text } }
    static func value(_ el: AXUIElement, _ key: String) -> CFTypeRef? {
        var raw: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, key as CFString, &raw) == .success ? raw : nil
    }
    static func string(_ el: AXUIElement, _ key: String) -> String { value(el, key) as? String ?? "" }
    static func children(_ el: AXUIElement) -> [AXUIElement] { value(el, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    static func wait(_ seconds: Double, for ready: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if ready() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.20))
        } while Date() < end
        return ready()
    }
    static func find(_ node: AXUIElement, depth: Int = 0, ignoringPages: Bool = true, match: (AXUIElement) -> Bool) -> AXUIElement? {
        guard depth < 14 else { return nil }
        if match(node) { return node }
        if ignoringPages && string(node, kAXRoleAttribute) == "AXWebArea" { return nil }
        for child in children(node) {
            if let result = find(child, depth: depth + 1, ignoringPages: ignoringPages, match: match) { return result }
        }
        return nil
    }
    static func press(_ control: AXUIElement, _ action: String = kAXPressAction) throws {
        guard AXUIElementPerformAction(control, action as CFString) == .success else { throw Failure("Safari chrome action failed") }
    }
    static func run() throws {
        _ = NSApplication.shared
        let regular = ProcessInfo.processInfo.environment["KD_SAFARI_REGULAR"] == "1"
        let args = CommandLine.arguments
        guard args.count == 4, let local = URL(string: args[1]), local.host == "127.0.0.1",
              let external = URL(string: args[3]), external.scheme == "https",
              let browser = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").first,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: "dev.killdialog.app")
                .first(where: { $0.bundleURL?.standardizedFileURL.path == "/Applications/KillDialog.app" }) else {
            throw Failure("Expected running installed KillDialog, Safari, loopback fixture, log path and public URL")
        }
        print("Installed KillDialog", Bundle(url: app.bundleURL!)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") ?? "?", "pid", app.processIdentifier)
        let logs = URL(fileURLWithPath: args[2])
        func offset() -> UInt64 { ((try? FileManager.default.attributesOfItem(atPath: logs.path)[.size]) as? NSNumber)?.uint64Value ?? 0 }
        func entries(after offset: UInt64) -> [[String: Any]] {
            guard let handle = try? FileHandle(forReadingFrom: logs) else { return [] }
            defer { try? handle.close() }
            try? handle.seek(toOffset: offset)
            let appended = (try? handle.readToEnd()) ?? Data()
            return String(decoding: appended, as: UTF8.self).split(separator: "\n").compactMap { s in
                let json = (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any]
                return json?["bundleId"] as? String == "com.apple.Safari" ? json : nil
            }
        }
        let b = AXUIElementCreateApplication(browser.processIdentifier)
        func windows() -> [AXUIElement] { value(b, kAXWindowsAttribute) as? [AXUIElement] ?? [] }
        let newTitles = regular ? ["New Window", "新建窗口", "新增視窗"] : ["New Private Window", "新建无痕浏览窗口", "新增私密視窗"]
        guard let menu = value(b, kAXMenuBarAttribute), let file = children(menu as! AXUIElement).first(where: {
            ["File", "文件", "檔案"].contains(string($0, kAXTitleAttribute))
        }), let newPrivate = find(file, match: { newTitles.contains(string($0, kAXTitleAttribute)) })
        else { throw Failure("Safari private-window menu unavailable") }
        let originals = windows()
        browser.activate(options: [])
        try press(newPrivate)
        var own: AXUIElement?
        _ = wait(8) { own = windows().first { n in !originals.contains { CFEqual($0, n) } }; return own != nil }
        guard let window = own else { throw Failure("Private window did not open") }
        defer { if let close = value(window, kAXCloseButtonAttribute) { try? press(close as! AXUIElement) } }
        var field: AXUIElement?
        _ = wait(6) {
            field = find(window, match: { el in
                guard string(el, kAXRoleAttribute) == "AXTextField" else { return false }
                let name = string(el, kAXDescriptionAttribute).lowercased()
                let privateField = name.contains("private") || name.contains("无痕") || name.contains("私密")
                return regular ? (!privateField && (name.contains("search") || name.contains("搜索") || name.contains("搜尋") || name.contains("address"))) : privateField
            }); return field != nil
        }
        guard let address = field else { throw Failure("Missing private window address bar") }
        func navigate(_ url: URL) throws {
            guard AXUIElementSetAttributeValue(address, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success,
                  AXUIElementSetAttributeValue(address, kAXValueAttribute as CFString, url.absoluteString as CFString) == .success else {
                throw Failure("Could not set the new window address")
            }
            try press(address, kAXConfirmAction)
        }
        func document() -> AXUIElement? {
            find(window, match: { string($0, kAXRoleAttribute) == "AXWebArea" })
        }
        func currentHost() -> String? {
            guard let doc = document() else { return nil }
            return (value(doc, kAXURLAttribute) as? URL)?.host
        }
        let mark = offset()
        try navigate(local)
        guard wait(10, for: { string(window, kAXTitleAttribute).contains("KillDialog Safari fixture") }) else { throw Failure("Fixture unavailable") }
        let matched = wait(22) {
            entries(after: mark).contains { ($0["title"] as? String ?? "").contains("Chrome") && $0["ok"] as? Bool == true && $0["acted"] as? Bool == true }
        }
        let localClosed = entries(after: mark).filter { ($0["title"] as? String ?? "").contains("Chrome") && $0["acted"] as? Bool == true }
        print("Installed local fixture confirmed=\(matched) actionCount=\(localClosed.count) pagePreserved=\(currentHost() == local.host)")
        let publicMark = offset()
        try navigate(external)
        // Hold focus in the observer until we have seen the actual controls. This
        // lets the normal frontmost-app watcher act only after the baseline sample.
        var panel: NSPanel?
        if regular {
            NSApplication.shared.setActivationPolicy(.accessory)
            panel = NSPanel(contentRect: NSRect(x: 70, y: 100, width: 230, height: 50), styleMask: [.titled],
                            backing: .buffered, defer: false)
            panel?.title = "KillDialog Safari 验收"; panel?.isReleasedWhenClosed = false
            panel?.makeKeyAndOrderFront(nil)
            NSApplication.shared.activate(ignoringOtherApps: true)
            _ = wait(2) { NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() }
        }
        defer { panel?.close() }
        let loaded = wait(17) { currentHost()?.hasSuffix(external.host!.replacingOccurrences(of: "www.", with: "")) == true }
        guard loaded else { throw Failure("Public test document did not load") }
        var oldButton: AXUIElement?
        var promptTitle = "", closeName = ""
        func coordinates(_ node: AXUIElement) -> CGPoint? {
            var p = CGPoint.zero
            guard let raw = value(node,kAXPositionAttribute), CFGetTypeID(raw)==AXValueGetTypeID(),
                  AXValueGetValue(raw as! AXValue,.cgPoint,&p) else { return nil }
            return p
        }
        let expectedHeadings = ["where are we shipping to", "it's your story", "it’s your story", "give now and double", "introducing fin 4", "where would you like us to ship"]
        func publicOffer() -> (String, String, AXUIElement)? {
            guard let doc = document() else { return nil }
            var headings: [(String, CGPoint)] = []
            var buttons: [(String, CGPoint, AXUIElement)] = []
            var left = 1100
            func inspect(_ node: AXUIElement, _ depth: Int) {
                guard left > 0, depth < 25 else { return }; left -= 1
                var raw: CFArray?
                let keys = [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXChildrenAttribute]
                guard AXUIElementCopyMultipleAttributeValues(node, keys as CFArray, [], &raw) == .success,
                      let items = raw as? [Any], items.count == 4, let role = items[0] as? String else { return }
                let label = [items[1] as? String, items[2] as? String].compactMap { $0 }.first(where: { !$0.isEmpty }) ?? ""
                if role == "AXStaticText" || role == "AXHeading" {
                    let candidate = label.isEmpty ? string(node,kAXValueAttribute) : label
                    if expectedHeadings.contains(where: candidate.lowercased().contains), let pos = coordinates(node) {
                        headings.append((String(candidate.prefix(70)),pos))
                    }
                } else if ["AXButton","AXLink"].contains(role), ["close","close banner","close dialog"].contains(label.lowercased()),
                          let pos = coordinates(node) { buttons.append((label,pos,node)) }
                if ["AXStaticText","AXTextField","AXTextArea","AXSecureTextField","AXImage"].contains(role) { return }
                for c in (items[3] as? [AXUIElement] ?? []).reversed() { inspect(c, depth + 1) }
            }
            inspect(doc,0)
            guard let pair = headings.flatMap({ h in buttons.compactMap { b -> (String,String,AXUIElement,CGFloat)? in
                let dy = abs(b.1.y-h.1.y), dx = abs(b.1.x-h.1.x)
                guard dy < 225, dx < 1350 else { return nil }
                return (h.0,b.0,b.2,dy*3+dx)
            } }).min(by: { $0.3 < $1.3 }) else { return nil }
            return (pair.0,pair.1,pair.2)
        }
        if regular {
            _ = wait(8) {
                guard let (heading,label,button) = publicOffer() else { return false }
                promptTitle=heading; closeName=label; oldButton=button; return true
            }
            panel?.orderOut(nil); browser.activate(options: [.activateAllWindows])
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
        let found = wait(12) { entries(after: publicMark).contains { $0["ok"] as? Bool == true && $0["acted"] as? Bool == true } }
        let publicEvents = entries(after: publicMark).filter { $0["acted"] as? Bool == true }
        let pagePreserved = currentHost()?.hasSuffix(external.host!.replacingOccurrences(of: "www.", with: "")) == true
        print("PUBLIC \(currentHost() ?? "?") pagePreserved=\(pagePreserved), successfulPopupAction=\(found), categories=\(publicEvents.compactMap { $0["category"] as? String })")
        if regular {
            let disappeared = oldButton != nil && publicOffer() == nil
            print("Ordinary Safari target=«\(promptTitle)» control=«\(closeName)» seenBefore=\(oldButton != nil) absentAfter=\(disappeared) pageTitle=«\(string(window,kAXTitleAttribute))»")
            guard found && disappeared && pagePreserved else { throw Failure("Could not verify public overlay removal in ordinary Safari") }
        }
        guard matched && localClosed.count == 1 else { throw Failure("Installed process did not confirm one fixture dismissal") }
        guard originals.allSatisfy({ original in windows().contains { CFEqual(original, $0) } }) else { throw Failure("Original Safari window missing") }
        print("Existing Safari windows preserved: \(originals.count)/\(originals.count)")
    }
    static func main() {
        do { try run() } catch { FileHandle.standardError.write(Data("FAIL \(error)\n".utf8)); exit(1) }
    }
}
