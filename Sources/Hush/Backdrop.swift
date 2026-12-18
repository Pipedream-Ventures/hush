import AppKit
import SwiftUI

/// Hush's colors, taken from the app icon: graphite metal and a signal-orange key.
enum Brand {
    static let ink = Color(red: 0.055, green: 0.055, blue: 0.065)
    static let glowA = Color(red: 1.0, green: 0.36, blue: 0.10)    // ember
    static let glowB = Color(red: 1.0, green: 0.62, blue: 0.22)    // amber
    static let glowC = Color(red: 0.36, green: 0.42, blue: 0.56)   // steel
    static let accent = Color(red: 1.0, green: 0.42, blue: 0.13)
}

/// The panel's background: a dark mesh of colored light that drifts while something is audible
/// and settles when it's quiet, under a fine film grain.
struct Backdrop: View {
    let audible: Bool

    var body: some View {
        ZStack {
            Brand.ink
            if #available(macOS 15.0, *) {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: !audible)) { context in
                    Mesh(t: context.date.timeIntervalSinceReferenceDate, energy: audible ? 1 : 0.35)
                }
            } else {
                LinearGradient(colors: [Brand.glowA.opacity(0.35), Brand.ink, Brand.glowB.opacity(0.25)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            Image(nsImage: Grain.image)
                .resizable(resizingMode: .tile)
                .opacity(0.07)
                .blendMode(.overlay)
            // Keep the rows readable over the brightest glow.
            LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.35)], startPoint: .top, endPoint: .bottom)
        }
        .animation(.easeInOut(duration: 0.8), value: audible)
    }
}

@available(macOS 15.0, *)
private struct Mesh: View {
    let t: Double
    let energy: Double

    var body: some View {
        let s = Float(t * 0.35)
        let wobble = Float(0.12 * energy)
        func p(_ x: Float, _ y: Float, _ phase: Float) -> SIMD2<Float> {
            [x + wobble * sin(s + phase), y + wobble * cos(s * 1.3 + phase)]
        }
        // Edge points slide along their edge so the mesh always covers the panel.
        return MeshGradient(
            width: 3, height: 3,
            points: [
                [0, 0], [0.5 + wobble * sin(s + 0.4), 0], [1, 0],
                [0, 0.5 + wobble * cos(s * 1.3 + 1.1)], p(0.5, 0.5, 2.0), [1, 0.5 + wobble * sin(s * 0.9 + 2.7)],
                [0, 1], [0.5 + wobble * cos(s * 1.1 + 3.3), 1], [1, 1],
            ],
            colors: [
                Brand.glowC.opacity(0.30 * energy + 0.12), Brand.ink, Brand.glowA.opacity(0.45 * energy + 0.15),
                Brand.ink, Brand.ink, Brand.glowB.opacity(0.10 * energy),
                Brand.ink, Brand.glowA.opacity(0.22 * energy + 0.06), Brand.ink,
            ]
        )
    }
}

/// A tile of monochrome noise, made once.
private enum Grain {
    static let image: NSImage = {
        let size = 128
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                   samplesPerPixel: 1, hasAlpha: false, isPlanar: false,
                                   colorSpaceName: .deviceWhite, bytesPerRow: size, bitsPerPixel: 8)!
        var generator = SystemRandomNumberGenerator()
        for i in 0..<(size * size) { rep.bitmapData![i] = UInt8.random(in: 0...255, using: &generator) }
        let image = NSImage(size: NSSize(width: size / 2, height: size / 2))
        image.addRepresentation(rep)
        return image
    }()
}
