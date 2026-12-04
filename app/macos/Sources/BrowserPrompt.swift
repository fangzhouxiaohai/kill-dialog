import Cocoa
import ApplicationServices

/// Chromium's own secondary windows and ARIA dialog equivalents in its native UI.
enum BrowserPrompt {
    static let bundles: Set<String> = [
        "com.google.chrome", "com.google.chrome.canary", "com.google.chrome.beta", "com.google.chrome.dev",
        "com.google.chrome.for.testing", "org.chromium.chromium", "com.microsoft.edgemac",
        "com.microsoft.edgemac.beta", "com.microsoft.edgemac.dev", "com.brave.browser", "com.vivaldi.vivaldi",
        "com.operasoftware.opera"
    ]
    static func supports(_ bundle: String) -> Bool { bundles.contains(bundle.lowercased()) }

    struct Target {
        let root: AXUIElement
        let button: AXUIElement
        let category: Category
        let pid: pid_t
    }

    private static func key(_ s: String) -> String {
        s.lowercased().filter { $0.isLetter || $0.isNumber }
    }
    private static let closeNames: Set<String> = [
        "close", "closebubble", "closedialog", "dismiss", "notnow", "关闭", "关闭对话框", "关闭气泡", "暂不", "暂时不用", "以后再说",
        "關閉", "關閉對話框", "略過", "稍後再說"
    ]
    private static let languageNames: Set<String> = {
        var names = Set(["中文简体", "中文繁体", "简体中文", "繁體中文", "english", "中文", "检测语言", "detectedlanguage"])
        for locale in [Locale.current, Locale(identifier: "en"), Locale(identifier: "zh-Hans"), Locale(identifier: "zh-Hant")] {
            for code in Locale.LanguageCode.isoLanguageCodes {
                if let name = locale.localizedString(forLanguageCode: code.identifier) { names.insert(key(name)) }
            }
        }
        return names
    }()

    struct Evidence {
        var translate = false, translateOption = false, languagePicker = false, optionMenu = false
        var password = false, save = false, passwordField = false, passwordIndicator = false
        var defaultOffer = false, makeDefault = false, blocked = false
        var languages = Set<String>()
        mutating func observe(role: String, label: String) {
            let s = BrowserPrompt.key(label)
            guard !s.isEmpty else { return }
            let control = ["AXButton", "AXRadioButton", "AXTab", "AXPopUpButton", "AXMenuButton", "AXMenuItem", "AXCheckBox"].contains(role)
            if control && BrowserPrompt.languageNames.contains(s) { languages.insert(s) }
            if ["translateoptions", "translationoptions", "翻译选项", "翻譯選項"].contains(s) ||
               s.hasPrefix("alwaystranslate") || s.hasPrefix("总是翻译") || s.hasPrefix("一律翻譯") { translateOption = true }
            if ["moreoptions", "options", "更多选项", "更多選項", "更多", "more", "其他选项", "其他選項"].contains(s) { optionMenu = true }
            if ["choosetargetlanguage", "chooselanguage", "choosesourcelanguage", "chooseanotherlanguage",
                "选择其他语言", "选择目标语言", "选择源语言", "选择语言", "手动选择语言", "選擇其他語言", "選擇目標語言"].contains(s) { languagePicker = true }
            if ["translatethispage", "translatepage", "googletranslate", "translated", "couldnttranslatethispage",
                "翻译此网页", "是否翻译此页面", "要翻译此页吗", "要翻译此网页吗", "翻译此页", "已翻译", "google翻译", "google翻譯", "翻譯這個網頁"].contains(s) { translate = true }

            if ["savepassword", "updatepassword", "saveaccount", "savepasswordtochrome", "updateyourpassword",
                "保存密码", "更新密码", "保存账号", "保存帐号", "保存账号密码", "是否保存密码", "是否更新密码",
                "要保存密码吗", "要更新密码吗", "储存密码", "儲存密碼", "更新密碼", "要儲存密碼嗎"].contains(s) ||
                s.hasPrefix("savepasswordfor") || s.hasPrefix("updatepasswordfor") { password = true }
            if control && ["save", "update", "保存", "更新", "儲存"].contains(s) { save = true }
            if ["password", "showpassword", "hidepassword", "googlepasswordmanager", "密码", "显示密码", "隐藏密码", "密碼", "顯示密碼"].contains(s) { passwordIndicator = true }

            if ["makedefault", "setasdefault", "setasdefaultbrowser", "设为默认浏览器", "设为默认", "設為預設瀏覽器"].contains(s) && control { makeDefault = true }
            if s.contains("defaultbrowser") || s.contains("默认浏览器") || s.contains("預設瀏覽器") { defaultOffer = true }
            if ["allow", "block", "允许", "阻止", "驗證", "verifyidentity", "checkout", "结账", "去支付", "placeorder", "下单", "确认付款"].contains(s) { blocked = true }
        }
        var category: Category? {
            guard !blocked else { return nil }
            if password && save && (passwordField || passwordIndicator) { return .browserSavePassword }
            if (translateOption && (translate || languagePicker || languages.count >= 1)) ||
                (translate && (languagePicker || languages.count >= 1)) ||
                (languagePicker && (optionMenu || !languages.isEmpty)) ||
                (languages.count >= 2 && optionMenu) { return .browserTranslation }
            if defaultOffer && makeDefault { return .browserPromotion }
            return nil
        }
    }

