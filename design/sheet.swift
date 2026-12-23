import AppKit
// 拼图：out cols w file...
let a = CommandLine.arguments, cols = Int(a[2])!, cw = CGFloat(Int(a[3])!), files = Array(a.dropFirst(4))
let imgs = files.compactMap { f -> (String, NSImage)? in NSImage(contentsOfFile: f).map { ((f as NSString).lastPathComponent, $0) } }
var rows: [[(String, NSImage)]] = stride(from: 0, to: imgs.count, by: cols).map { Array(imgs[$0..<min($0 + cols, imgs.count)]) }
func h(_ i: NSImage) -> CGFloat { let r = i.representations[0]; return cw * CGFloat(r.pixelsHigh) / CGFloat(r.pixelsWide) }
let hs = rows.map { $0.map { h($0.1) }.max()! + 24 }, W = Int(cw) * cols, H = Int(hs.reduce(0, +))
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep); NSColor.gray.setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
var y = CGFloat(H)
for (r, row) in rows.enumerated() { y -= hs[r]; for (c, i) in row.enumerated() { let x = CGFloat(c) * cw
    i.1.draw(in: NSRect(x: x + 4, y: y + hs[r] - 20 - h(i.1), width: cw - 8, height: h(i.1)))
    (i.0 as NSString).draw(at: NSPoint(x: x + 6, y: y + hs[r] - 18), withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.white]) } }
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[1]))
