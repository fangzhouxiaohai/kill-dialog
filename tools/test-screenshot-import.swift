import Cocoa

@main
enum ScreenshotImportTest {
    static func main() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        let menu = ScreenshotImport.applicationMenu([
            ("Editor", "example.editor.beta"), ("Other", "example.other"),
            ("Editor", "example.editor"), ("Editor", "example.editor")
        ])
        let picker = NSPopUpButton(frame: .zero)
        picker.menu = menu
        precondition(menu.items.count == 3 && Set(menu.items.map(\.title)).count == 3)
        for (index, id) in ["example.editor", "example.editor.beta", "example.other"].enumerated() {
            picker.selectItem(at: index)
            precondition(picker.selectedItem?.representedObject as? String == id)
        }

        let copy = ["Introducing the collection editor", "Arrange your favorite items in groups",
                    "Choose a layout for your workspace"]
        let image = NSImage(size: NSSize(width: 960, height: 240))
        image.lockFocus()
        NSColor.white.setFill()
        NSBezierPath(rect: NSRect(origin: .zero, size: image.size)).fill()
        for (i, line) in copy.enumerated() {
            (line as NSString).draw(at: NSPoint(x: 26, y: 170 - i * 53), withAttributes: [
                .font: NSFont.systemFont(ofSize: 32), .foregroundColor: NSColor.black
            ])
        }
        image.unlockFocus()
        let input = directory.appendingPathComponent("popup.png")
        let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
        try bitmap.representation(using: .png, properties: [:])!.write(to: input)
        let lines = try ScreenshotImport.read(input)
        let fullText = copy.joined(separator: " ")
        precondition(ScreenshotText.matches(lines, text: fullText))
        let bundle = "example.editor.beta"
        let registered = ScreenshotImport.rule(lines: lines, bundle: bundle)!
        precondition(ScreenshotImport.rule(lines: [], bundle: bundle) == nil)
        precondition(ScreenshotImport.rule(lines: lines, bundle: "") == nil)
        let file = directory.appendingPathComponent("rules.json")
        try JSONEncoder().encode([registered]).write(to: file, options: .atomic)
        let rule = try JSONDecoder().decode([Rule].self, from: Data(contentsOf: file))[0]

        let dialog = WindowMeta(title: copy[0], role: "AXDialog", hasCloseButton: true)
        let candidate = Candidate(id: "regression", ts: 0, ageMs: 0, pid: 1, appName: "Editor",
                                  bundleId: bundle, window: dialog, text: fullText)
        precondition(rule.matches(candidate))
        var changed = candidate
        changed.bundleId = "example.editor"
        precondition(!rule.matches(changed))
        changed = candidate
        changed.window.role = "AXWindow"
        precondition(!rule.matches(changed))
        changed = candidate
        changed.window.hasCloseButton = false
        precondition(!rule.matches(changed))
        changed = candidate
        changed.text = "These items belong to another collection"
        precondition(!rule.matches(changed))
        print("PASS imported PNG with Vision, persisted rule, matched the dialog and rejected four mismatches")
        print("PASS duplicate app names retained distinct identifiers and duplicate processes were removed")

        if let path = CommandLine.arguments.dropFirst().first {
            let ikea = try ScreenshotImport.read(URL(fileURLWithPath: path))
            let body = """
            IKEA US and our digital partners use cookies, pixels and similar technologies on this site. Some are strictly necessary to run the site and others are used for measuring site usage, enabling personalization, and for advertising, marketing, and social media. By selecting “Accept,” you agree to the use of optional cookies, pixels and similar technologies for these purposes. View our Privacy Policy, California Notice at Collection, and Cookie Policy for more information. Accept Your privacy choices
            """
            let imageRule = ScreenshotImport.rule(lines: ikea, bundle: "com.google.Chrome")!
            var banner = candidate
            banner.window.role = "AXWebOverlay"
            banner.window.layer = 1
            banner.window.title = "Privacy notice"
            banner.text = body
            banner.bundleId = "com.google.Chrome"
            precondition(imageRule.matches(banner), "IKEA banner did not match imported image")
            banner.text = "Cookies on this site. Accept. Your privacy choices."
            precondition(!imageRule.matches(banner))
            print("PASS imported supplied IKEA screenshot, matched its banner and rejected unrelated cookie copy")
        }
    }
}
