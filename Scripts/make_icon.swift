// Uygulama ikonunu çizer: swiftc Scripts/make_icon.swift -o build/make_icon && build/make_icon out.png
import AppKit

let S: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r/255, green: g/255, blue: b/255, alpha: a) }

// --- macOS ikon gövdesi (824pt kare, gölgeli) ---
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: c(0, 0, 0, 0.35))
ctx.addPath(bodyPath); ctx.setFillColor(c(20, 140, 100)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(bodyPath); ctx.clip()
let grad = CGGradient(colorsSpace: cs, colors: [c(62, 214, 128), c(14, 150, 112), c(8, 104, 92)] as CFArray,
                      locations: [0, 0.55, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 300, y: 924), end: CGPoint(x: 724, y: 100), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
// üstte hafif parlaklık
let gloss = CGGradient(colorsSpace: cs, colors: [c(255, 255, 255, 0.18), c(255, 255, 255, 0)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(gloss, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 560), options: [])
ctx.restoreGState()

// --- Pil ---
let bw: CGFloat = 330, bh: CGFloat = 520, lw: CGFloat = 34
let bx = (S - bw) / 2, by: CGFloat = 230
let batt = CGRect(x: bx, y: by, width: bw, height: bh)
let white = c(255, 255, 255)

// gölge + dış çerçeve
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: c(0, 60, 40, 0.35))
let outline = CGPath(roundedRect: batt.insetBy(dx: lw/2, dy: lw/2), cornerWidth: 62, cornerHeight: 62, transform: nil)
ctx.addPath(outline); ctx.setStrokeColor(white); ctx.setLineWidth(lw); ctx.strokePath()
// kutup başı
let nub = CGRect(x: S/2 - 70, y: by + bh + 6, width: 140, height: 52)
ctx.addPath(CGPath(roundedRect: nub, cornerWidth: 22, cornerHeight: 22, transform: nil)); ctx.setFillColor(white); ctx.fillPath()
ctx.restoreGState()

// iç dolgu (%80)
let inner = batt.insetBy(dx: lw + 22, dy: lw + 22)
let level: CGFloat = 0.80
let fill = CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: inner.height * level)
ctx.addPath(CGPath(roundedRect: fill, cornerWidth: 30, cornerHeight: 30, transform: nil))
ctx.setFillColor(white); ctx.fillPath()

// şimşek (zemin renginde, dolgunun içine oyulmuş gibi)
let cx = S/2, cy = fill.midY + 4
let bolt = CGMutablePath()
let pts: [(CGFloat, CGFloat)] = [(30, 150), (-78, -14), (-6, -14), (-30, -150), (78, 14), (6, 14)]
bolt.move(to: CGPoint(x: cx + pts[0].0, y: cy + pts[0].1))
for p in pts.dropFirst() { bolt.addLine(to: CGPoint(x: cx + p.0, y: cy + p.1)) }
bolt.closeSubpath()
ctx.addPath(bolt); ctx.setFillColor(c(14, 150, 112)); ctx.fillPath()

// limit çizgisi (turuncu), %80 seviyesinde pilin iki yanından taşar
let ly = fill.maxY + 11
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -3), blur: 8, color: c(0, 0, 0, 0.25))
let line = CGRect(x: bx - 70, y: ly - 15, width: bw + 140, height: 30)
ctx.addPath(CGPath(roundedRect: line, cornerWidth: 15, cornerHeight: 15, transform: nil))
ctx.setFillColor(c(255, 179, 64)); ctx.fillPath()
ctx.restoreGState()

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("yazıldı: \(out)")
