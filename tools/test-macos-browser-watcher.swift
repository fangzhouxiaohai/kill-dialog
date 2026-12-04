import Cocoa

@main
enum BrowserWatcherTest {
    static func main() {
        _ = NSApplication.shared
        let args = CommandLine.arguments
        guard args.count == 3, let pid = Int32(args[1]), let category = Category(rawValue: args[2]),
              let tmp = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.path
                == URL(fileURLWithPath: tmp).appendingPathComponent("Library/Application Support").path else {
            fatalError("Pass a dedicated Chrome for Testing pid and category, with an isolated CFFIXED_USER_HOME")
        }
        guard let browser = NSRunningApplication(processIdentifier: pid),
              let bundle = browser.bundleIdentifier, bundle == "com.google.chrome.for.testing" else {
            fatalError("Expected Chrome for Testing")
        }
        func wait(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        let title = "English language detection fixture"
        guard let fixture = AX.windows(of: pid).first(where: { AX.string($0, kAXTitleAttribute).contains(title) }) else {
            fatalError("The controlled fixture browser window is required")
        }
        func visible() -> Bool { BrowserPrompt.roots(in: [fixture]).contains { $0.category == category } }
        precondition(visible(), "Expected a visible Chrome native offer")
        var cfg = Config()
        cfg.mode = "auto"
        cfg.pauseInFullscreen = false
        for kind in Category.allCases { cfg.categories[kind.rawValue] = false }
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier, id != bundle { cfg.appEnabled[id] = false }
        }
        Store.shared.saveConfig(cfg)
        Watcher.shared.start()
        defer { Watcher.shared.stop() }
        wait(3)
        precondition(visible() && Store.shared.logs.allSatisfy { !$0.acted }, "Disabled popup changed")
        cfg.categories[category.rawValue] = true
        Store.shared.saveConfig(cfg)
        let until = Date().addingTimeInterval(30)
        var success: LogEntry?
        while Date() < until {
            wait(0.3)
            success = Store.shared.logs.first { $0.bundleId == bundle && $0.category == category.zh && $0.acted && $0.ok }
            if success != nil { break }
        }
        precondition(success != nil && !visible(), "Watcher did not close the newly enabled browser category")
        let acted = Store.shared.logs.filter(\.acted)
        precondition(acted.allSatisfy { $0.category == category.zh && $0.ok && $0.text.isEmpty })
        precondition(AX.string(fixture, kAXTitleAttribute).contains(title))
        print("PASS production Watcher: retained Chrome native offer for 3 seconds with switch OFF; closed it after ON")
        print("PASS category=\(category.rawValue) originalWindow=\(title) verifiedActions=\(acted.count) bodyLogged=false")
    }
}
