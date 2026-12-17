// Marks the app icon for the development build ("Clean Page Dev"): a band across the bottom reading DEV, so it
// can't be mistaken for the real app in the Dock or Applications. Run by "Build Clean Page.command" with
// CP_FLAVOR=dev:  swift dev-icon.swift <AppIcon.iconset> <output.iconset>
import AppKit

let args = CommandLine.arguments
guard args.count == 3 else { print("usage: dev-icon.swift <in.iconset> <out.iconset>"); exit(1) }
let input = URL(fileURLWithPath: args[1]), output = URL(fileURLWithPath: args[2])
try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let files = (try? FileManager.default.contentsOfDirectory(at: input, includingPropertiesForKeys: nil)) ?? []
for file in files where file.pathExtension == "png" {
    guard let image = NSImage(contentsOf: file), let rep = image.representations.first else { continue }
    let w = rep.pixelsWide, h = rep.pixelsHigh
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
    let size = CGSize(width: w, height: h)
    ctx.draw(cg, in: CGRect(origin: .zero, size: size))
    // the band sits inside the icon's rounded square (macOS icons leave about 10% around it)
    let inset = CGFloat(w) * 0.1, bandH = CGFloat(h) * 0.17, bottom = CGFloat(h) * 0.13
    let band = CGRect(x: inset, y: bottom, width: CGFloat(w) - 2 * inset, height: bandH)
    ctx.setFillColor(CGColor(red: 0.90, green: 0.33, blue: 0.10, alpha: 0.95))
    ctx.fill(band)
    let nsctx = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsctx
    let font = NSFont.systemFont(ofSize: bandH * 0.72, weight: .heavy)
    let text = NSAttributedString(string: "DEV", attributes: [.font: font, .foregroundColor: NSColor.white, .kern: bandH * 0.08])
    let t = text.size()
    text.draw(at: CGPoint(x: band.midX - t.width / 2, y: band.midY - t.height / 2 + bandH * 0.02))
    NSGraphicsContext.restoreGraphicsState()
    guard let out = ctx.makeImage() else { continue }
    let bitmap = NSBitmapImageRep(cgImage: out)
    try? bitmap.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent(file.lastPathComponent))
}
print("dev icon written to", output.path)
