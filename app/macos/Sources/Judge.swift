import Foundation

/// 判定引擎（实现 03 号文档的 L0–L5 五层漏斗）
final class Judge {
    static let shared = Judge()

    // MARK: L0 硬保护（写死在代码里，规则包与用户配置都无法覆盖）

    static let protectedProcessNames: Set<String> = [
        "SecurityAgent", "UserNotificationCenter", "CoreServicesUIAgent", "loginwindow",
        "consent", "LogonUI", "System Preferences", "System Settings", "SystemUIServer",
        "1Password", "Bitwarden", "KeePassXC", "LastPass", "Dashlane", "Keychain Access"
    ]

    static let protectedBundleHints: [String] = [
        "com.apple.SecurityAgent", "com.apple.UserNotificationCenter", "com.apple.CoreServicesUIAgent",
        "com.apple.loginwindow", "com.apple.ScreenSaver", "com.apple.systempreferences",
        "com.apple.notificationcenterui", "com.apple.controlcenter", "com.apple.systemuiserver",
        "com.1password", "com.bitwarden", "org.keepassxc", "com.lastpass"
    ]

    // MARK: 分类关键词（02 号文档附录 B）

    static let keywords: [Category: [String]] = [
        .marketing: ["限时", "特惠", "立减", "满减", "秒杀", "优惠券", "领取", "0元", "免费试用",
                     "新人礼", "直播间", "抽奖", "红包", "返现", "充值", "折扣", "爆款", "今日推荐",
                     "hot deal", "sale", "% off", "coupon", "claim", "free trial", "exclusive"],
        .membershipUpsell: ["开通会员", "升级", "专业版", "企业版", "试用到期", "解锁", "续费",
                            "VIP", "尊享", "付费", "超级会员", "会员",
                            "upgrade", "go pro", "premium", "subscribe", "trial ends", "unlock"],
        .appPromotion: ["下载APP", "下载 App", "打开APP", "扫码下载", "安装客户端", "手机版",
                        "App内打开", "立即体验", "download app", "open in app", "get the app"],
        .proactiveChat: ["在线咨询", "客服", "需要帮助", "为您服务", "留个电话", "立即沟通",
                         "商务合作", "需要我帮", "chat with us", "need help", "we're online"],
        .onboardingTour: ["新手引导", "教程", "引导", "步骤", "下一步", "跳过", "我知道了", "了解",
                          "开始使用", "功能介绍", "更新日志", "新功能", "第 1 步", "第1步",
                          "tutorial", "step ", "skip", "got it", "what's new", "onboarding"],
        .notificationAsk: ["允许通知", "开启推送", "订阅更新", "接收消息", "允许本网站发送通知",
                           "enable notifications", "allow notifications"],
        .surveyFeedback: ["满意度", "问卷调查", "给个评价", "好评", "打分", "反馈", "邀请评价",
                          "NPS", "survey", "rate us", "feedback", "how are we doing"],
        .cookieConsent: ["Cookie", "隐私政策", "同意", "接受全部", "管理偏好",
                         "privacy", "consent", "accept all", "manage preferences"]
    ]

    // MARK: L0 保护检查

    /// 命中返回原因（人类可读），否则 nil
    func protectionReason(_ c: Candidate) -> String? {
        if Self.protectedProcessNames.contains(c.appName) {
            return "系统/安全组件（\(c.appName)），永不处理"
        }
        for hint in Self.protectedBundleHints where c.bundleId.lowercased().hasPrefix(hint.lowercased()) {
            return "系统/安全组件（\(hint)），永不处理"
        }
        if c.window.subrole == "AXSystemDialog" { return "系统对话框" }
        if c.window.hasFocusedInput {
            return "窗口内有已聚焦的输入框，可能在等用户输入"
        }
        let hay = c.text + "\n" + c.window.title
        if Policy.isProtected(hay) {
            return "命中硬保护文案（系统/权限/支付/未保存类）"
        }
        return nil
    }

    // MARK: L4 内容分类

    /// 返回 (分类, 置信度, 命中词列表)
    func classify(_ text: String) -> (Category?, Double, [String]) {
        guard let (category, hits) = Policy.classify(text) else { return (nil, 0, []) }
        return (category, min(0.95, 0.82 + 0.05 * Double(hits.count)), hits)
    }

    // MARK: L2 + L3 结构/时序特征打分

