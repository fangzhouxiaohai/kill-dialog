import Cocoa
import ApplicationServices

let args = CommandLine.arguments
let target = args.count > 1 ? args[1] : "Safari"
let app = NSWorkspace.shared.runningApplications.first { ($0.localizedName ?? "").localizedCaseInsensitiveContains(target) }
guard let app else { print("APP_NOT_FOUND", target); exit(2) }
let pid = app.processIdentifier
let axApp = AXUIElementCreateApplication(pid)
func str(_ e: AXUIElement, _ k: String) -> String {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success else { return "" }
    return (v as? String) ?? ""
}
func arr(_ e: AXUIElement, _ k: String) -> [AXUIElement] {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success else { return [] }
    return (v as? [AXUIElement]) ?? []
}
func rect(_ e: AXUIElement) -> String {
    var r: CFTypeRef?
    guard AXUIElementCopyAttributeValue(e, "AXFrame" as CFString, &r) == .success,
          let v = r, CFGetTypeID(v) == AXValueGetTypeID() else { return "" }
    var x = CGRect.zero
    guard AXValueGetValue(v as! AXValue, .cgRect, &x) else { return "" }
    return String(format: "[%.0f,%.0f %.0fx%.0f]", x.origin.x, x.origin.y, x.width, x.height)
}
var count = 0
func walk(_ e: AXUIElement, _ depth: Int) {
    guard count < 2500, depth < 18 else { return }
    count += 1
    let role = str(e, "AXRole"), sub = str(e, "AXSubrole")
    let title = str(e, "AXTitle"), value = str(e, "AXValue"), desc = str(e, "AXDescription")
    let line = String(repeating: " ", count: depth*2) + "\(role)/\(sub) \(rect(e)) T=\(title.prefix(100)) V=\(value.prefix(100)) D=\(desc.prefix(80))"
    if !role.isEmpty || !title.isEmpty || !value.isEmpty { print(line) }
    for c in arr(e, "AXChildren") { walk(c, depth+1) }
}
print("APP", app.localizedName ?? "", app.bundleIdentifier ?? "", pid)
var wins = arr(axApp, "AXWindows")
if wins.isEmpty { print("NO_WINDOWS") }
for w in wins { walk(w, 0) }
print("COUNT", count)
