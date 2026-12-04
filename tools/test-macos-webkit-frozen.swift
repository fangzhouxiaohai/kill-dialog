import AppKit
import WebKit

/// Runs the installed Safari extension's actual manifest scripts in WebKit. The
/// host supplies storage and runtime messaging; this is not a Safari permission test.
@main
@MainActor
final class FrozenWebKitTest: NSObject, WKScriptMessageHandler {
    let world = WKContentWorld.world(name: "KillDialogFrozenTest")
    var frames: [WKFrameInfo] = []
    var messages: [String] = []
    var mode = "shadow"
    var browser: WKWebView!
    var webWindow: NSWindow!

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let kind = message.body as? String else { return }
        if kind == "ready" {
            frames.append(message.frameInfo)
            if mode != "shadow" {
                let setting = mode, frame = message.frameInfo
                Task { try? await change(setting, in: frame) }
            }
        } else { messages.append(kind) }
    }

    func change(_ setting: String, in frame: WKFrameInfo) async throws {
        _ = try await browser.callAsyncJavaScript("""
            if(globalThis.__kdAudit){__kdAudit.mode=setting;for(const cb of __kdAudit.callbacks)cb({mode:{newValue:setting}},'local');}
            """, arguments: ["setting": setting], in: frame, contentWorld: world)
    }

    func setMode(_ setting: String) async {
        mode = setting
        for frame in frames { try? await change(setting, in: frame) }
    }

    func snapshot(_ site: String) async throws -> [String: Any] {
        let value = try await browser.callAsyncJavaScript("""
            const visible=n=>!!n && n.getClientRects().length>0 && getComputedStyle(n).visibility!=='hidden';
            const nodes = [...document.querySelectorAll('button,a,[role=button]')].filter(visible);
            const clean=s=>(s || '').trim().replace(/\\s+/g,' ');
            const match=n=>/^(?:不使用\\s*(?:google\\s*)?chrome|don.t use (?:google )?chrome|continue without chrome|no thanks)$/i.test(clean(n.textContent));
            const download=n=>/^(?:下载\\s*(?:google\\s*)?chrome|download (?:google )?chrome|get (?:google )?chrome)$/i.test(clean(n.textContent));
            let target;
            if(site==='ikea')target=document.querySelector('#onetrust-banner-sdk');
            if(site==='guardian')target=[...document.querySelectorAll('iframe[src]')].find(n=>visible(n) && n.src.includes('sourcepoint.theguardian.com') && /message/i.test(n.id));
            if(site==='google' && nodes.some(download))target=nodes.find(match);
            const box=target?.getBoundingClientRect();
            const scroller=document.scrollingElement;
            return {site:location.hostname,title:document.title,visibility:document.visibilityState,ready:!!document.body && document.body.innerText.length>80,
               targetVisible:visible(target), width:box?Math.round(box.width):0, height:box?Math.round(box.height):0,
               contentAccessible:!!document.querySelector('main,[role=main],input[name=q],textarea[name=q],article'),
               scrollReady:!!scroller && !['hidden','clip'].includes(getComputedStyle(scroller).overflowY)};
            """, arguments: ["site": site], in: nil, contentWorld: .page)
        return value as? [String: Any] ?? [:]
    }

    func execute() async throws {
        let resources = URL(fileURLWithPath: "/Applications/KillDialog.app/Contents/PlugIns/KillDialogWeb Extension.appex/Contents/Resources")
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: resources.appendingPathComponent("manifest.json"))) as! [String: Any]
        let content = (manifest["content_scripts"] as! [[String: Any]])[0], files = content["js"] as! [String]
        let scripts = try files.map { try String(contentsOf: resources.appendingPathComponent($0), encoding: .utf8) }
        let runtime = """
            const notify=kind=>webkit.messageHandlers.audit.postMessage(kind);
            globalThis.__kdAudit={mode:'shadow',callbacks:[]};
            globalThis.chrome={storage:{local:{get:async()=>({mode:__kdAudit.mode}),set:async()=>{}},
              onChanged:{addListener:cb=>__kdAudit.callbacks.push(cb)}},
              runtime:{sendMessage:async obj=>notify(obj.kind),onMessage:{addListener:()=>{}}}};
            addEventListener('error',e=>{if(e.filename.includes('user-script'))notify('scriptError')});
            addEventListener('click',e=>{if(e.target?.closest?.('#onetrust-banner-sdk button')||
               (location.hostname==='sourcepoint.theguardian.com' && e.target?.closest?.('button')))notify('consentClick')},true);
            notify('ready');
            """
        print("Frozen Safari extension", manifest["version"]!, "scripts", files.joined(separator: ","))
        for (name, address) in [("ikea","https://www.ikea.com/us/en/"),("guardian","https://www.theguardian.com/international"),("google","https://www.google.com/?hl=zh-CN")] {
            frames = []; messages = []; mode = "shadow"
            let cfg = WKWebViewConfiguration()
            cfg.websiteDataStore = .nonPersistent()
            cfg.userContentController.add(self, contentWorld: world, name: "audit")
            cfg.userContentController.addUserScript(WKUserScript(source: ([runtime] + scripts).joined(separator: "\n"), injectionTime: .atDocumentStart,
                                                                 forMainFrameOnly: !(content["all_frames"] as? Bool ?? false), in: world))
            browser = WKWebView(frame: CGRect(x: 0, y: 0, width: 1240, height: 790), configuration: cfg)
            webWindow = NSWindow(contentRect: browser.frame, styleMask: [.titled], backing: .buffered, defer: false)
            webWindow.isReleasedWhenClosed = false; webWindow.contentView = browser; webWindow.orderBack(nil)
            browser.load(URLRequest(url: URL(string: address)!))
            var before = [String: Any]()
            for _ in 0..<(name == "ikea" ? 70 : 42) {
                try await Task.sleep(nanoseconds: 250_000_000)
                if let state = try? await snapshot(name) { before = state }
                if before["targetVisible"] as? Bool == true { break }
            }
            await setMode("auto")
            try await Task.sleep(nanoseconds: 3_500_000_000)
            let after = (try? await snapshot(name)) ?? [:]
            let actions = messages
            await setMode("off")
            try await Task.sleep(nanoseconds: 400_000_000)
            let off = (try? await snapshot(name)) ?? [:]
            let record: [String: Any] = ["sample": name, "before": before, "after": after,
                "restoredWhenOff": off["targetVisible"] ?? false,
                "events": actions, "consentClicks": actions.filter { $0 == "consentClick" }.count]
            let bytes = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
            print(String(decoding: bytes, as: UTF8.self)); fflush(stdout)
            browser.stopLoading(); cfg.userContentController.removeScriptMessageHandler(forName: "audit", contentWorld: world)
            webWindow.close(); browser = nil; webWindow = nil
        }
    }
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let test = FrozenWebKitTest()
        Task {
            do { try await test.execute(); exit(0) }
            catch { print("FAIL",error); exit(1) }
        }
        app.run()
    }
}
