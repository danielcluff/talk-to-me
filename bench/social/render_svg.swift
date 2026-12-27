// Optional local PNG renderer for the social SVGs (macOS system frameworks only).
//
// Usage:
//   swift bench/social/render_svg.swift input.svg output.png 1600 1000
//
// Loads the SVG in an offscreen WKWebView and snapshots it at 2x backing scale,
// so a 1600x1000 SVG becomes a 3200x2000 PNG. No third-party dependencies.

import AppKit
import WebKit

let args = CommandLine.arguments
guard args.count == 5,
      let width = Int(args[3]),
      let height = Int(args[4]) else {
    fputs("usage: swift render_svg.swift input.svg output.png width height\n", stderr)
    exit(2)
}

let input = URL(fileURLWithPath: args[1])
let output = URL(fileURLWithPath: args[2])
let w = CGFloat(width)
let h = CGFloat(height)

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

let config = WKWebViewConfiguration()
let view = WKWebView(frame: NSRect(x: 0, y: 0, width: w, height: h), configuration: config)
view.setValue(false, forKey: "drawsBackground")
let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: w, height: h),
    styleMask: [.borderless],
    backing: .buffered,
    defer: false
)
window.contentView = view

final class Delegate: NSObject, WKNavigationDelegate {
    let view: WKWebView
    let output: URL
    let w: CGFloat
    let h: CGFloat

    init(_ view: WKWebView, _ output: URL, _ w: CGFloat, _ h: CGFloat) {
        self.view = view
        self.output = output
        self.w = w
        self.h = h
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Let fonts settle before snapshotting.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            let config = WKSnapshotConfiguration()
            config.rect = CGRect(x: 0, y: 0, width: self.w, height: self.h)
            config.snapshotWidth = NSNumber(value: Double(self.w))
            self.view.takeSnapshot(with: config) { image, error in
                if let error = error {
                    fputs("snapshot error: \(error)\n", stderr)
                    exit(1)
                }
                guard let image = image,
                      let tiff = image.tiffRepresentation,
                      let rep = NSBitmapImageRep(data: tiff),
                      let png = rep.representation(using: .png, properties: [:]) else {
                    fputs("PNG encoding failed\n", stderr)
                    exit(1)
                }
                do {
                    try png.write(to: self.output)
                    exit(0)
                } catch {
                    fputs("write error: \(error)\n", stderr)
                    exit(1)
                }
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fputs("load error: \(error)\n", stderr)
        exit(1)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        fputs("load error: \(error)\n", stderr)
        exit(1)
    }
}

let delegate = Delegate(view, output, w, h)
view.navigationDelegate = delegate

let svg = try String(contentsOf: input, encoding: .utf8)
let html = """
<!doctype html>
<html><head><meta charset="utf-8"><style>
html, body { margin: 0; padding: 0; background: transparent; overflow: hidden; }
svg { display: block; }
</style></head><body>\(svg)</body></html>
"""
view.loadHTMLString(html, baseURL: input.deletingLastPathComponent())
RunLoop.main.run()
