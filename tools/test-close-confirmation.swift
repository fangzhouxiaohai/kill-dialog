import AppKit
import ApplicationServices

@main
enum CloseConfirmationTest {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let test = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 240, height: 140),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        test.title = "Kill-Dialog close verification"
        test.isReleasedWhenClosed = false
        test.orderFrontRegardless()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            let pid = ProcessInfo.processInfo.processIdentifier
            guard let target = AX.windows(of: pid).first(where: { AX.string($0, kAXTitleAttribute) == test.title }) else {
                fatalError("The fixture window is missing from the accessibility tree")
            }

            DispatchQueue.global().async {
                let falseSuccess = Actuator.confirmClose(.success, started: Date()) {
                    Actuator.disappeared(target)
                }
                precondition(!falseSuccess.ok && falseSuccess.detail == "点按后窗口仍存在")

                let denied = Actuator.confirmClose(.actionUnsupported, started: Date()) {
                    Actuator.disappeared(target)
                }
                precondition(!denied.ok && denied.detail == "关闭控件点按失败")

                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { test.close() }
                let lateError = Actuator.confirmClose(.cannotComplete, started: Date()) {
                    Actuator.disappeared(target)
                }
                precondition(lateError.ok && lateError.detail == "已关闭窗口")
                print("PASS: an AX error followed by window disappearance is counted as a close")
                print("PASS: a still-present window stays failed after success or error from AX")
                exit(EXIT_SUCCESS)
            }
        }

        app.run()
    }
}