    func isCompactCorner(_ window: WindowMeta, screenArea: Double, edge: String) -> Bool {
        screenArea > 0 && window.area / screenArea <= 0.075 && edge.hasPrefix("corner_")
    }

    func isPopupShaped(_ m: WindowMeta, screenArea: Double, edge: String) -> Bool {
        let ratio = screenArea > 0 ? m.area / screenArea : 0
        let secondary = !m.main && ratio > 0 && ratio < 0.38
            && (edge != "none" || m.subrole != "AXStandardWindow")
        let corner = isCompactCorner(m, screenArea: screenArea, edge: edge)
        // AppKit can mark an application's only window as main, including unsolicited corner panels.
        return m.isDialogLike || secondary || (corner && Policy.classify(m.title) != nil)
    }

    /// 返回 (总分, 特征明细, 说明)
    func score(_ c: Candidate, screenArea: Double) -> (Double, [String: Double], String) {
        let m = c.window
        let (_, _, hits) = classify(c.window.title + "\n" + c.text)
        let structure = isPopupShaped(m, screenArea: screenArea, edge: c.edge)
        let shape = m.isDialogLike ? 1.0 : (structure ? 0.7 : 0)
        var why: [String] = []
        if structure { why.append("浮层/对话框形态") }
        if m.hasCloseButton { why.append("有关闭控件") }
        if !hits.isEmpty { why.append("命中「\(hits.prefix(2).joined(separator: "、"))」") }
        let total: Double
        if structure && !hits.isEmpty && m.hasCloseButton {
            total = min(0.99, 0.87 + 0.05 * shape + 0.02 * Double(hits.count - 1))
        } else if structure && (!hits.isEmpty || m.hasCloseButton) {
            total = 0.60 + 0.10 * shape
        } else {
            total = 0
        }
        return (total, ["overlay": shape], why.joined(separator: " · "))
    }

    func edgeZh(_ e: String) -> String {
        switch e {
        case "left": return "左边缘"
        case "right": return "右边缘"
        case "top": return "顶部"
        case "bottom": return "底部"
        case "corner_br": return "右下角"
        case "corner_bl": return "左下角"
        case "corner_tr": return "右上角"
        case "corner_tl": return "左上角"
        case "center": return "居中"
        default: return "未知位置"
        }
    }

    // MARK: L5 决策

    func decide(_ c: inout Candidate, config: Config, screenArea: Double,
                protectedReason: String?, userTriggered: Bool, rules: [Rule]? = nil) -> Void {
        let (total, _, why) = score(c, screenArea: screenArea)
        c.score = total
        let (cat, catScore, _) = classify(c.window.title + "\n" + c.text)
        c.category = cat
        c.categoryScore = catScore
        c.reason = why

        // L0
        if let p = protectedReason {
            c.verdict = .neverTouch
            c.reason = p
            return
        }
        // L1
        if config.mode == "off" || config.isPaused { c.verdict = .outOfScope; c.reason = "已暂停"; return }
        if c.ageMs > config.maxAgeMs { c.verdict = .outOfScope; c.reason = "早于监视窗口，不处理"; return }
        if let enabled = config.appEnabled[c.bundleId], enabled == false {
            c.verdict = .outOfScope; c.reason = "该应用已在保护名单"; return
        }
        let available = rules ?? Store.shared.rules
        if c.window.hasCloseButton,
           let exact = available.first(where: { ($0.capture != nil || $0.screenshotText != nil) && $0.matches(c) }) {
            c.verdict = .auto; c.reason = "命中截取规则：\(exact.title)"
            c.ruleId = exact.id; c.score = 1
            return
        }
        if let cat, !config.categoryOn(cat) {
            c.verdict = .outOfScope; c.reason = "分类「\(cat.zh)」已关闭"; return
        }
        if userTriggered { c.verdict = .userInitiated; c.reason = "用户刚刚主动操作触发，不动"; return }
        if c.window.hasCloseButton, (c.window.isDialogLike || !c.window.main),
           let r = available.first(where: { $0.matches(c) }) {
            c.verdict = .auto; c.reason = "命中你的规则：\(r.title)"; c.ruleId = r.id; c.score = 1.0
            return
        }
        // L5
        let t = config.thresholdValue
        if total >= t { c.verdict = .auto }
        else if total >= 0.60 { c.verdict = .suggest }
        else { c.verdict = .ignore }
    }
}
