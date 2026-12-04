import Foundation

enum ScreenshotText {
    private static func normalize(_ value: String) -> String {
        let folded = value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                   locale: Locale(identifier: "en_US_POSIX"))
        return String(folded.filter { $0.isLetter || $0.isNumber })
    }

    static func anchors(_ lines: [String]) -> [String] {
        var used = Set<String>()
        return lines.filter { line in
            let key = normalize(line)
            return key.count >= 5 && !Policy.isDismiss(line) && used.insert(key).inserted
        }.prefix(12).map { String($0.prefix(90)) }
    }

    static func matches(_ lines: [String], text: String) -> Bool {
        let keys = Set(anchors(lines).map(normalize))
        let haystack = normalize(text)
        let hits = keys.filter(haystack.contains)
        if keys.count == 1 { return hits.first.map { $0.count >= 14 } ?? false }
        return hits.count >= 2 && hits.count * 2 >= keys.count &&
            hits.reduce(0, { $0 + $1.count }) >= 14
    }
}
