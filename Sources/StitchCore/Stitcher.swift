import CoreGraphics
import Foundation

public enum StitchError: Error, Equatable, CustomStringConvertible {
    case notEnoughImages
    /// Image `index` (0-based) has a different width from the first image.
    case widthMismatch(index: Int, expected: Int, actual: Int)
    /// No overlap was found between image `index` and `index + 1` (0-based).
    case noOverlap(index: Int)
    case failed(String)

    public var description: String {
        switch self {
        case .notEnoughImages:
            "At least two images are needed"
        case let .widthMismatch(index, expected, actual):
            "All images must have the same width (image 1: \(expected)px, image \(index + 1): \(actual)px)"
        case let .noOverlap(index):
            "No overlap found between image \(index + 1) and image \(index + 2)"
        case let .failed(message):
            message
        }
    }
}

/// A horizontal slice `[startY, endY)` of one input image, in top-down pixel coordinates.
public struct StitchSegment: Equatable, Sendable {
    public let imageIndex: Int
    public let startY: Int
    public let endY: Int
}

public struct StitchPlan: Sendable {
    public let width: Int
    public let segments: [StitchSegment]

    public var height: Int { segments.reduce(0) { $0 + $1.endY - $1.startY } }
}

public enum Stitcher {
    /// Stitches vertically scrolled screenshots (in order) into one tall image.
    public static func stitch(_ images: [CGImage]) throws -> (image: CGImage, plan: StitchPlan) {
        let plan = try makePlan(images)
        return (try render(images, plan: plan), plan)
    }

    public static func makePlan(_ images: [CGImage]) throws -> StitchPlan {
        guard images.count >= 2 else { throw StitchError.notEnoughImages }
        let width = images[0].width
        if let bad = images.firstIndex(where: { $0.width != width }) {
            throw StitchError.widthMismatch(index: bad, expected: width, actual: images[bad].width)
        }
        let profiles = try images.map { try RowProfile(image: $0) }

        var starts = [Int](repeating: 0, count: images.count)
        var ends = images.map(\.height)

        for i in 0..<(images.count - 1) {
            guard let m = findOverlap(profiles[i], profiles[i + 1]) else {
                throw StitchError.noOverlap(index: i)
            }
            // Cut in the middle of the matched band: rows above come from image i,
            // rows below from image i+1. Both sides are identical there, so the seam is invisible.
            var yb = m.cut
            if yb + m.shift <= starts[i] {
                // Heavy overlap: keep at least one row of image i.
                yb = min(m.end - 1, starts[i] - m.shift + 1)
            }
            ends[i] = yb + m.shift
            starts[i + 1] = yb
        }

        let segments = images.indices.compactMap { i -> StitchSegment? in
            ends[i] > starts[i] ? StitchSegment(imageIndex: i, startY: starts[i], endY: ends[i]) : nil
        }
        return StitchPlan(width: width, segments: segments)
    }

    public static func render(_ images: [CGImage], plan: StitchPlan) throws -> CGImage {
        let width = plan.width
        let height = plan.height
        let colorSpace = images.first?.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw StitchError.failed("Failed to create a \(width)x\(height) canvas") }
        ctx.interpolationQuality = .none

