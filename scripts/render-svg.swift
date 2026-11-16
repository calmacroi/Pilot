// Renders SVG files to square PNGs with WebKit (full SVG support incl. filters and gradients).
// Usage: swift scripts/render-svg.swift <size> <input.svg> <output.png> [<input.svg> <output.png> ...]
import AppKit
import WebKit

let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 3, args.count % 2 == 1, let size = Double(args[0]) else {
    FileHandle.standardError.write("usage: render-svg.swift <size> <in.svg> <out.png> ...\n".data(using: .utf8)!)
    exit(2)
}
let jobs = stride(from: 1, to: args.count, by: 2).map { (args[$0], args[$0 + 1]) }

final class Renderer: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    var pending: [(input: String, output: String)]
    let size: Double

    init(jobs: [(String, String)], size: Double) {
        pending = jobs.map { (input: $0.0, output: $0.1) }
        self.size = size
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        webView.setValue(false, forKey: "drawsBackground")
        super.init()
        webView.navigationDelegate = self
    }

    func next() {
        guard let job = pending.first else { exit(0) }
        guard let svg = try? String(contentsOfFile: job.input, encoding: .utf8) else {
            print("cannot read \(job.input)")
            exit(1)
        }
        let html = """
        <html><head><style>html,body{margin:0;background:transparent}svg{width:\(size)px;height:\(size)px;display:block}</style></head>
        <body>\(svg)</body></html>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let job = pending.removeFirst()
        let config = WKSnapshotConfiguration()
        config.rect = NSRect(x: 0, y: 0, width: size, height: size)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            webView.takeSnapshot(with: config) { image, error in
                guard let image, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                    print("failed: \(job.output) \(String(describing: error))")
                    exit(1)
                }
                let pixels = Int(self.size)
                let target = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                    bytesPerRow: 0, bitsPerPixel: 0
                )!
                let context = NSGraphicsContext(bitmapImageRep: target)!
                context.cgContext.interpolationQuality = .high
                context.cgContext.draw(cg, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
                context.flushGraphics()
                try! target.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: job.output))
                print("rendered \(job.output)")
                self.next()
            }
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let renderer = Renderer(jobs: jobs, size: size)
renderer.next()
app.run()
