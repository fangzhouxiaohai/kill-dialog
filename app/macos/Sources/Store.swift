import Foundation

/// 本地存储：~/Library/Application Support/KillDialog/
/// 全部离线，不上传任何内容（见 01 号文档 §9.4）
final class Store {
    static let shared = Store()

    private let dir: URL
    private let configURL: URL
    private let rulesURL: URL
    private let logsURL: URL
    private let queue = DispatchQueue(label: "dev.killdialog.store")

    private var currentConfig = Config()
    private var currentRules: [Rule] = []
    private var currentLogs: [LogEntry] = []

    var config: Config { queue.sync { currentConfig } }
    var rules: [Rule] { queue.sync { currentRules } }
    var logs: [LogEntry] { queue.sync { currentLogs } }

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        dir = base.appendingPathComponent("KillDialog", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        configURL = dir.appendingPathComponent("config.json")
        rulesURL = dir.appendingPathComponent("rules.json")
        logsURL = dir.appendingPathComponent("logs.jsonl")
        load()
    }

    var dataDir: URL { dir }

    // MARK: 读取

    private func load() {
        let dec = JSONDecoder()
        if let d = try? Data(contentsOf: configURL),
           let c = try? dec.decode(Config.self, from: d) { currentConfig = c }
        if let d = try? Data(contentsOf: rulesURL),
           let r = try? dec.decode([Rule].self, from: d) { currentRules = r }
        if let s = try? String(contentsOf: logsURL, encoding: .utf8) {
            currentLogs = s.split(separator: "\n").suffix(2000).compactMap {
                guard let d = $0.data(using: .utf8) else { return nil }
                return try? dec.decode(LogEntry.self, from: d)
            }
        }
    }

    // MARK: 写入

    func saveConfig(_ config: Config) {
        queue.sync {
            currentConfig = config
            try? JSONEncoder().encode(config).write(to: configURL, options: .atomic)
        }
    }

    private func saveRules() {
        try? JSONEncoder().encode(currentRules).write(to: rulesURL, options: .atomic)
    }

    func appendLog(_ entry: LogEntry) {
        queue.async {
            self.currentLogs.append(entry)
            if self.currentLogs.count > 2000 {
                self.currentLogs.removeFirst(self.currentLogs.count - 2000)
            }
            guard var line = try? JSONEncoder().encode(entry) else { return }
            line.append(10)
            if let handle = try? FileHandle(forWritingTo: self.logsURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: line)
            } else {
                try? line.write(to: self.logsURL)
            }
        }
    }

    @discardableResult
    func addRule(_ rule: Rule) -> Rule {
        queue.sync {
            var saved = rule
            if let index = currentRules.firstIndex(where: { other in
                other.id == rule.id || (rule.source == other.source && rule.bundleId == other.bundleId &&
                    rule.anchor == other.anchor &&
                    ((rule.capture != nil && rule.capture == other.capture) ||
                     (rule.screenshotText != nil && rule.screenshotText == other.screenshotText)))
            }) {
                saved.id = currentRules[index].id
                saved.createdAt = currentRules[index].createdAt
                saved.hits = currentRules[index].hits
                currentRules[index] = saved
            } else {
                currentRules.append(saved)
            }
            saveRules()
            return saved
        }
    }

    func removeRule(_ id: String) {
        queue.sync {
            currentRules.removeAll { $0.id == id }
            saveRules()
        }
    }

    func toggleRule(_ id: String, enabled: Bool) {
        queue.sync {
            guard let index = currentRules.firstIndex(where: { $0.id == id }) else { return }
            currentRules[index].enabled = enabled
            saveRules()
        }
    }

    func bumpHit(_ id: String) {
        queue.sync {
            guard let index = currentRules.firstIndex(where: { $0.id == id }) else { return }
            currentRules[index].hits += 1
            saveRules()
        }
    }

    func clearAll() {
        queue.sync {
            currentConfig = Config()
            currentRules = []
            currentLogs = []
            try? JSONEncoder().encode(currentConfig).write(to: configURL, options: .atomic)
            saveRules()
            try? FileManager.default.removeItem(at: logsURL)
        }
    }

    // MARK: 统计

    func stats() -> [String: Any] {
        let logs = self.logs
        let rules = self.rules
        let now = Date()
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: now).timeIntervalSince1970
        let weekStart = todayStart - 6 * 86400
        func closed(_ since: Double) -> Int {
            logs.filter { $0.acted && $0.ok && $0.ts >= since }.count
        }
        var perDay: [Int] = Array(repeating: 0, count: 7)
        for l in logs where l.acted && l.ok {
            let d = cal.startOfDay(for: Date(timeIntervalSince1970: l.ts)).timeIntervalSince1970
            let idx = Int((d - weekStart) / 86400)
            if idx >= 0 && idx < 7 { perDay[idx] += 1 }
        }
        var byCat: [String: Int] = [:]
        for l in logs where l.acted && l.ok { byCat[l.category, default: 0] += 1 }
        let shadowable = logs.filter { $0.verdict == Verdict.auto.rawValue && !$0.acted && $0.ts >= todayStart }.count
        let blocked = logs.filter { $0.verdict == Verdict.neverTouch.rawValue }.count
        return [
            "today": closed(todayStart),
            "week": closed(weekStart),
            "rules": rules.count,
            "rulesOn": rules.filter { $0.enabled }.count,
            "blocked": blocked,
            "shadowable": shadowable,
            "perDay": perDay,
            "byCat": byCat,
            "avgLatency": avgLatency(logs),
            "suggestCount": logs.filter { $0.verdict == Verdict.suggest.rawValue }.count
        ]
    }

    private func avgLatency(_ logs: [LogEntry]) -> Int {
        let xs = logs.filter { $0.acted && $0.ok && $0.latencyMs > 0 }.suffix(50).map { $0.latencyMs }
        guard !xs.isEmpty else { return 0 }
        return xs.reduce(0, +) / xs.count
    }

    func recent(_ n: Int = 30) -> [LogEntry] { Array(logs.suffix(n).reversed()) }

    func suggestions(_ n: Int = 12) -> [LogEntry] {
        logs.filter { $0.verdict == Verdict.suggest.rawValue }.suffix(n).reversed().map { $0 }
    }
}
