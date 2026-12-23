import AppKit
import WebKit
// snap 输出目录 文件:宽x高 …：离屏渲染 html，不显示窗口。
final class D: NSObject, WKNavigationDelegate { var done: (() -> Void)?; func webView(_ w: WKWebView, didFinish n: WKNavigation!) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.done?() } } }
let app = NSApplication.shared; app.setActivationPolicy(.prohibited)
let out = CommandLine.arguments[1]; var jobs = Array(CommandLine.arguments.dropFirst(2)); let d = D(); var web: WKWebView!
func next() {
    guard !jobs.isEmpty else { exit(0) }
    let j = jobs.removeFirst(), i = j.lastIndex(of: ":")!, f = String(j[..<i]), s = j[j.index(after: i)...].split(separator: "x").map { Double($0)! }
    web = WKWebView(frame: NSRect(x: 0, y: 0, width: s[0], height: s[1])); web.navigationDelegate = d
    d.done = {
        web.evaluateJavaScript("(()=>{const r=document.querySelector('x-dc').querySelector(':scope > div');const W=\(s[0]),H=\(s[1]);const bad=[];document.querySelectorAll('x-dc *').forEach(e=>{const b=e.getBoundingClientRect();if(b.width&&(b.right>W+1||b.bottom>H+1)&&!e.closest('[data-clip]'))bad.push(e.tagName+':'+(e.textContent||'').trim().slice(0,24)+' '+Math.round(b.right)+','+Math.round(b.bottom));if(e.scrollWidth>e.clientWidth+2&&getComputedStyle(e).overflow!=='visible'&&!e.closest('[data-clip]'))bad.push('截断 '+(e.textContent||'').trim().slice(0,24))});return [Math.round(r.scrollHeight),bad.slice(0,8)]})()") { v, _ in
            web.takeSnapshot(with: nil) { img, _ in
                let name = ((f as NSString).lastPathComponent as NSString).replacingOccurrences(of: ".dc.html", with: ".png")
                try! NSBitmapImageRep(data: img!.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + "/" + name)); print(name, v ?? ""); next()
            }
        }
    }
    let u = URL(fileURLWithPath: f); web.loadFileURL(u, allowingReadAccessTo: u.deletingLastPathComponent())
}
next(); app.run()
