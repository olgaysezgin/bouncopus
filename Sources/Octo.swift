// One octopus in the Dock. Reads its state from stdin (idle | work | jump),
// writes "click" to stdout when clicked, and quits when stdin closes.
import AppKit

let palette: [UInt32] = [0xe07a56, 0x5b9bf0, 0xaab3bf, 0xe8484f, 0x9b6be8,
                         0xf58cc0, 0x2fc4b2, 0x7cc04b, 0xf5c53d, 0xf4f3ee]

func rgb(_ v: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255,
            blue: CGFloat(v & 255) / 255, alpha: 1)
}

/// Shown instead of motion when the system asks for reduced motion.
enum Dot { case none, working, waiting }

/// Draws on a 100x100 canvas with y pointing down. A nil phase means standing still.
func drawOctopus(in rect: NSRect, color: NSColor, phase: Double?, number: Int? = nil, dot: Dot = .none) {
    let dark = rgb(0x1b1d22)
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    // macOS icon grid: the tile fills about 80% of the canvas.
    let side = rect.width * 0.805, inset = (rect.width - side) / 2
    let t = NSAffineTransform()
    t.translateX(by: rect.minX + inset, yBy: rect.maxY - inset)
    t.scaleX(by: side / 100, yBy: -side / 100)
    t.concat()

    dark.setFill()
    NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: 100, height: 100), xRadius: 23, yRadius: 23).fill()

    let legs: [[CGFloat]] = [[34, 54, 33, 68, 27, 72, 17, 69], [44, 58, 44, 72, 42, 79, 34, 83],
                             [56, 58, 56, 72, 58, 79, 66, 83], [66, 54, 67, 68, 73, 72, 83, 69]]
    color.setStroke()
    for (i, l) in legs.enumerated() {
        var dy: CGFloat = 0
        if let p = phase { dy = -2 + 5 * CGFloat(sin(p + (i % 2 == 0 ? 0 : .pi))) }
        let b = NSBezierPath()
        b.lineWidth = 10.5
        b.lineCapStyle = .round
        b.move(to: NSPoint(x: l[0], y: l[1] + dy))
        b.curve(to: NSPoint(x: l[6], y: l[7] + dy), controlPoint1: NSPoint(x: l[2], y: l[3] + dy),
                controlPoint2: NSPoint(x: l[4], y: l[5] + dy))
        b.stroke()
    }
    color.setFill()
    NSBezierPath(ovalIn: NSRect(x: 22, y: 14, width: 56, height: 52)).fill()
    dark.setFill()
    for x in [40.0, 60.0] { NSBezierPath(ovalIn: NSRect(x: x - 4, y: 37.5, width: 8, height: 11)).fill() }

    if dot != .none {
        let o = NSBezierPath(ovalIn: NSRect(x: 77, y: 9, width: 14, height: 14))
        NSColor.white.set()
        o.lineWidth = 3
        if dot == .waiting { o.fill() } else { o.stroke() }
    }
    if let number {
        // Text needs an unflipped context, so undo the flip around the label.
        let font = NSFont.systemFont(ofSize: number > 9 ? 16 : 21, weight: .bold)
        let flip = NSAffineTransform()
        flip.translateX(by: 0, yBy: 32)
        flip.scaleX(by: 1, yBy: -1)
        flip.concat()
        ("\(number)" as NSString).draw(at: NSPoint(x: 9, y: 3), withAttributes: [.font: font, .foregroundColor: NSColor.white])
    }
}

final class TileView: NSView {
    var color = NSColor.orange
    var phase: Double?
    var number: Int?
    var dot = Dot.none
    override func draw(_ dirtyRect: NSRect) { drawOctopus(in: bounds, color: color, phase: phase, number: number, dot: dot) }
}

func png(_ px: Int, _ color: NSColor) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    drawOctopus(in: NSRect(x: 0, y: 0, width: px, height: px), color: color, phase: nil)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

final class Octo: NSObject, NSApplicationDelegate {
    let view = TileView(frame: NSRect(x: 0, y: 0, width: 128, height: 128))
    var timer: Timer?
    var attention: Int?

    func applicationDidFinishLaunching(_ n: Notification) {
        let i = Bundle.main.object(forInfoDictionaryKey: "OctoColor") as? Int ?? 0
        view.color = rgb(palette[i % palette.count])
        if Bundle.main.object(forInfoDictionaryKey: "OctoNumber") as? Bool == true { view.number = i + 1 }
        NSApp.dockTile.contentView = view
        NSApp.dockTile.display()
        Thread.detachNewThread {
            while let line = readLine() { DispatchQueue.main.async { self.set(line) } }
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    func set(_ state: String) {
        timer?.invalidate(); timer = nil
        if let a = attention { NSApp.cancelUserAttentionRequest(a); attention = nil }
        view.phase = nil
        let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        view.dot = !calm ? .none : state == "work" ? .working : state == "jump" ? .waiting : .none
        if state == "work", !calm {
            let start = Date()
            let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.view.phase = Date().timeIntervalSince(start) * 2 * .pi
                NSApp.dockTile.display()
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if state == "jump" {
            attention = NSApp.requestUserAttention(calm ? .informationalRequest : .criticalRequest)
        }
        NSApp.dockTile.display()
    }

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
        print("click"); fflush(stdout)
        NSApp.hide(nil) // give focus back: an active app cannot bounce
        return false
    }
}

@main struct Main {
    static func main() {
        let a = CommandLine.arguments
        if a.count == 3, a[1] == "--iconsets" { // used by the build
            for (i, c) in palette.enumerated() {
                let d = "\(a[2])/\(i).iconset"
                try! FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
                for s in [16, 32, 128, 256, 512] {
                    try! png(s, rgb(c)).write(to: URL(fileURLWithPath: "\(d)/icon_\(s)x\(s).png"))
                    try! png(s * 2, rgb(c)).write(to: URL(fileURLWithPath: "\(d)/icon_\(s)x\(s)@2x.png"))
                }
            }
            return
        }
        let app = NSApplication.shared
        let d = Octo()
        app.delegate = d
        app.setActivationPolicy(.regular)
        withExtendedLifetime(d) { app.run() }
    }
}
