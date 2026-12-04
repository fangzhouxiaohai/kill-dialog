import Cocoa
import ApplicationServices

private final class FixtureAction: NSObject {
    let panel: NSView
    var invoked = false
    init(panel: NSView) { self.panel = panel }
    @objc func dismiss() {
        invoked = true
        panel.removeFromSuperview()
    }
}

/// Exercise the production AX scanner against window-owned AX elements without macOS privacy prompts.
@main
enum WebPanelTest {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let window = NSWindow(contentRect: CGRect(x: 130, y: 100, width: 900, height: 620),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Kill-Dialog panel test"
        let page = NSView(frame: CGRect(x: 0, y: 0, width: 900, height: 620))
        page.setAccessibilityElement(true)
        page.setAccessibilityRole(NSAccessibility.Role(rawValue: "AXWebArea"))
        window.contentView = page
        let panel = NSView(frame: CGRect(x: 25, y: 15, width: 450, height: 260))
        panel.setAccessibilityElement(true)
        panel.setAccessibilityRole(.group)
        page.addSubview(panel)
        let message = NSTextField(wrappingLabelWithString: "IKEA US and our digital partners use cookies and optional cookies.")
        message.frame = CGRect(x: 12, y: 120, width: 400, height: 70)
        let accept = NSButton(title: "Accept", target: nil, action: nil)
        let choices = NSButton(title: "Your privacy choices", target: nil, action: nil)
        accept.frame = CGRect(x: 15, y: 15, width: 110, height: 35)
        choices.frame = CGRect(x: 135, y: 15, width: 200, height: 35)
        for child in [message, accept, choices] as [NSView] { panel.addSubview(child) }
        let unknown = NSView(frame: CGRect(x: 500, y: 300, width: 330, height: 180))
        unknown.setAccessibilityElement(true)
        unknown.setAccessibilityRole(.group)
        page.addSubview(unknown)
        let line = NSTextField(labelWithString: "Workspace ribbon reminder #740")
        line.frame = CGRect(x: 10, y: 100, width: 310, height: 28)
        unknown.addSubview(line)
        let target = FixtureAction(panel: unknown)
        let dismiss = NSButton(title: "Not now", target: target, action: #selector(FixtureAction.dismiss))
        dismiss.frame = CGRect(x: 50, y: 10, width: 140, height: 32)
        unknown.addSubview(dismiss)
        window.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            let results = WebScanner.overlays(pid: getpid(), appName: "Fixture", bundleId: "fixture")
            let matched = results.filter { Policy.classify($0.text)?.0 == .cookieConsent }
            guard matched.count == 1, let notice = matched.first,
                  notice.closeButton == nil && !notice.meta.hasCloseButton else {
                print("FAIL: expected one non-actionable privacy panel, found", results.map(\.text))
                exit(1)
            }
            guard !WebScanner.close(notice).ok, accept.superview === panel, choices.superview === panel else {
                print("FAIL: a consent-only panel unexpectedly accepted a close"); exit(1)
            }
            print("PASS: native AX privacy notice detected once; consent actions excluded")
            guard let element = AX.windows(of: getpid()).first,
                  let capture = WebScanner.frame(of: element),
                  let picked = WebScanner.overlays(pid: getpid(), appName: "Fixture", bundleId: "fixture",
                                                   captureRegion: capture)
                    .first(where: { $0.text.contains("Workspace ribbon reminder") }),
                  picked.registrationOnly, picked.closeTitle == "Not now",
                  !picked.text.contains("IKEA") else {
                print("FAIL: the capture region did not isolate its unknown panel"); exit(1)
            }
            DispatchQueue.global().async {
                let result = WebScanner.close(picked)
                DispatchQueue.main.async {
                    guard result.ok, target.invoked, unknown.superview == nil, panel.superview === page else {
                        print("FAIL: selected panel close:", result.detail); exit(1)
                    }
                    print("PASS: explicitly selected unknown panel closes; adjacent privacy notice is retained")
                    exit(0)
                }
            }
        }
        app.run()
    }
}
