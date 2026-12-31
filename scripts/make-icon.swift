// Cuts Resources/AppIcon-1024.png (a render of AppIcon.svg) to the macOS icon shape and writes every size an .icns needs
import AppKit

let source = NSImage(contentsOfFile: CommandLine.arguments[1])!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let output = CommandLine.arguments[2]
for (points, scale) in [16, 32, 128, 256, 512].flatMap({ [($0, 1), ($0, 2)] }) {
    let side = CGFloat(points * scale)
    let context = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    let shape = CGRect(x: side * 100 / 1024, y: side * 100 / 1024, width: side * 824 / 1024, height: side * 824 / 1024)
    context.addPath(CGPath(roundedRect: shape, cornerWidth: side * 185 / 1024, cornerHeight: side * 185 / 1024, transform: nil))
    context.clip()
    context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    try! NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(output)/\(name)"))
}
