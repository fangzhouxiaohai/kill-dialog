import Cocoa
import ApplicationServices

@main
enum MacPolicyTest {
    static func main() {
        let judge = Judge.shared
        let positives: [(String, Category)] = [
            ("限时特惠 · 立即领取", .marketing), ("Limited-time offer", .marketing),
            ("下载 APP，体验更多功能", .appPromotion), ("Open in the app", .appPromotion),
            ("开通会员", .membershipUpsell), ("Upgrade to Pro", .membershipUpsell),
            ("在线客服", .proactiveChat), ("Chat with us", .proactiveChat),
            ("新手引导", .onboardingTour), ("使用教程", .onboardingTour),
            ("What's new", .onboardingTour), ("Step 2 of 5", .onboardingTour),
            ("开启推送", .notificationAsk), ("Enable notifications", .notificationAsk),
            ("邀请评价", .surveyFeedback), ("Take our survey", .surveyFeedback)
        ]
        let protectedText = [
            "限时特惠 · 是否保存更改", "新手引导 · 确认删除，操作不可撤销",
            "Coupon at checkout", "Tutorial: Enter your password", "Free trial · administrator permission",
            "Enable notifications: Allow Kill-Dialog to control this computer", "Welcome tour · sign in",
            "Getting started: sharing your screen"
        ]
        var meta = WindowMeta(role: "AXSheet", w: 350, h: 220, hasCloseButton: true)
        var c = Candidate(id: "", ts: 0, ageMs: 0, pid: 0, appName: "Test", bundleId: "test.fixture",
                          window: meta, edge: "center")
        func decision(user: Bool = false) -> Verdict {
            // Pass no rules via a unique test app identity. The shared configuration stays at its defaults.
            judge.decide(&c, config: Config(), screenArea: 1_600_000, protectedReason: judge.protectionReason(c),
                         userTriggered: user)
            return c.verdict
        }
        for (text, category) in positives {
            c.text = text
            precondition(decision() == .auto && c.category == category, text)
        }
        for text in protectedText {
            c.text = text
            precondition(decision() == .neverTouch, text)
        }
        c.text = "We use cookies. Free trial"
        precondition(decision() == .outOfScope && c.category == .cookieConsent)
        c.text = "使用教程"
        precondition(decision(user: true) == .userInitiated)
        meta.hasFocusedInput = true
        c.window = meta
        precondition(decision() == .neverTouch)
        meta.hasFocusedInput = false
        meta.hasCloseButton = false
        c.window = meta
        precondition(decision() == .suggest)
        c.window = WindowMeta(role: "AXWindow", w: 1000, h: 700, main: true, hasCloseButton: true)
        precondition(decision() == .ignore)
        c.window = WindowMeta(role: "AXWindow", subrole: "AXSystemDialog", w: 300, h: 150, hasCloseButton: true)
        precondition(decision() == .neverTouch)
        c.window = WindowMeta(role: "AXSheet", w: 350, h: 220, hasCloseButton: true)
        c.text = "Close account · volume wholesale order"
        precondition(decision() == .suggest && c.category == nil)
        c.window = WindowMeta(title: "新手引导", role: "AXWindow", subrole: "AXStandardWindow",
                              w: 360, h: 190, focused: true, main: true, hasCloseButton: true)
        c.edge = "corner_br"
        precondition(decision() == .auto)
        precondition(!Policy.isDismiss("Close account") && !Policy.isDismiss("Next"))
        precondition(Policy.isDismiss(" Skip  Tour ") && Policy.isDismiss("关闭浮窗"))
        print("macOS policy: 17 positive and 17 protection/decision checks passed")
    }
}
