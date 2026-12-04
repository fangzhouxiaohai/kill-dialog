import Cocoa
import WebKit

// 用法: swift render.swift <in.html> <out.png> [w] [h] [jsClass]
// 例:   swift render.swift board.html out.png 1424 950 only-main
let args = CommandLine.arguments
guard args.count >= 3 else { print("usage: render <in.html> <out.png> [w] [h] [bodyClass]"); exit(64) }
let inPath = args[1]
let outPath = args[2]
let width = CGFloat(Double(args.count > 3 ? args[3] : "1600") ?? 1600)
let height = CGFloat(Double(args.count > 4 ? args[4] : "1100") ?? 1100)
let bodyClass = args.count > 5 ? args[5] : ""

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

final class Delegate: NSObject, WKNavigationDelegate {
    let out: String
    let bodyClass: String
    init(out: String, bodyClass: String) { self.out = out; self.bodyClass = bodyClass }

    func snapshot(_ webView: WKWebView) {
        let cfg = WKSnapshotConfiguration()
        cfg.rect = CGRect(x: 0, y: 0, width: webView.bounds.width, height: webView.bounds.height)
        webView.takeSnapshot(with: cfg) { image, error in
            if let error = error { print("snapshot error: \(error)"); exit(2) }
            guard let image = image,
                  let tiff = image.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else {
                print("snapshot failed"); exit(2)
            }
            do { try png.write(to: URL(fileURLWithPath: self.out)); print("wrote \(self.out)"); exit(0) }
            catch { print("write failed: \(error)"); exit(3) }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let go = { [weak self] in
            guard let self = self else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { self.snapshot(webView) }
        }
        if bodyClass.isEmpty { go(); return }
        webView.evaluateJavaScript("document.body.classList.add('\(bodyClass)'); 1") { _, err in
            if let err = err { print("js error: \(err)") }
            go()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        print("load failed: \(error)"); exit(4)
    }
}

let config = WKWebViewConfiguration()
let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: width, height: height), configuration: config)
webView.underPageBackgroundColor = NSColor(red: 0.09, green: 0.10, blue: 0.11, alpha: 1)

let window = NSWindow(
    contentRect: CGRect(x: 0, y: 0, width: width, height: height),
    styleMask: [.borderless],
    backing: .buffered,
    defer: false
)
window.contentView = webView
window.setFrameOrigin(NSPoint(x: -20000, y: -20000))   // 屏幕外渲染，不干扰用户
window.orderFront(nil)

let fileURL = URL(fileURLWithPath: inPath)
let delegate = Delegate(out: outPath, bodyClass: bodyClass)
webView.navigationDelegate = delegate
webView.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())

DispatchQueue.main.asyncAfter(deadline: .now() + 25) { print("timeout"); exit(5) }
app.run()
