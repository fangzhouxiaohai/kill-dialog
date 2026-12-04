import Cocoa

@main
enum BrowserPromptTest {
    private final class Action: NSObject {
        var presses = 0
        weak var panel: NSPanel?
        @objc func dismiss() { presses += 1; panel?.close() }
    }

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let bundle = "com.google.chrome.for.testing"
        var cfg = Config()
        cfg.mode = "auto"
        precondition(!cfg.categoryOn(.browserTranslation) && !cfg.categoryOn(.browserSavePassword))
        precondition(WebScanner.requiresRegisteredRule(bundle: bundle, config: cfg))
        precondition(WebScanner.requiresRegisteredRule(bundle: "com.apple.Safari", config: cfg, safariExtension: true))
        precondition(!WebScanner.requiresRegisteredRule(bundle: "com.apple.Safari", config: cfg, safariExtension: false))
        precondition(!WebScanner.requiresRegisteredRule(bundle: "com.tinyspeck.slackmacgap", config: cfg))
        cfg.browserWebFallback = true
        precondition(!WebScanner.requiresRegisteredRule(bundle: bundle, config: cfg))
        precondition(!BrowserPrompt.permits(.browserTranslation, bundle: "example.fake.Chrome", config: cfg))

        if CommandLine.arguments.count == 3, let pid = Int32(CommandLine.arguments[1]),
           let category = Category(rawValue: CommandLine.arguments[2]) {
            let windows = AX.windows(of: pid)
            guard let browser = NSRunningApplication(processIdentifier: pid), browser.bundleIdentifier == bundle,
                  windows.contains(where: { AX.string($0, kAXTitleAttribute).contains("detection fixture") ||
                                        AX.string($0, kAXTitleAttribute).contains("Native prompts fixture") }) else {
                fatalError("expected the dedicated Chrome for Testing fixture")
            }
            let fixture = windows.first { AX.string($0, kAXTitleAttribute).contains("English language detection fixture") }!
            func prompts() -> [BrowserPrompt.Target] { BrowserPrompt.roots(in: [fixture]).filter { $0.category == category } }
            cfg.categories[category.rawValue] = false
            let before = prompts()
            precondition(before.count == 1, "expected one real native \(category.rawValue) prompt, observed \(before.count)")
            precondition(!BrowserPrompt.permits(category, bundle: bundle, config: cfg))
            Thread.sleep(forTimeInterval: 0.2)
            precondition(prompts().count == 1)
            cfg.categories[category.rawValue] = true
            precondition(BrowserPrompt.permits(category, bundle: bundle, config: cfg))
            let result = BrowserPrompt.close(before[0])
            precondition(result.ok && prompts().isEmpty, result.detail)
            precondition(AX.windows(of: pid).contains(where: { AX.string($0, kAXSubroleAttribute) == "AXStandardWindow" }))
            print("PASS real Chrome for Testing retained \(category.rawValue) when disabled, then closed only its bubble")
            return
        }

        func fixture(_ title: String, labels: [String], password: Bool = false,
                     boundary: NSAccessibility.Role? = nil) -> (NSPanel, Action) {
            let window = NSPanel(contentRect: NSRect(x: 400, y: 280, width: 560, height: 130),
                                styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.hidesOnDeactivate = false
            window.title = title
            let action = Action(); action.panel = window
            var host = window.contentView!
            if let boundary {
                let view = NSView(frame: host.bounds)
                view.setAccessibilityElement(true)
                view.setAccessibilityRole(boundary)
                host.addSubview(view)
                host = view
            }
            for (i, label) in (labels + ["关闭"]).enumerated() {
                let button = NSButton(title: label, target: nil, action: nil)
                button.frame = NSRect(x: CGFloat(i * 100 + 8), y: 70, width: 94, height: 28)
                if label == "关闭" { button.target = action; button.action = #selector(Action.dismiss) }
                host.addSubview(button)
            }
            if password {
                let field = NSSecureTextField(frame: NSRect(x: 8, y: 24, width: 120, height: 28))
                host.addSubview(field)
            }
            window.orderFrontRegardless()
            return (window, action)
        }
        func targets() -> [BrowserPrompt.Target] {
            BrowserPrompt.roots(in: AX.windows(of: ProcessInfo.processInfo.processIdentifier))
        }
        func settle() { RunLoop.current.run(until: Date().addingTimeInterval(0.15)) }
        DispatchQueue.main.async {
            for (category, title, labels, field) in [
                (Category.browserTranslation, "", ["英语", "中文（简体）", "更多选项"], false),
                (.browserSavePassword, "Save password?", ["Save", "Never"], true),
                (.browserSavePassword, "要更新密码吗？", ["更新", "以后再说"], true),
                (.browserPromotion, "将 Chrome 设为默认浏览器", ["设为默认浏览器"], false)
            ] {
                let (panel, action) = fixture(title, labels: labels, password: field)
                settle()
                guard let target = targets().first(where: { $0.category == category }) else {
                    fatalError("missed native fixture: \(category) \(title)")
                }
                cfg.categories[category.rawValue] = false
                precondition(!BrowserPrompt.permits(category, bundle: bundle, config: cfg) && panel.isVisible)
                cfg.categories[category.rawValue] = true
                precondition(BrowserPrompt.permits(category, bundle: bundle, config: cfg))
                let result = BrowserPrompt.close(target)
                precondition(result.ok && !panel.isVisible && action.presses == 1, result.detail)
                settle()
            }
            for boundary in [NSAccessibility.Role(rawValue: "AXWebArea"), .toolbar] {
                let (panel, action) = fixture("", labels: ["英语", "中文（简体）", "更多选项"], boundary: boundary)
                settle()
                precondition(targets().isEmpty && action.presses == 0 && panel.isVisible)
                panel.close(); settle()
            }
            let (permission, action) = fixture("Save password?", labels: ["Save", "Allow"], password: true)
            settle()
            precondition(targets().isEmpty && action.presses == 0 && permission.isVisible)
            permission.close()
            print("PASS untitled English/Chinese translation, save/update password and default browser offers")
            print("PASS OFF retained then ON dismissed native panels; protected web and toolbar lookalikes and permissions")
            print("PASS registry checks for Chrome/Safari vs embedded app, opt-in desktop web fallback and bundle gate")
            exit(0)
        }
        app.run()
    }
}
