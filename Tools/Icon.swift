import AppKit

func drawIcon(_ pixels: Int) -> Data {
    let size = NSSize(width: pixels, height: pixels)
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    bitmap.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)!
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    let plate = NSBezierPath(roundedRect: NSRect(x: 85, y: 85, width: 854, height: 854), xRadius: 200, yRadius: 200)
    NSGradient(starting: NSColor(srgbRed: 0.27, green: 0.50, blue: 1, alpha: 1),
               ending: NSColor(srgbRed: 0.15, green: 0.15, blue: 0.71, alpha: 1))!.draw(in: plate, angle: -65)
    for radius in [270, 350] {
        let circle = NSBezierPath(ovalIn: NSRect(x: 512-radius, y: 512-radius, width: 2*radius, height: 2*radius))
        circle.lineWidth = 7
        NSColor.white.withAlphaComponent(0.14).setStroke()
        circle.stroke()
    }
    func polygon(_ points: [(Int, Int)], _ color: NSColor) {
        let shape = NSBezierPath()
        for (index, xy) in points.enumerated() {
            let p = NSPoint(x: xy.0, y: xy.1)
            if index == 0 { shape.move(to: p) } else { shape.line(to: p) }
        }
        shape.close()
        color.setFill()
        shape.fill()
    }
    polygon([(186,745),(550,596),(655,640),(808,583),(850,476),(754,512),(675,490),(360,223),(464,444),(314,509),(530,492),(318,586)], .white)
    polygon([(638,588),(753,567),(685,549)], NSColor(srgbRed: 0.11, green: 0.21, blue: 0.56, alpha: 1))
    polygon([(190,481),(417,407),(327,362)], NSColor(srgbRed: 0.36, green: 1, blue: 0.91, alpha: 1))
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

for n in [16,32,128,256,512] {
    for scale in [1,2] {
        let suffix = scale == 2 ? "@2x" : ""
        try drawIcon(n * scale).write(to: URL(fileURLWithPath: "build/GPUHawk.iconset/icon_\(n)x\(n)\(suffix).png"))
    }
}
