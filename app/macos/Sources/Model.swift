import Foundation

// MARK: - 用户可见的分类（与 03 号文档 §8.5 一一对应）

enum Category: String, Codable, CaseIterable {
    case marketing, appPromotion, membershipUpsell, cookieConsent
    case onboardingTour, proactiveChat, notificationAsk, surveyFeedback
    case newsletterSignup, regionSuggestion, accountInvitation, browserTranslation, browserSavePassword, browserPromotion

    var id: String { rawValue }

    var zh: String {
        switch self {
        case .marketing: return "营销广告"
        case .appPromotion: return "客户端推广"
        case .membershipUpsell: return "会员升级"
        case .cookieConsent: return "Cookie 同意"
        case .onboardingTour: return "教程引导"
        case .proactiveChat: return "客服邀约"
        case .notificationAsk: return "通知授权"
        case .surveyFeedback: return "调研评分"
        case .accountInvitation: return "登录或注册邀请"
        case .newsletterSignup: return "邮件订阅"
        case .regionSuggestion: return "网站地区或语言建议"
        case .browserTranslation: return "已弹出的浏览器翻译面板"
        case .browserSavePassword: return "已弹出的保存或更新密码提示"
        case .browserPromotion: return "设为默认浏览器推荐"
        }
    }

    var defaultOn: Bool { ![.cookieConsent, .browserTranslation, .browserSavePassword].contains(self) }
}

// MARK: - 判定结论

enum Verdict: String, Codable {
    case auto          // 自动关闭
    case suggest       // 只提示
    case ignore        // 不处理
    case neverTouch    // 硬保护
    case userInitiated // 用户主动触发
    case outOfScope    // 范围外（暂停/全屏/太旧…）
}

enum ActionKind: String, Codable { case close, addRule, never, none }

// MARK: - 候选弹窗（四路传感器的统一出口，见 01 号文档 §7.1）

struct WindowMeta: Codable {
    var title: String = ""
    var role: String = ""            // AXWindow / AXSheet / AXDialog …
    var subrole: String = ""
    var x: Double = 0, y: Double = 0, w: Double = 0, h: Double = 0
    var layer: Int = 0               // CGWindow layer，>0 视为浮层
    var focused: Bool = false
    var main: Bool = false
    var hasCloseButton: Bool = false
    var hasFocusedInput: Bool = false
    var onScreen: Bool = true
    var webOrigin: String?

    var area: Double { max(0, w * h) }
    var isDialogLike: Bool {
        role.contains("Sheet") || role.contains("Dialog") || subrole.contains("Sheet")
            || subrole.contains("Dialog") || subrole.contains("Floating") || layer > 0
    }
}

struct Candidate: Codable {
    var id: String
    var ts: Double
    var ageMs: Int
    var pid: Int32
    var appName: String
    var bundleId: String
    var window: WindowMeta
    var text: String = ""
    var edge: String = "none"        // left/right/top/bottom/corner_br/center/none
    var score: Double = 0
    var category: Category? = nil
    var categoryScore: Double = 0
    var verdict: Verdict = .ignore
    var reason: String = ""          // 人类可读的判定依据
    var ruleId: String? = nil
    var matchedText: String = ""     // 命中的关键词
    var acted: Bool = false
    var actionResult: String = ""
    var latencyMs: Int = 0
}

// MARK: - 用户规则（一键探测 / 一键截取生成）

struct CaptureIdentity: Codable, Equatable {
    var kind: String
    var origin: String?
    var role: String
    var subrole: String
    var title: String
    var text: String
    var width: Double?
    var height: Double?

    static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                      locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func evidence(_ value: String) -> String {
        let clean = normalized(value)
        guard clean.filter({ $0.isLetter }).count >= 3, !Policy.isDismiss(clean) else { return "" }
        return String(clean.prefix(72))
    }

    func matches(_ candidate: Candidate) -> Bool {
        let m = candidate.window
        guard kind == (m.role == "AXWebOverlay" ? "web" : "native"),
              origin == m.webOrigin, role == m.role, subrole == m.subrole,
              !title.isEmpty || !text.isEmpty else { return false }
        if !title.isEmpty && Self.normalized(m.title) != title { return false }
        if !text.isEmpty && !Self.normalized(candidate.text).contains(text) { return false }
        if let width, abs(m.w - width) > max(18, width * 0.20) { return false }
        if let height, abs(m.h - height) > max(18, height * 0.20) { return false }
        return true
    }
}

