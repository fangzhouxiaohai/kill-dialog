import Foundation

enum Policy {
    private struct Rules: Decodable {
        var categories: [String: String]
        var protectedText: String
        var dismissLabels: Set<String>
        var privacyActions: [String]?
    }

    private static let rules: Rules? = {
        let url = Bundle.main.url(forResource: "policy", withExtension: "json")
            ?? URL(fileURLWithPath: "app/shared/policy.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Rules.self, from: data)
    }()

    private static let categories: [(Category, NSRegularExpression)] = {
        let specific: [Category] = [.cookieConsent, .newsletterSignup, .regionSuggestion, .accountInvitation]
        let order = specific + Category.allCases.filter { !specific.contains($0) }
        return order.compactMap { category in
            guard let pattern = rules?.categories[category.rawValue],
                  let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
            return (category, regex)
        }
    }()

    private static let protection = rules.flatMap {
        try? NSRegularExpression(pattern: $0.protectedText, options: .caseInsensitive)
    }

    static func classify(_ text: String) -> (Category, [String])? {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        for (category, regex) in categories {
            let hits = regex.matches(in: text, range: range).compactMap { hit in
                Range(hit.range, in: text).map { String(text[$0]) }
            }
            if !hits.isEmpty { return (category, hits) }
        }
        return nil
    }

    static func isProtected(_ text: String) -> Bool {
        guard let protection else { return true }
        return protection.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)) != nil
    }

    private static let privacyActions = Set((rules?.privacyActions ?? []).map { $0.lowercased() })

    static func isPrivacyAction(_ text: String) -> Bool {
        let name = text.split(separator: ",", maxSplits: 1).first.map(String.init) ?? text
        return privacyActions.contains(name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func isDismiss(_ label: String) -> Bool {
        rules?.dismissLabels.contains(label.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")) ?? false
    }
}
