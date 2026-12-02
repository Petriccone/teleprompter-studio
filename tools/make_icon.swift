import AppKit

let size: CGFloat = 1024
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext
let inset: CGFloat = 100
let rect = CGRect(x: inset, y: inset, width: size - 2*inset, height: size - 2*inset)
let path = CGPath(roundedRect: rect, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 30, color: NSColor.black.withAlphaComponent(0.45).cgColor)
ctx.addPath(path); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(path); ctx.clip()
let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
    colors: [NSColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 1).cgColor,
             NSColor(red: 0.02, green: 0.03, blue: 0.05, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: size - inset), end: CGPoint(x: 0, y: inset), options: [])
// text lines fading upward
let lineH: CGFloat = 46
let widths: [CGFloat] = [520, 610, 440, 580, 360]
for (i, w) in widths.enumerated() {
    let y = 300 + CGFloat(i) * 92
    let alpha = i == 2 ? 1.0 : max(0.18, 0.75 - abs(CGFloat(i) - 2) * 0.28)
    let color = i == 2 ? NSColor(red: 0.38, green: 0.86, blue: 0.75, alpha: 1) : NSColor(white: 0.95, alpha: alpha)
    let r = CGRect(x: 230, y: y, width: w, height: lineH)
    ctx.addPath(CGPath(roundedRect: r, cornerWidth: lineH/2, cornerHeight: lineH/2, transform: nil))
    ctx.setFillColor(color.cgColor); ctx.fillPath()
}
// guide arrow
ctx.setFillColor(NSColor(red: 0.38, green: 0.86, blue: 0.75, alpha: 1).cgColor)
ctx.move(to: CGPoint(x: 170, y: 484 + 23 - 30)); ctx.addLine(to: CGPoint(x: 205, y: 484 + 23)); ctx.addLine(to: CGPoint(x: 170, y: 484 + 23 + 30)); ctx.fillPath()
// record dot
ctx.setFillColor(NSColor(red: 0.96, green: 0.27, blue: 0.27, alpha: 1).cgColor)
ctx.fillEllipse(in: CGRect(x: 700, y: 700, width: 110, height: 110))
ctx.setStrokeColor(NSColor(white: 1, alpha: 0.9).cgColor); ctx.setLineWidth(10)
ctx.strokeEllipse(in: CGRect(x: 680, y: 680, width: 150, height: 150))
ctx.restoreGState()
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