struct Rule: Codable {
    var id: String
    var title: String
    var source: String              // user_probe / user_capture / builtin
    var scope: String               // domain-ish: bundleId 或 process
    var bundleId: String
    var processName: String = ""
    var windowTitleContains: String = ""
    var textContains: String = ""
    var anchor: String = ""         // corner_br / right / center …
    var minW: Double = 0, minH: Double = 0
    var category: Category
    var enabled: Bool = true
    var createdAt: Double
    var hits: Int = 0
    var capture: CaptureIdentity?
    var screenshotText: [String]?

    var targetKind: String? { capture?.kind }

    func matches(_ c: Candidate) -> Bool {
        guard enabled else { return false }
        if !bundleId.isEmpty && c.bundleId != bundleId { return false }
        if !processName.isEmpty && !c.appName.localizedCaseInsensitiveContains(processName) { return false }
        if let capture, !capture.matches(c) { return false }
        if let lines = screenshotText {
            guard !bundleId.isEmpty, c.window.isDialogLike, c.window.hasCloseButton,
                  ScreenshotText.matches(lines, text: c.window.title + " " + c.text) else { return false }
        }
        // Early capture versions stored only a rectangle for visual rules. The saved
        // display title is the remaining evidence that the same target has returned.
        if source == "user_capture", capture == nil, screenshotText == nil, windowTitleContains.isEmpty, textContains.isEmpty {
            guard title.hasPrefix("截取：") else { return false }
            let expected = CaptureIdentity.evidence(String(title.dropFirst(3)))
            guard !expected.isEmpty,
                  CaptureIdentity.normalized(c.window.title + " " + c.text).contains(expected) else { return false }
        }
        if !windowTitleContains.isEmpty {
            guard c.window.title.localizedCaseInsensitiveContains(windowTitleContains) else { return false }
        }
        if !textContains.isEmpty {
            guard c.text.localizedCaseInsensitiveContains(textContains) else { return false }
        }
        if !anchor.isEmpty && c.edge != anchor { return false }
        if minW > 0 && c.window.w < minW { return false }
        if minH > 0 && c.window.h < minH { return false }
        return true
    }
}

// MARK: - 日志

struct LogEntry: Codable {
    var id: String
    var ts: Double
    var appName: String
    var bundleId: String
    var title: String
    var text: String
    var category: String
    var verdict: String
    var reason: String
    var acted: Bool
    var ok: Bool
    var latencyMs: Int
    var score: Double = 0
}

// MARK: - 配置

struct Config: Codable {
    var mode: String = "shadow"                 // off / shadow / auto
    var threshold: String = "balanced"          // conservative / balanced / aggressive
    var categories: [String: Bool] = Dictionary(
        uniqueKeysWithValues: Category.allCases.map { ($0.rawValue, $0.defaultOn) })
    var pauseUntil: Double = 0
    var paused: Bool = false
    var pauseInFullscreen: Bool = true
    var browserWebFallback: Bool?
    var appEnabled: [String: Bool] = [:]        // bundleId -> enabled
    var maxAgeMs: Int = 5000
    var userTriggerWindowMs: Int = 800

    var thresholdValue: Double {
        switch threshold {
        case "conservative": return 0.92
        case "aggressive": return 0.75
        default: return 0.85
        }
    }
    func categoryOn(_ c: Category) -> Bool { categories[c.rawValue] ?? c.defaultOn }
    var isPaused: Bool { paused && (pauseUntil == 0 || pauseUntil > Date().timeIntervalSince1970) }
}

// MARK: - 探测请求/结果（主动入口）

struct ProbeItem: Codable {
    var id: String
    var title: String
    var appName: String
    var text: String
    var category: String
    var categoryZh: String
    var score: Double
    var verdict: String
    var locked: Bool
    var lockReason: String
    var reason: String
    var x: Double = 0, y: Double = 0, w: Double = 0, h: Double = 0
}

struct ProbeResult: Codable {
    var tookMs: Int
    var partial: Bool
    var items: [ProbeItem]
}