        var top = 0
        for seg in plan.segments {
            let h = seg.endY - seg.startY
            guard let slice = images[seg.imageIndex].cropping(to: CGRect(x: 0, y: seg.startY, width: width, height: h)) else {
                throw StitchError.failed("Failed to crop image \(seg.imageIndex + 1)")
            }
            // CGContext's origin is bottom-left.
            ctx.draw(slice, in: CGRect(x: 0, y: height - top - h, width: width, height: h))
            top += h
        }
        guard let out = ctx.makeImage() else { throw StitchError.failed("Failed to render the stitched image") }
        return out
    }

    // MARK: - Overlap detection

    struct Overlap {
        /// Row `y` of the lower image shows the same content as row `y + shift` of the upper image.
        let shift: Int
        /// Matched band `[start, end)` in the lower image's coordinates.
        let start: Int
        let end: Int
        /// A row inside the band, in the lower image's coordinates, where both images are identical.
        let cut: Int
    }

    /// Mean absolute difference per column block (0–255) under which two rows count as equal.
    static let rowTolerance: Float = 1.5
    /// Largest difference allowed in any single column block. Without it, a row with thin text
    /// strokes (high-resolution screenshots) is close enough on average to match a blank row.
    static let blockTolerance: Float = 10
    /// Mismatching rows tolerated inside a matched band (e.g. compression noise).
    static let maxGap = 2

    static func findOverlap(_ a: RowProfile, _ b: RowProfile) -> Overlap? {
        let height = min(a.height, b.height)
        // About two lines of text on a phone screenshot: enough on its own to trust a match.
        let confidentScore = max(8, height / 40)
        // A smaller overlap is accepted only if no other shift comes close to it.
        let minScore = max(8, height / 120)
        let (header, footer) = staticEdges(a, b)

        // Only the scrolling area between the fixed header and footer moves. For each shift, compare
        // that area of the lower image with the upper one and take the longest contiguous band of
        // matching rows. Mismatches only bound the band rather than vetoing the shift, because the
        // ends of the scrolling area are often covered by fades, blurs or floating buttons.
        var scores: [(shift: Int, band: Band)] = []
        for shift in 1..<a.height {
            let end = min(b.height - footer, a.height - footer - shift)
            if end - header < minScore { break }
            if let band = bestBand(a, b, shift: shift, rows: header..<end) {
                scores.append((shift, band))
            }
        }
        guard let best = scores.max(by: { $0.band.score < $1.band.score }), best.band.score >= minScore else { return nil }
        if best.band.score < confidentScore {
            // Neighboring shifts partly match the same content, so only compare with distant ones.
            let runnerUp = scores.lazy.filter { abs($0.shift - best.shift) > 8 }.map(\.band.score).max() ?? 0
            guard best.band.score >= runnerUp * 4 else { return nil }
        }

        // Cut on a row that really matches, near the middle of the band.
        let band = best.band
        let mid = (band.start + band.end) / 2
        guard let cut = (mid..<band.end).first(where: { rowsMatch(a, $0 + best.shift, b, $0) }) else { return nil }
        return Overlap(shift: best.shift, start: band.start, end: band.end, cut: cut)
    }

    /// Heights of the fixed header and footer: rows identical in both images at the same position
    /// (status bar, navigation bar, tab bar). Short mismatching runs, such as a status-bar clock
    /// that changed between screenshots, are tolerated.
    static func staticEdges(_ a: RowProfile, _ b: RowProfile) -> (header: Int, footer: Int) {
        let h = min(a.height, b.height)
        let limit = h * 2 / 5
        let tolerance = max(4, h * 3 / 100)
        func scan(_ rows: (Int) -> (Int, Int)) -> Int {
            var lastMatch = -1
            for i in 0..<limit {
                let (ay, by) = rows(i)
                guard a.informative[ay] || b.informative[by] else { continue }
                if rowsMatch(a, ay, b, by) {
                    lastMatch = i
                } else if i - lastMatch > tolerance {
                    break
                }
            }
            return lastMatch + 1
        }
        let header = scan { ($0, $0) }
        let footer = scan { (a.height - 1 - $0, b.height - 1 - $0) }
        return (header, footer)
    }

    struct Band {
        var start: Int
        var end: Int
        var score: Int
    }

    /// The contiguous run of matching rows (allowing tiny gaps), scored by its detailed content rows
    /// (see `RowProfile.scoring`).
    static func bestBand(_ a: RowProfile, _ b: RowProfile, shift: Int, rows: Range<Int>) -> Band? {
        var best: Band?
        var current: Band?
        var misses = 0
        for y in rows where a.informative[y + shift] || b.informative[y] {
            if rowsMatch(a, y + shift, b, y) {
                misses = 0
                if current == nil { current = Band(start: y, end: y + 1, score: 0) }
                current!.end = y + 1
                if a.scoring[y + shift] { current!.score += 1 }
            } else {
                misses += 1
                if misses > maxGap, let c = current {
                    if c.score > (best?.score ?? 0) { best = c }
                    current = nil
                }
            }
        }
        if let c = current, c.score > (best?.score ?? 0) { best = c }
        return best
    }

    @inline(__always)
    static func rowsMatch(_ a: RowProfile, _ ay: Int, _ b: RowProfile, _ by: Int) -> Bool {
        rowsMatch(a.values, ay, b.values, by, columns: a.columns)
    }

    @inline(__always)
    static func rowsMatch(_ a: [Float], _ ay: Int, _ b: [Float], _ by: Int, columns k: Int) -> Bool {
        let limit = rowTolerance * Float(k)
        return a.withUnsafeBufferPointer { av in
            b.withUnsafeBufferPointer { bv in
                let ao = ay * k, bo = by * k
                var sum: Float = 0
                for j in 0..<k {
                    let d = abs(av[ao + j] - bv[bo + j])
                    if d > blockTolerance { return false }
                    sum += d
                    if sum > limit { return false }
                }
                return true
            }
        }
    }
}

/// Per-row signature of an image: the mean gray level of `columns` horizontal blocks.
struct RowProfile {
    let height: Int
    let columns: Int
    let values: [Float]
    /// Whether the row has visible content (not a flat color), i.e. is useful for alignment.
    let informative: [Bool]
    /// Rows that say something about the alignment: detailed content such as text or images.
    /// Rows identical to the row above (inside solid buttons and bars) match any other solid block
    /// of the same color, and rows with only a few edges (rounded corners of list sections,
    /// separators) look the same at every section boundary, so neither counts.
    let scoring: [Bool]

    /// Fewest jumps between neighboring column blocks for a row to count as detailed content.
    static let minEdges = 6

    init(image: CGImage, maxColumns: Int = 128) throws {
        let w = image.width, h = image.height
        var gray = [UInt8](repeating: 0, count: w * h)
        let drawn = gray.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(
                data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { throw StitchError.failed("Failed to read image pixels") }

        // Skip a thin margin on both sides: iOS shows a moving scroll indicator at the right edge.
        let margin = w * 3 / 100
        let usable = max(1, w - margin * 2)
        let k = min(maxColumns, usable)
        var values = [Float](repeating: 0, count: h * k)
        var informative = [Bool](repeating: false, count: h)
        for y in 0..<h {
            let row = y * w
            var lo = Float.greatestFiniteMagnitude, hi = -Float.greatestFiniteMagnitude
            for j in 0..<k {
                let x0 = margin + usable * j / k
                let x1 = max(x0 + 1, margin + usable * (j + 1) / k)
                var sum = 0
                for x in x0..<x1 { sum += Int(gray[row + x]) }
                let v = Float(sum) / Float(x1 - x0)
                values[y * k + j] = v
                lo = min(lo, v)
                hi = max(hi, v)
            }
            informative[y] = hi - lo > 12
        }
        self.height = h
        self.columns = k
        self.values = values
        self.informative = informative
        self.scoring = (0..<h).map { y in
            let row = y * k
            let repeatsPrevious = y > 0 && (0..<k).allSatisfy { abs(values[row + $0] - values[row - k + $0]) < 0.5 }
            let edges = (1..<k).count { abs(values[row + $0] - values[row + $0 - 1]) > 3 }
            return !repeatsPrevious && edges >= Self.minEdges
        }
    }
}
