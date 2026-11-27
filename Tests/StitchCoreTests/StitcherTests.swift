import CoreGraphics
import Testing
@testable import StitchCore

/// Deterministic RNG so the synthetic page is the same on every run.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// RGBA pixels, top-down.
struct Bitmap {
    let width: Int
    var height: Int
    var pixels: [UInt8]

    init(width: Int, height: Int, fill: UInt8 = 255) {
        self.width = width
        self.height = height
        pixels = [UInt8](repeating: fill, count: width * height * 4)
    }

    init(_ image: CGImage) {
        self.init(width: image.width, height: image.height, fill: 0)
        pixels.withUnsafeMutableBytes { buf in
            let ctx = CGContext(
                data: buf.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    /// nil when identical; otherwise the first row that differs (or the shorter height).
    func firstDifferentRow(_ other: Bitmap) -> Int? {
        guard width == other.width else { return 0 }
        for y in 0..<min(height, other.height) {
            let r = (y * width * 4)..<((y + 1) * width * 4)
            if pixels[r] != other.pixels[r] { return y }
        }
        return height == other.height ? nil : min(height, other.height)
    }

    func rows(_ range: Range<Int>) -> Bitmap {
        var out = Bitmap(width: width, height: range.count)
        out.pixels = Array(pixels[(range.lowerBound * width * 4)..<(range.upperBound * width * 4)])
        return out
    }

    static func stack(_ parts: [Bitmap]) -> Bitmap {
        var out = Bitmap(width: parts[0].width, height: 0)
        out.pixels = parts.flatMap(\.pixels)
        out.height = parts.reduce(0) { $0 + $1.height }
        return out
    }

    mutating func fillRect(x: Int, y: Int, w: Int, h: Int, rgb: (UInt8, UInt8, UInt8)) {
        for yy in y..<max(y, min(height, y + h)) {
            for xx in x..<max(x, min(width, x + w)) {
                let i = (yy * width + xx) * 4
                pixels[i] = rgb.0; pixels[i + 1] = rgb.1; pixels[i + 2] = rgb.2; pixels[i + 3] = 255
            }
        }
    }

    var cgImage: CGImage {
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )!
    }
}

import Foundation

/// A long "web page": lines of text-like glyphs separated by blank gaps,
/// with an occasional solid block (like a button) that is uniform vertically.
func makePage(width: Int, height: Int, seed: UInt64) -> Bitmap {
    var rng = SplitMix64(state: seed)
    var page = Bitmap(width: width, height: height)
    var y = 10
    while y < height {
        if Int.random(in: 0..<6, using: &rng) == 0 {
            let h = Int.random(in: 20...60, using: &rng)
            page.fillRect(x: 30, y: y, w: width - 60, h: h, rgb: (0, 120, 255))
            y += h + Int.random(in: 4...30, using: &rng)
            continue
        }
        let lineH = Int.random(in: 8...20, using: &rng)
        var x = 10
        while x < width - 20 {
            let w = Int.random(in: 2...8, using: &rng)
            // Each glyph column covers a random vertical part of the line, like real letters.
            let top = Int.random(in: 0..<lineH, using: &rng)
            let h = Int.random(in: 1...(lineH - top), using: &rng)
            let c = UInt8.random(in: 0...120, using: &rng)
            page.fillRect(x: x, y: y + top, w: w, h: h, rgb: (c, c, c))
            x += w + Int.random(in: 1...4, using: &rng)
        }
        y += lineH + Int.random(in: 4...40, using: &rng)
    }
    return page
}

let headerH = 60, footerH = 50, screenH = 600, width = 300
let viewportH = screenH - headerH - footerH

func header(clock: Int) -> Bitmap {
    var h = Bitmap(width: width, height: headerH, fill: 240)
    h.fillRect(x: 20, y: 30, w: 200, h: 20, rgb: (30, 30, 30)) // title
    // Status-bar clock changes between screenshots.
    h.fillRect(x: 10, y: 5, w: 10 + clock * 7, h: 12, rgb: (0, 0, 0))
    return h
}

func footer() -> Bitmap {
    var f = Bitmap(width: width, height: footerH, fill: 230)
    for i in 0..<4 { f.fillRect(x: 20 + i * 70, y: 10, w: 30, h: 30, rgb: (0, 120, 255)) }
    return f
}

func screenshot(page: Bitmap, offset: Int, clock: Int) -> Bitmap {
    .stack([header(clock: clock), page.rows(offset..<(offset + viewportH)), footer()])
}

@Test func stitchesScreenshotsWithFixedHeaderAndFooter() throws {
    let page = makePage(width: width, height: 1500, seed: 42)
    let offsets = [0, 300, 650, 1500 - viewportH]
    let shots = offsets.enumerated().map { screenshot(page: page, offset: $1, clock: $0) }

    let (image, _) = try Stitcher.stitch(shots.map(\.cgImage))

    let expected = Bitmap.stack([header(clock: 0), page, footer()])
    let actual = Bitmap(image)
    #expect(actual.height == expected.height)
    #expect(actual.firstDifferentRow(expected) == nil)
}

@Test func failsWhenImagesDoNotOverlap() {
    let a = screenshot(page: makePage(width: width, height: viewportH, seed: 1), offset: 0, clock: 0)
    let b = screenshot(page: makePage(width: width, height: viewportH, seed: 2), offset: 0, clock: 1)

    #expect(throws: StitchError.noOverlap(index: 0)) { try Stitcher.stitch([a.cgImage, b.cgImage]) }
}

@Test func rejectsDifferentWidths() {
    let a = Bitmap(width: 100, height: 100)
    let b = Bitmap(width: 120, height: 100)
    #expect(throws: StitchError.widthMismatch(index: 1, expected: 100, actual: 120)) { try Stitcher.stitch([a.cgImage, b.cgImage]) }
}

/// Like chat apps that fade content out above the input bar.
func fadedScreenshot(page: Bitmap, offset: Int, clock: Int, fadeH: Int) -> Bitmap {
    var content = page.rows(offset..<(offset + viewportH))
    for y in (viewportH - fadeH)..<viewportH {
        let t = Double(y - (viewportH - fadeH) + 1) / Double(fadeH) // 0 → 1 towards the footer
        for x in 0..<width {
            for c in 0..<3 {
                let i = (y * width + x) * 4 + c
                content.pixels[i] = UInt8(Double(content.pixels[i]) * (1 - t) + 255 * t)
            }
        }
    }
    return .stack([header(clock: clock), content, footer()])
}

@Test func stitchesScreenshotsWithFadeAboveFooter() throws {
    let page = makePage(width: width, height: 1100, seed: 9)
    let offsets = [0, 300, 1100 - viewportH]
    let shots = offsets.enumerated().map { fadedScreenshot(page: page, offset: $1, clock: $0, fadeH: 80) }

    let (image, _) = try Stitcher.stitch(shots.map(\.cgImage))

    // Everything above the last screenshot comes from the unfaded part of earlier ones.
    let expected = Bitmap.stack([header(clock: 0), page.rows(0..<offsets[2]), shots[2].rows(headerH..<screenH)])
    #expect(Bitmap(image).firstDifferentRow(expected) == nil)
}

/// A small overlap partly covered by a floating button, like Safari's collapsed toolbar.
@Test func stitchesScreenshotsWithSmallOverlap() throws {
    let page = makePage(width: width, height: viewportH * 2 - 70, seed: 7)
    let offsets = [0, viewportH - 70]
    let shots = offsets.enumerated().map { i, offset -> Bitmap in
        var shot = screenshot(page: page, offset: offset, clock: i)
        // Floating pill just above the footer.
        shot.fillRect(x: 100, y: screenH - footerH - 30, w: 100, h: 24, rgb: (200, 200, 200))
        return shot
    }

    let plan = try Stitcher.makePlan(shots.map(\.cgImage))

    let shift = plan.segments[0].endY - plan.segments[1].startY
    #expect(shift == offsets[1])
}
