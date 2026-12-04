import Cocoa
import Vision
import UniformTypeIdentifiers

enum ScreenshotImport {
    static func read(_ url: URL) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(url: url).perform([request])
        return ScreenshotText.anchors((request.results ?? []).compactMap { $0.topCandidates(1).first?.string })
    }

    static func pick(from window: NSWindow, completion: @escaping ([String]) -> Void,
                     failure: @escaping (String) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic]
        panel.prompt = "导入截图"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let lines = try read(url)
                    DispatchQueue.main.async {
                        if ScreenshotText.matches(lines, text: lines.joined(separator: " ")) { completion(lines) }
                        else { failure("图片中文字不足，请框选或导入文字更清晰的弹窗。") }
                    }
                } catch {
                    DispatchQueue.main.async { failure("无法读取所选图片。") }
                }
            }
        }
    }

    static func applicationMenu(_ applications: [(name: String, bundle: String)]) -> NSMenu {
        let sorted = applications.filter { !$0.bundle.isEmpty }.sorted {
            ($0.name, $0.bundle) < ($1.name, $1.bundle)
        }
        var seen = Set<String>()
        let unique = sorted.filter { seen.insert($0.bundle).inserted }
        let names = Dictionary(grouping: unique, by: { $0.name })
        let menu = NSMenu()
        for app in unique {
            let title = names[app.name, default: []].count > 1 ? "\(app.name) (\(app.bundle))" : app.name
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.representedObject = app.bundle
            menu.addItem(item)
        }
        return menu
    }

    static func rule(lines: [String], bundle: String) -> Rule? {
        let anchors = ScreenshotText.anchors(lines)
        let fullText = anchors.joined(separator: " ")
        guard !bundle.isEmpty, let first = anchors.first, ScreenshotText.matches(anchors, text: fullText) else { return nil }
        return Rule(id: "image-" + UUID().uuidString, title: "截图：" + String(first.prefix(32)),
                    source: "user_capture", scope: bundle, bundleId: bundle,
                    category: Policy.classify(fullText)?.0 ?? .marketing,
                    createdAt: Date().timeIntervalSince1970, screenshotText: anchors)
    }

    static func chooseApplication(lines: [String], from window: NSWindow, completion: @escaping (Rule) -> Void) {
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> (name: String, bundle: String)? in
            guard app.activationPolicy == .regular, app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  let bundle = app.bundleIdentifier else { return nil }
            return (app.localizedName ?? bundle, bundle)
        }
        let alert = NSAlert()
        alert.messageText = "按截图文字登记弹窗"
        alert.informativeText = "选择弹窗所属应用。匹配文字：" + lines.prefix(3).joined(separator: " · ")
        let chooser = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 320, height: 28))
        chooser.menu = applicationMenu(apps)
        alert.accessoryView = chooser
        alert.addButton(withTitle: "加入名单").isEnabled = !apps.isEmpty
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "选择其他应用…")
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn, let bundle = chooser.selectedItem?.representedObject as? String,
               let selected = rule(lines: lines, bundle: bundle) {
                completion(selected)
            } else if response == .alertThirdButtonReturn {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.applicationBundle]
                panel.directoryURL = URL(fileURLWithPath: "/Applications")
                panel.beginSheetModal(for: window) { selection in
                    guard selection == .OK, let url = panel.url, let bundle = Bundle(url: url)?.bundleIdentifier,
                          let selected = rule(lines: lines, bundle: bundle) else { return }
                    completion(selected)
                }
            }
        }
    }
}
