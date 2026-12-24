import AppKit
import CoreGraphics

// Run from the repository root with: swift macapp/icon.swift
let output = URL(fileURLWithPath: "macapp/Resources/PingVela.icns")
let iconset = FileManager.default.temporaryDirectory
    .appendingPathComponent("PingVela-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: false)
defer { try? FileManager.default.removeItem(at: iconset) }

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func path(_ draw: (CGMutablePath) -> Void) -> CGPath {
    let shape = CGMutablePath()
    draw(shape)
    return shape
}

func tile() -> CGPath {
    path { shape in
        let radius: CGFloat = 422
        for index in 0...256 {
            let angle = Double(index) * 2 * .pi / 256
            let x = cos(angle)
            let y = sin(angle)
            let point = CGPoint(x: 512 + radius * copysign(pow(abs(x), 0.4), x),
                                y: 512 + radius * copysign(pow(abs(y), 0.4), y))
            if index == 0 { shape.move(to: point) } else { shape.addLine(to: point) }
        }
        shape.closeSubpath()
    }
}

func drawIcon(in context: CGContext) {
    func fill(_ shape: CGPath, _ paint: CGColor) {
        context.addPath(shape)
        context.setFillColor(paint)
        context.fillPath()
    }

    func gradient(_ shape: CGPath, _ low: UInt32, _ high: UInt32, from: CGPoint, to: CGPoint) {
        let stops = [color(low), color(high)] as CFArray
        let paint = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                               colors: stops, locations: [0, 1])!
        context.saveGState()
        context.addPath(shape)
        context.clip()
        context.drawLinearGradient(paint, start: from, end: to,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    func stroke(_ curve: CGPath, _ paint: CGColor, width: CGFloat) {
        context.addPath(curve)
        context.setStrokeColor(paint)
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.strokePath()
    }

    let background = tile()
    context.setShadow(offset: CGSize(width: 0, height: -15), blur: 32, color: color(0x001d22, alpha: 0.36))
    fill(background, color(0x072e35))
    context.setShadow(offset: .zero, blur: 0, color: nil)
    gradient(background, 0x083b45, 0x397d78, from: CGPoint(x: 370, y: 155), to: CGPoint(x: 690, y: 940))

    let sun = CGPath(ellipseIn: CGRect(x: 676, y: 697, width: 103, height: 103), transform: nil)
    gradient(sun, 0xec6b23, 0xffae5f, from: CGPoint(x: 720, y: 701), to: CGPoint(x: 736, y: 800))

    let main = path {
        $0.move(to: CGPoint(x: 525, y: 780))
        $0.addCurve(to: CGPoint(x: 294, y: 386),
                    control1: CGPoint(x: 491, y: 651), control2: CGPoint(x: 415, y: 488))
        $0.addQuadCurve(to: CGPoint(x: 514, y: 404), control: CGPoint(x: 417, y: 377))
        $0.addQuadCurve(to: CGPoint(x: 525, y: 780), control: CGPoint(x: 537, y: 598))
        $0.closeSubpath()
    }
    gradient(main, 0xf2cc88, 0xffefd0, from: CGPoint(x: 401, y: 355), to: CGPoint(x: 502, y: 760))

    let foresail = path {
        $0.move(to: CGPoint(x: 553, y: 733))
        $0.addCurve(to: CGPoint(x: 724, y: 387),
                    control1: CGPoint(x: 575, y: 612), control2: CGPoint(x: 652, y: 495))
        $0.addQuadCurve(to: CGPoint(x: 550, y: 405), control: CGPoint(x: 637, y: 392))
        $0.addQuadCurve(to: CGPoint(x: 553, y: 733), control: CGPoint(x: 571, y: 554))
        $0.closeSubpath()
    }
    gradient(foresail, 0xe95a1f, 0xffa151, from: CGPoint(x: 642, y: 387), to: CGPoint(x: 552, y: 716))

    let hull = path {
        $0.move(to: CGPoint(x: 257, y: 363))
        $0.addCurve(to: CGPoint(x: 780, y: 371),
                    control1: CGPoint(x: 415, y: 340), control2: CGPoint(x: 615, y: 344))
        $0.addQuadCurve(to: CGPoint(x: 682, y: 309), control: CGPoint(x: 744, y: 330))
        $0.addQuadCurve(to: CGPoint(x: 257, y: 363), control: CGPoint(x: 430, y: 292))
        $0.closeSubpath()
    }
    gradient(hull, 0xe3ad62, 0xffe6b2, from: CGPoint(x: 536, y: 304), to: CGPoint(x: 531, y: 373))

    stroke(path {
        $0.move(to: CGPoint(x: 230, y: 268))
        $0.addCurve(to: CGPoint(x: 783, y: 261),
                    control1: CGPoint(x: 417, y: 314), control2: CGPoint(x: 587, y: 210))
    }, color(0x75b1a3, alpha: 0.78), width: 13)

    stroke(path {
        $0.move(to: CGPoint(x: 356, y: 221))
        $0.addCurve(to: CGPoint(x: 695, y: 215),
                    control1: CGPoint(x: 468, y: 233), control2: CGPoint(x: 600, y: 195))
    }, color(0x77ae9b, alpha: 0.4), width: 7)
}

let sizes = [16, 32, 128, 256, 512]
for size in sizes {
    for scale in [1, 2] {
        let pixels = size * scale
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let ratio = CGFloat(pixels) / 1024
        context.scaleBy(x: ratio, y: ratio)
        drawIcon(in: context)
        let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
        let suffix = scale == 2 ? "@2x" : ""
        let file = iconset.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: file)
    }
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else {
    throw CocoaError(.fileWriteUnknown)
}
