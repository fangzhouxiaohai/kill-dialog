import Cocoa
import ApplicationServices

@main
enum CaptureRuleTest {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        func panel(_ x: CGFloat) -> NSPanel {
            let window = NSPanel(contentRect: NSRect(x: x, y: 130, width: 325, height: 150),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.hidesOnDeactivate = false
            window.title = "Workspace tips for the clips panel"
            let label = NSTextField(labelWithString: "Drag a clip here to create your first sequence")
            label.frame = NSRect(x: 10, y: 60, width: 310, height: 40)
            window.contentView?.addSubview(label)
            window.orderFrontRegardless()
            return window
        }
        let first = panel(120)
        let pid = ProcessInfo.processInfo.processIdentifier
        let bundle = "dev.killdialog.capture-rule-test"
        func current() -> (Candidate, AXUIElement) {
            let until = Date().addingTimeInterval(3)
            var target: AXUIElement?
            repeat {
                target = AX.windows(of: pid).first(where: { AX.string($0, kAXTitleAttribute) == first.title })
                if target == nil { RunLoop.current.run(until: Date().addingTimeInterval(0.08)) }
            } while target == nil && Date() < until
            guard let element = target else {
                fatalError("Missing fixture window")
            }
            let m = AX.meta(element, screen: AX.screenFrame)
            return (Candidate(id: "fixture", ts: 0, ageMs: 0, pid: pid, appName: "Fixture", bundleId: bundle,
                              window: m, text: AX.text(of: element), edge: "center"), element)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            let (before, original) = current()
            let rect = CGRect(x: before.window.x, y: before.window.y, width: before.window.w, height: before.window.h)
            let payload = CaptureController.shared.payload(for: before, rect: rect, web: false)
            let created = payload.rule(strict: "text")!
            let rule = try! JSONDecoder().decode(Rule.self, from: JSONEncoder().encode(created))
            let sizeRule = payload.rule(strict: "visual")!
            let anchorRule = payload.rule(strict: "anchor")!
            var unrelated = before
            unrelated.text = "Open a different workspace"
            precondition(!rule.matches(unrelated))
            unrelated = before
            unrelated.window.role = "AXWebOverlay"
            precondition(!rule.matches(unrelated))
            unrelated = before
            unrelated.window.w *= 2
            precondition(!sizeRule.matches(unrelated))
            unrelated = before
            unrelated.edge = "left"
            precondition(!anchorRule.matches(unrelated))

            var web = before
            web.window.role = "AXWebOverlay"
            web.window.webOrigin = "https://app.example"
            let webRule = CaptureController.shared.payload(for: web, rect: rect, web: true).rule(strict: "text")!
            precondition(webRule.matches(web))
            web.window.webOrigin = "https://other.example"
            precondition(!webRule.matches(web))

            first.close()
            let replacement = panel(420)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                var (after, target) = current()
                precondition(!CFEqual(original, target))
                precondition(abs(after.window.x - before.window.x) > 100)
                after.edge = "right"
                Judge.shared.decide(&after, config: Config(), screenArea: 1_500_000, protectedReason: nil,
                                    userTriggered: true, rules: [rule])
                precondition(after.ruleId == rule.id && after.verdict == .auto)
                let result = Actuator.close(window: target, pid: pid)
                precondition(result.ok, result.detail)
                precondition(!replacement.isVisible)
                print("PASS: persisted selection rule closed its moved, recreated AppKit window")
                print("PASS: rejected changed text, different surface/origin, wrong size and wrong anchor")
                exit(0)
            }
        }
        app.run()
    }
}
