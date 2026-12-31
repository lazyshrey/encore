// Lays out the disk image's window background: make-dmg-background.swift <art.png> <out.tiff>
// The TIFF holds a 1x and a 2x version, so it is sharp on every display.
import AppKit

let arguments = CommandLine.arguments
guard arguments.count == 3, let art = NSImage(contentsOfFile: arguments[1]) else {
    FileHandle.standardError.write(Data("usage: make-dmg-background.swift <art.png> <out.tiff>\n".utf8))
    exit(1)
}

// In points. The layout is made for a window of 920 x 436 with the path and status bars showing. Finder doesn't always give it
// that size: with tabs preferred, the image opens at the size of the window already there. So the art goes on far beyond it
let canvas = NSSize(width: 1440, height: 800)
let windowWidth: CGFloat = 920
// The same as in dmg-settings.py. Finder writes the names under the icons in black or white, so the art is a mid blue there
let iconHeight: CGFloat = 138

func draw() {
    let deep = NSColor(srgbRed: 0.12, green: 0.33, blue: 0.69, alpha: 1)
    deep.setFill()
    NSRect(origin: .zero, size: canvas).fill()

    // As wide as the window, with the waves right below the icons' names. Past the window's edge the art goes on mirrored
    let tile = NSSize(width: windowWidth, height: windowWidth * 2 / 3)
    let cropped: CGFloat = 250
    let bottom = canvas.height - (tile.height - cropped)
    for isMirrored in [false, true] {
        NSGraphicsContext.saveGraphicsState()
        let place = NSAffineTransform()
        place.translateX(by: isMirrored ? tile.width * 2 : 0, yBy: bottom)
        place.scaleX(by: isMirrored ? -1 : 1, yBy: 1)
        place.concat()
        art.draw(in: NSRect(origin: .zero, size: tile))
        NSGraphicsContext.restoreGraphicsState()
    }
    // Below the waves it runs out into plain blue
    NSGradient(starting: deep, ending: deep.withAlphaComponent(0))!.draw(in: NSRect(x: 0, y: bottom, width: canvas.width, height: 44), angle: 90)

    let centred = NSMutableParagraphStyle()
    centred.alignment = .center
    let shadow = NSShadow()
    shadow.shadowColor = NSColor(white: 0, alpha: 0.3)
    shadow.shadowBlurRadius = 6
    func write(_ text: String, size points: CGFloat, weight: NSFont.Weight, top: CGFloat, alpha: CGFloat = 1) {
        NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: points, weight: weight), .foregroundColor: NSColor(white: 1, alpha: alpha),
            .paragraphStyle: centred, .shadow: shadow,
        ]).draw(in: NSRect(x: 0, y: canvas.height - top - points * 1.4, width: windowWidth, height: points * 1.4))
    }
    write("Drag Encore into Applications", size: 18, weight: .semibold, top: 26)

    let middle = NSPoint(x: windowWidth / 2, y: canvas.height - iconHeight)
    let chevron = NSBezierPath()
    chevron.move(to: NSPoint(x: middle.x - 7, y: middle.y + 14))
    chevron.line(to: NSPoint(x: middle.x + 7, y: middle.y))
    chevron.line(to: NSPoint(x: middle.x - 7, y: middle.y - 14))
    chevron.lineWidth = 4
    chevron.lineCapStyle = .round
    chevron.lineJoinStyle = .round
    NSColor(white: 1, alpha: 0.9).setStroke()
    chevron.stroke()
}

let versions = [1, 2].map { scale -> NSBitmapImageRep in
    let context = CGContext(data: nil, width: Int(canvas.width) * scale, height: Int(canvas.height) * scale, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    context.interpolationQuality = .high
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    draw()
    let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
    bitmap.size = canvas
    return bitmap
}
try NSBitmapImageRep.representationOfImageReps(in: versions, using: .tiff, properties: [:])!.write(to: URL(fileURLWithPath: arguments[2]))
