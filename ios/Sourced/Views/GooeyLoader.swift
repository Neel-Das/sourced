import SwiftUI

/// Liquid metaball loader — two large blobs drifting and rotating behind a
/// short bar, merging into one another as they meet.
///
/// This is a native port of a React/Tailwind component that produced the goo
/// with an SVG `feGaussianBlur` + `feColorMatrix` filter chain. The same
/// technique works in SwiftUI: blur the shapes, then threshold their alpha, so
/// two blurred edges that overlap cross the threshold together and fuse into a
/// single silhouette. `Canvas` applies filters to a drawn layer, which is
/// exactly the hook that needs — no WebView, no shader file.
///
/// The silhouette is rendered as a mask over a gradient, because the alpha
/// threshold filter flattens everything to one colour; masking a gradient with
/// it restores the two-tone look of the original.
struct GooeyLoader: View {
    var primary: Color = Theme.action
    var secondary: Color = Theme.actionDeep
    var borderColor: Color = Theme.rule

    /// Scales the whole loader — the original was sized in `em`, so one value
    /// drives every dimension and the proportions hold.
    var unit: CGFloat = 16

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var width: CGFloat { unit * 12 }
    private var height: CGFloat { unit * 3 }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if reduceMotion {
                    // Static equivalent: the blobs held mid-cycle, so the shape
                    // still reads as liquid without any motion.
                    goo(at: 0.5)
                } else {
                    TimelineView(.animation) { context in
                        let t = context.date.timeIntervalSinceReferenceDate
                        goo(at: t.truncatingRemainder(dividingBy: cycle) / cycle)
                    }
                }
            }
            .frame(width: width, height: height)
            .clipped()

            // The bar the liquid moves along — the original's bottom border.
            Rectangle()
                .fill(borderColor)
                .frame(width: width, height: max(2, unit * 0.5))
        }
        .accessibilityElement()
        .accessibilityLabel("Loading")
    }

    private let cycle: Double = 2.0

    private func goo(at phase: Double) -> some View {
        LinearGradient(colors: [primary, secondary],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .mask {
                Canvas { context, size in
                    // Order matters: blur runs first on the drawn layer, then
                    // the threshold hardens the blurred edges back into a
                    // crisp silhouette. That pairing is what fuses the blobs.
                    context.addFilter(.alphaThreshold(min: 0.5, color: .white))
                    context.addFilter(.blur(radius: unit * 0.85))

                    context.drawLayer { layer in
                        // The ellipses are deliberately far wider than tall:
                        // rotating one swaps its width and height, so the
                        // crown rises by (w−h)/2. A rounder blob barely
                        // clears the bar and the whole thing reads flat.
                        //
                        // Each centre sits h/2 below the bar, so the blob rests
                        // just out of sight and only its rotation lifts it —
                        // by (w−h)/2, which is why these stay ~2 units apart
                        // against a 3-unit bar. Rounder floods nothing; wider
                        // floods the whole bar into a flat slab.
                        //
                        // Blob 1 — larger, slower, starts left of frame.
                        blob(in: layer, size: size,
                             w: unit * 21, h: unit * 17,
                             from: -unit * 10, to: unit * 7,
                             baseY: size.height + unit * 8.5,
                             phase: phase)

                        // Blob 2 — smaller, offset by 0.75s of the 2s cycle so
                        // the two cross rather than travelling in lockstep.
                        blob(in: layer, size: size,
                             w: unit * 17, h: unit * 13,
                             from: -unit * 8, to: unit * 8,
                             baseY: size.height + unit * 6.5,
                             phase: (phase + 0.375).truncatingRemainder(dividingBy: 1))
                    }
                }
            }
    }

    /// One rotating ellipse. Its centre sits below the visible bar, so only the
    /// crown passes through — and because rotating an ellipse changes how tall
    /// its bounding shape is, the crown rises and falls as it travels. That
    /// vertical swell is what sells it as liquid rather than sliding discs.
    private func blob(in layer: GraphicsContext, size: CGSize,
                      w: CGFloat, h: CGFloat,
                      from: CGFloat, to: CGFloat,
                      baseY: CGFloat, phase: Double) {
        let x = from + (to - from) * CGFloat(phase)
        let angle = Angle.degrees(180 * phase)

        let ellipse = Path(ellipseIn: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        let transform = CGAffineTransform.identity
            .translatedBy(x: x + w / 4, y: baseY)
            .rotated(by: angle.radians)

        layer.fill(ellipse.applying(transform), with: .color(.white))
    }
}
