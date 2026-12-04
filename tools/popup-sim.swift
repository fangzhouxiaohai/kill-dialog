import Cocoa
import ApplicationServices
import WebKit

// 弹窗靶场：模拟一个"右下角促销浮层"，用来验证 Kill-Dialog 的检测与关闭链路。
// 不作为产品代码，只用于本地测试。
final class SimDelegate: NSObject, NSApplicationDelegate, WKScriptMessageHandler {
    var window: NSWindow!
    private let args = Array(CommandLine.arguments.dropFirst())

    func applicationDidFinishLaunching(_ n: Notification) {
        if args.first == "--web" { webFixture(); return }
        let title = args.first ?? "限时特惠 · 立即领取"
        let detail = args.count > 1 ? args[1] : "开通会员享 8 折，仅剩 2 小时"
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let w = NSWindow(contentRect: NSRect(x: screen.maxX - 380, y: screen.minY + 40, width: 360, height: 190),
                         styleMask: [.titled, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = title
        w.level = .normal
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = true
        w.backgroundColor = NSColor(calibratedRed: 0.12, green: 0.13, blue: 0.16, alpha: 1)

        let v = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 190))
        let label = NSTextField(labelWithString: title)
        label.font = NSFont.systemFont(ofSize: 17, weight: .semibold)
        label.frame = NSRect(x: 22, y: 128, width: 320, height: 24)
        v.addSubview(label)

        let sub = NSTextField(labelWithString: detail)
        sub.font = NSFont.systemFont(ofSize: 12)
        sub.textColor = .secondaryLabelColor
        sub.frame = NSRect(x: 22, y: 104, width: 320, height: 18)
        v.addSubview(sub)

        let close = NSButton(title: "关闭", target: self, action: #selector(quit))
        close.bezelStyle = .rounded
        close.frame = NSRect(x: 250, y: 24, width: 88, height: 30)
        v.addSubview(close)

        let claim = NSButton(title: "立即领取", target: nil, action: nil)
        claim.bezelStyle = .rounded
        claim.frame = NSRect(x: 146, y: 24, width: 96, height: 30)
        v.addSubview(claim)

        w.contentView = v
        w.orderFrontRegardless()          // 出现但**不抢焦点**，模拟真实的流氓浮层
        window = w
        let pid = ProcessInfo.processInfo.processIdentifier
        print("popup-sim pid=\(pid) shown")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            var list: CFTypeRef?
            AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &list)
            if let element = (list as? [AXUIElement])?.first {
                let data = [kAXRoleAttribute, kAXSubroleAttribute, kAXMainAttribute, kAXFocusedAttribute, kAXPositionAttribute, kAXSizeAttribute].map { name in
                    var value: CFTypeRef?
                    AXUIElementCopyAttributeValue(element, name as CFString, &value)
                    return "\(name)=\(String(describing: value))"
                }
                print(data.joined(separator: " "))
            } else { print("no AXWindows") }
            fflush(stdout)
        }
    }

    private func webFixture() {
        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "fixture")
        let web = WKWebView(frame: .zero, configuration: config)
        window = NSWindow(contentRect: NSRect(x: 180, y: 150, width: 820, height: 530),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "网页测试夹具"
        window.contentView = web
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        web.loadHTMLString("""
        <!doctype html><meta charset="utf-8">
        <style>
        body { font: 18px system-ui; margin: 40px; }
        [role=dialog] { position:fixed; inset:110px auto auto 130px; width:420px; padding:28px; background:#eee; }
        </style>
        <h1>网页正文</h1>
        <script>
        const report = text => window.webkit.messageHandlers.fixture.postMessage(text);
        report("web-ready");
        setTimeout(() => {
          const dialog = document.createElement("div");
          dialog.setAttribute("role", "dialog");
          dialog.setAttribute("aria-modal", "true");
          dialog.setAttribute("aria-label", "快速入门");
          dialog.innerHTML = "<h2>快速入门</h2><p>新手引导 第 2 步</p><button>跳过教程</button>";
          dialog.querySelector("button").onclick = () => { dialog.remove(); report("web-closed"); };
          document.body.append(dialog);
          report("web-popup");
        }, 3200);
        </script>
        """, baseURL: nil)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let marker = message.body as? String else { return }
        print(marker)
        fflush(stdout)
    }

    @objc func quit() {
        print("popup-sim close control invoked")
        fflush(stdout)
        if args.contains("--keep-running") {
            window.orderOut(nil)
        } else {
            NSApp.terminate(nil)
        }
    }
}

let app = NSApplication.shared
let d = SimDelegate()
app.delegate = d
app.setActivationPolicy(.accessory)
app.run()