    static func roots(in windows: [AXUIElement]) -> [Target] {
        var found: [Target] = []
        var seenButtons = Set<AXUIElement>()
        var visited = Set<AXUIElement>()
        let leaves: Set<String> = ["AXWebArea", "AXDocument", "AXTextField", "AXTextArea", "AXSecureTextField", "AXComboBox",
            "AXStaticText", "AXImage", "AXLink", "AXMenuBar", "AXMenu", "AXList", "AXTable", "AXRadioButton", "AXCheckBox",
            "AXToolbar", "AXTabGroup", "AXScrollArea"]
        func walk(_ node: AXUIElement, depth: Int) {
            guard depth < 10, visited.count < 280, visited.insert(node).inserted else { return }
            let role = AX.string(node, kAXRoleAttribute)
            guard !leaves.contains(role), !role.isEmpty else { return }
            let subrole = AX.string(node, kAXSubroleAttribute)
            let nativeDialog = ["AXDialog", "AXSheet", "AXPopover"].contains(role) ||
                ["AXDialog", "AXApplicationDialog", "AXApplicationAlertDialog", "AXFloatingWindow", "AXPopover"].contains(subrole)
            let size = role == "AXWindow" ? AX.size(node, kAXSizeAttribute) : nil
            let compact = size.map { $0.width >= 120 && $0.width <= 760 && $0.height >= 36 && $0.height <= 620 } ?? false
            if (nativeDialog || compact), let prompt = inspect(node) {
                if seenButtons.insert(prompt.button).inserted { found.append(prompt) }
                return
            }
            if role == "AXButton" && !AX.bool(node, "AXExpanded") { return }
            for child in AX.children(node) { walk(child, depth: depth + 1) }
        }
        for window in windows { walk(window, depth: 0) }
        return found
    }

    private static func inspect(_ root: AXUIElement) -> Target? {
        guard AX.string(root, kAXSubroleAttribute) != "AXSystemDialog",
              !AX.bool(root, kAXHiddenAttribute), !AX.bool(root, kAXMinimizedAttribute) else { return nil }
        var facts = Evidence()
        var button: AXUIElement?
        var buttonRank = 0
        var visited = Set<AXUIElement>()
        func collect(_ node: AXUIElement, depth: Int) {
            guard depth < 13, visited.count < 140 else { facts.blocked = true; return }
            guard visited.insert(node).inserted else { return }
            let role = AX.string(node, kAXRoleAttribute)
            if ["AXWebArea", "AXDocument", "AXToolbar"].contains(role) { facts.blocked = true; return }
            if depth > 0 && ["AXWindow", "AXSheet", "AXDialog", "AXPopover"].contains(role) { return }
            if ["AXTextArea", "AXTextField", "AXSecureTextField", "AXComboBox"].contains(role) {
                if role == "AXSecureTextField" || AX.string(node, kAXSubroleAttribute) == "AXSecureTextField" { facts.passwordField = true }
                return
            }
            if AX.bool(node, kAXHiddenAttribute) { return }
            let labels = [AX.string(node, kAXTitleAttribute), AX.string(node, kAXDescriptionAttribute),
                          AX.string(node, kAXHelpAttribute)]
            for label in labels { facts.observe(role: role, label: label) }
            if role == "AXButton", let name = labels.map(key).first(where: closeNames.contains) {
                let rank = ["close", "关闭", "關閉", "closedialog", "closebubble"].contains(name) ? 2 : 1
                if rank > buttonRank, AX.bool(node, kAXEnabledAttribute), AX.canPress(node) {
                    button = node; buttonRank = rank
                }
            }
            for child in AX.children(node) { collect(child, depth: depth + 1) }
        }
        collect(root, depth: 0)
        guard let category = facts.category, let button else { return nil }
        return Target(root: root, button: button, category: category, pid: AX.pidOf(root))
    }

    static func permits(_ category: Category, bundle: String, config: Config) -> Bool {
        supports(bundle) && config.mode == "auto" && !config.isPaused && config.appEnabled[bundle] != false && config.categoryOn(category)
    }

    static func close(_ target: Target) -> Actuator.Result {
        let start = Date()
        guard let fresh = inspect(target.root), fresh.category == target.category, CFEqual(fresh.button, target.button),
              AX.pidOf(target.button) == target.pid else { return Actuator.result(false, "原气泡已变化", start) }
        var listedParent: AXUIElement?
        if let raw = AX.attr(target.root, kAXParentAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID() {
            let parent = raw as! AXUIElement
            if AX.children(parent).contains(where: { CFEqual($0, target.root) }) { listedParent = parent }
        }
        let status = AXUIElementPerformAction(target.button, kAXPressAction as CFString)
        return Actuator.confirmClose(status, started: start) {
            if Actuator.disappeared(target.root) || Actuator.disappeared(target.button) { return true }
            if let parent = listedParent, let siblings = AX.attr(parent, kAXChildrenAttribute) as? [AXUIElement] {
                return !siblings.contains(where: { CFEqual($0, target.root) })
            }
            return false
        }
    }
}
