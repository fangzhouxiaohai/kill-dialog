import Cocoa

@main
enum SafariPromotionTest {
    struct Failure: Error, CustomStringConvertible { let description: String; init(_ s: String) { description = s } }
    static func require(_ condition: Bool, _ reason: String) throws { if !condition { throw Failure(reason) } }
    static func until(_ seconds: Double, _ ready: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if ready() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.12))
        } while Date() < end
        return ready()
    }
    static func find(_ n: AXUIElement, depth: Int = 0, match: (AXUIElement) -> Bool) -> AXUIElement? {
        if depth > 12 || AX.string(n, kAXRoleAttribute) == "AXWebArea" { return nil }
        if match(n) { return n }
        for child in AX.children(n) { if let target = find(child, depth: depth + 1, match: match) { return target } }
        return nil
    }
    static func run() throws {
        _ = NSApplication.shared
        guard let isolated = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.path ==
                URL(fileURLWithPath: isolated).appendingPathComponent("Library/Application Support").path,
              CommandLine.arguments.count >= 2, let url = URL(string: CommandLine.arguments[1]),
              url.host == "127.0.0.1", let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").first
        else { throw Failure("Use the runner with a loopback fixture and isolated configuration") }
        let pid = app.processIdentifier, bundle = "com.apple.Safari"
        var cfg = Config()
        cfg.mode = "auto"; cfg.pauseInFullscreen = false
        for kind in Category.allCases { cfg.categories[kind.rawValue] = false }
        for other in NSWorkspace.shared.runningApplications {
            if let id = other.bundleIdentifier, id != bundle { cfg.appEnabled[id] = false }
        }
        try require(!WebScanner.requiresRegisteredRule(bundle: bundle, config: cfg, safariExtension: false), "No-extension fallback")
        try require(WebScanner.requiresRegisteredRule(bundle: bundle, config: cfg, safariExtension: true), "Enabled-extension ownership")
        cfg.browserWebFallback = false
        try require(WebScanner.requiresRegisteredRule(bundle: bundle, config: cfg, safariExtension: false), "Explicit extension-only override")
        cfg.browserWebFallback = nil
        Store.shared.saveConfig(cfg)
        let axApp = AX.appElement(pid)
        guard let menu = AX.attr(axApp, kAXMenuBarAttribute),
              let file = AX.children(menu as! AXUIElement).first(where: { ["File","文件","檔案"].contains(AX.string($0, kAXTitleAttribute)) }),
              let item = find(file, match: { ["New Private Window","新建无痕浏览窗口","新增私密視窗"].contains(AX.string($0, kAXTitleAttribute)) }) else {
            throw Failure("Safari private window menu unavailable")
        }
        let starting = AX.windows(of: pid)
        app.activate(options: [])
        try require(AXUIElementPerformAction(item, kAXPressAction as CFString) == .success, "New private window")
        var created: AXUIElement?
        _ = until(8) {
            created = AX.windows(of: pid).first { candidate in !starting.contains { CFEqual(candidate, $0) } }
            return created != nil
        }
        guard let window = created else { throw Failure("Safari did not create the test window") }
        defer {
            Watcher.shared.stop()
            if let close = AX.attr(window, kAXCloseButtonAttribute) {
                AXUIElementPerformAction(close as! AXUIElement, kAXPressAction as CFString)
            }
        }
        var address: AXUIElement?
        _ = until(6) {
            address = find(window, match: { n in
                guard AX.string(n, kAXRoleAttribute) == "AXTextField" else { return false }
                let d = AX.string(n, kAXDescriptionAttribute).lowercased()
                return d.contains("private") || d.contains("无痕") || d.contains("私密")
            })
            return address != nil
        }
        guard let address else { throw Failure("No address field in the new private window") }
        func go(_ destination: URL) throws {
            try require(AXUIElementSetAttributeValue(address, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success, "Address focus")
            try require(AXUIElementSetAttributeValue(address, kAXValueAttribute as CFString, destination.absoluteString as CFString) == .success, "Address assignment")
            try require(AXUIElementPerformAction(address, kAXConfirmAction as CFString) == .success, "Address confirmation")
        }
        func offers() -> [WebOverlay] {
            WebScanner.overlays(pid: pid, appName: "Safari", bundleId: bundle, in: window).filter(\.confirmedBrowserOffer)
        }
        try go(url)
        try require(until(10, { AX.string(window, kAXTitleAttribute).contains("KillDialog Safari fixture") }), "Local page did not load")
        guard until(8, { offers().count == 1 }), let sample = offers().first else { throw Failure("Did not identify the plain Chrome promotion group") }
        try require(["不使用 Chrome", "Don't use Chrome"].contains(sample.closeTitle), "Unexpected AX control: " + sample.closeTitle)
        Watcher.shared.start()
        RunLoop.current.run(until: Date().addingTimeInterval(3.4))
        try require(offers().count == 1, "Disabled promotion was dismissed")
        cfg.categories[Category.appPromotion.rawValue] = true
        Store.shared.saveConfig(cfg)
        try require(until(20, { Store.shared.logs.contains { $0.bundleId == bundle && $0.category == Category.appPromotion.zh && $0.acted && $0.ok } }),
                    "Production Watcher never confirmed the decline")
        try require(offers().isEmpty && AX.string(window, kAXTitleAttribute).contains("KillDialog Safari fixture"), "Safari page closed or promotion still present")
        let actions = Store.shared.logs.filter(\.acted)
        try require(actions.count == 1 && actions[0].ok, "Action logged more than once or not confirmed")
        print("PASS Safari private window; held with category OFF; ON pressed «\(sample.closeTitle)» once and kept the document")
        Watcher.shared.stop()
        if CommandLine.arguments.contains("--public") {
            try go(URL(string: "https://www.google.com/?hl=zh-CN")!)
            try require(until(15, { AX.string(window, kAXTitleAttribute).contains("Google") }), "Public Google did not load")
            RunLoop.current.run(until: Date().addingTimeInterval(4))
            if let live = offers().first {
                let result = WebScanner.close(live)
                try require(result.ok && offers().isEmpty, "Public offer was not dismissed")
                print("PASS public Google showed and dismissed «\(live.closeTitle)»")
            } else { print("PUBLIC Google loaded; Chrome offer not served in this private session") }
        }
        let remaining = AX.windows(of: pid)
        try require(starting.allSatisfy { original in remaining.contains { CFEqual(original, $0) } }, "An original Safari window disappeared")
    }
    static func main() {
        do { try run() } catch { FileHandle.standardError.write(Data("FAIL \(error)\n".utf8)); exit(1) }
    }
}
