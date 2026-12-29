// Draws the app icon: a citation bracket around a single point, lit by
// the sunset from `SkyBackdrop`, on near black. Run from `ios/` after changing anything here:
//
//     swift scripts/make_app_icon.swift
//
// The mark's proportions match `SourceBracket` in Onboarding/SourceMark.swift.
import CoreGraphics
import Foundation
import ImageIO

let side: CGFloat = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!

struct RGB {
    let r, g, b: CGFloat
    func color(_ alpha: CGFloat = 1) -> CGColor {
        CGColor(colorSpace: space, components: [r, g, b, alpha])!
    }
}

struct Look {
    let file: String
    let ground: [RGB]
    /// The sky's colours, brighter here: they carry the mark, not text.
    let sky: [RGB]
    let pink: RGB
    let orange: RGB
}

let sunset = [RGB(r: 1.00, g: 0.24, b: 0.50), RGB(r: 1.00, g: 0.36, b: 0.42), RGB(r: 1.00, g: 0.48, b: 0.30)]

let looks = [
    Look(file: "AppIcon.png", ground: [RGB(r: 0.115, g: 0.110, b: 0.120), RGB(r: 0.050, g: 0.048, b: 0.054)],
         sky: sunset, pink: RGB(r: 1.00, g: 0.42, b: 0.68), orange: RGB(r: 1.00, g: 0.62, b: 0.16)),
    Look(file: "AppIcon-dark.png", ground: [RGB(r: 0.060, g: 0.057, b: 0.063), RGB(r: 0.020, g: 0.019, b: 0.022)],
         sky: sunset, pink: RGB(r: 1.00, g: 0.42, b: 0.68), orange: RGB(r: 1.00, g: 0.62, b: 0.16)),
    // The system colours this one itself, from brightness alone.
    Look(file: "AppIcon-tinted.png", ground: [RGB(r: 0.10, g: 0.10, b: 0.10), RGB(r: 0.05, g: 0.05, b: 0.05)],
         sky: [RGB(r: 0.82, g: 0.82, b: 0.82), RGB(r: 0.88, g: 0.88, b: 0.88), RGB(r: 0.92, g: 0.92, b: 0.92)],
         pink: RGB(r: 0.88, g: 0.88, b: 0.88), orange: RGB(r: 1, g: 1, b: 1)),
]

func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
}

func draw(_ look: Look) -> CGImage {
    // No alpha channel: the App Store rejects icons that have one.
    let context = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8,
                            bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.translateBy(x: 0, y: side)
    context.scaleBy(x: 1, y: -1)

    context.drawLinearGradient(gradient(look.ground.map { $0.color() }), start: .zero,
                               end: CGPoint(x: 0, y: side), options: [])

    // The mark is a window onto the sky.
    context.addPath(mark())
    context.clip()
    // Laid over the mark's own square, so all of the sky shows in it.
    let low = side * 0.23, span = side * 0.54
    context.drawLinearGradient(gradient(look.sky.map { $0.color() }),
                               start: CGPoint(x: low + span * 0.3, y: low),
                               end: CGPoint(x: low + span * 0.6, y: low + span),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    for (glow, center) in [(look.pink, CGPoint(x: low + span * 0.95, y: low + span * 0.14)),
                           (look.orange, CGPoint(x: low + span * 0.10, y: low + span))] {
        context.drawRadialGradient(gradient([glow.color(0.9), glow.color(0)]),
                                   startCenter: center, startRadius: 0,
                                   endCenter: center, endRadius: span * 0.76, options: [])
    }
    return context.makeImage()!
}

func mark() -> CGPath {
    let mark = CGMutablePath()
    let top = side * 0.27, bottom = side - top, radius = side * 0.062
    for (edge, inward) in [(side * 0.265, CGFloat(1)), (side * 0.735, CGFloat(-1))] {
        let tip = edge + inward * side * 0.098
        let bracket = CGMutablePath()
        bracket.move(to: CGPoint(x: tip, y: top))
        bracket.addArc(tangent1End: CGPoint(x: edge, y: top),
                       tangent2End: CGPoint(x: edge, y: bottom), radius: radius)
        bracket.addArc(tangent1End: CGPoint(x: edge, y: bottom),
                       tangent2End: CGPoint(x: tip, y: bottom), radius: radius)
        bracket.addLine(to: CGPoint(x: tip, y: bottom))
        mark.addPath(bracket.copy(strokingWithWidth: side * 0.066, lineCap: .round, lineJoin: .round, miterLimit: 10))
    }
    let dot = side * 0.092
    mark.addEllipse(in: CGRect(x: side / 2 - dot, y: side / 2 - dot, width: dot * 2, height: dot * 2))
    return mark
}

let folder = URL(fileURLWithPath: "Sourced/Assets.xcassets/AppIcon.appiconset")
for look in looks {
    let url = folder.appendingPathComponent(look.file)
    guard let file = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
        fatalError("Run this from ios/: \(folder.path) not found")
    }
    CGImageDestinationAddImage(file, draw(look), nil)
    guard CGImageDestinationFinalize(file) else { fatalError("Couldn't write \(url.path)") }
}
