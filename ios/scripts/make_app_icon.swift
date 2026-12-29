// Draws the app icon: a citation bracket around a single point, on the dusk
// sky from `SkyBackdrop`. Run from `ios/` after changing anything here:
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
    let sky: [RGB]
    let violet: RGB
    let rose: RGB
    let mark: RGB
}

let looks = [
    Look(file: "AppIcon.png",
         sky: [RGB(r: 0.15, g: 0.03, b: 0.50), RGB(r: 0.27, g: 0.08, b: 0.53), RGB(r: 0.37, g: 0.18, b: 0.52)],
         violet: RGB(r: 0.46, g: 0.33, b: 0.70), rose: RGB(r: 0.68, g: 0.20, b: 0.42),
         mark: RGB(r: 1, g: 1, b: 1)),
    Look(file: "AppIcon-dark.png",
         sky: [RGB(r: 0.06, g: 0.02, b: 0.18), RGB(r: 0.09, g: 0.03, b: 0.20), RGB(r: 0.12, g: 0.07, b: 0.20)],
         violet: RGB(r: 0.20, g: 0.14, b: 0.34), rose: RGB(r: 0.30, g: 0.08, b: 0.20),
         mark: RGB(r: 0.90, g: 0.87, b: 0.98)),
    // The system colours this one itself, from brightness alone.
    Look(file: "AppIcon-tinted.png",
         sky: [RGB(r: 0.07, g: 0.07, b: 0.07), RGB(r: 0.10, g: 0.10, b: 0.10), RGB(r: 0.13, g: 0.13, b: 0.13)],
         violet: RGB(r: 0.20, g: 0.20, b: 0.20), rose: RGB(r: 0.16, g: 0.16, b: 0.16),
         mark: RGB(r: 0.95, g: 0.95, b: 0.95)),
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

    context.drawLinearGradient(gradient(look.sky.map { $0.color() }),
                               start: CGPoint(x: side * 0.3, y: 0),
                               end: CGPoint(x: side * 0.6, y: side),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    for (glow, center) in [(look.violet, CGPoint(x: side * 0.95, y: side * 0.14)),
                           (look.rose, CGPoint(x: side * 0.10, y: side))] {
        context.drawRadialGradient(gradient([glow.color(0.8), glow.color(0)]),
                                   startCenter: center, startRadius: 0,
                                   endCenter: center, endRadius: side * 0.76, options: [])
    }

    context.setStrokeColor(look.mark.color())
    context.setFillColor(look.mark.color())
    context.setLineWidth(side * 0.066)
    context.setLineCap(.round)
    let top = side * 0.27, bottom = side - top, radius = side * 0.062
    for (edge, inward) in [(side * 0.265, CGFloat(1)), (side * 0.735, CGFloat(-1))] {
        let tip = edge + inward * side * 0.098
        context.move(to: CGPoint(x: tip, y: top))
        context.addArc(tangent1End: CGPoint(x: edge, y: top),
                       tangent2End: CGPoint(x: edge, y: bottom), radius: radius)
        context.addArc(tangent1End: CGPoint(x: edge, y: bottom),
                       tangent2End: CGPoint(x: tip, y: bottom), radius: radius)
        context.addLine(to: CGPoint(x: tip, y: bottom))
        context.strokePath()
    }
    let dot = side * 0.092
    context.fillEllipse(in: CGRect(x: side / 2 - dot, y: side / 2 - dot, width: dot * 2, height: dot * 2))
    return context.makeImage()!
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
