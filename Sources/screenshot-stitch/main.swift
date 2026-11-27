import Foundation
import ImageIO
import StitchCore
import UniformTypeIdentifiers

let usage = """
    Usage: screenshot-stitch [-o OUTPUT.png] [--keep-order] [-v] IMAGE IMAGE...

    Stitches vertically scrolled screenshots into one tall PNG.
    Images are ordered by file creation date (oldest first) unless --keep-order is given.
    Without -o, the result is written next to the first image as "Stitched <date>.png".
    Prints the output path on success.
    """

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("screenshot-stitch: \(message)\n".utf8))
    exit(1)
}

var outputPath: String?
var keepOrder = false
var verbose = false
var inputs: [URL] = []
var args = CommandLine.arguments.dropFirst()
while let arg = args.popFirst() {
    switch arg {
    case "-h", "--help":
        print(usage)
        exit(0)
    case "-o", "--output":
        guard let value = args.popFirst() else { fail("-o needs a path") }
        outputPath = value
    case "--keep-order":
        keepOrder = true
    case "-v", "--verbose":
        verbose = true
    default:
        inputs.append(URL(fileURLWithPath: arg).standardizedFileURL)
    }
}
guard inputs.count >= 2 else {
    FileHandle.standardError.write(Data((usage + "\n").utf8))
    exit(2)
}

if !keepOrder {
    let dated = inputs.map { url -> (URL, Date) in
        let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
        return (url, date)
    }
    inputs = dated.sorted { lhs, rhs in
        lhs.1 != rhs.1 ? lhs.1 < rhs.1 : lhs.0.lastPathComponent.localizedStandardCompare(rhs.0.lastPathComponent) == .orderedAscending
    }.map(\.0)
}

let images = inputs.map { url -> CGImage in
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { fail("cannot read image: \(url.path)") }
    return image
}

let result: (image: CGImage, plan: StitchPlan)
do {
    result = try Stitcher.stitch(images)
} catch StitchError.noOverlap(let i) {
    fail("no overlap found between \(inputs[i].lastPathComponent) and \(inputs[i + 1].lastPathComponent)")
} catch StitchError.widthMismatch(let i, let expected, let actual) {
    fail("all images must have the same width (\(inputs[0].lastPathComponent): \(expected)px, \(inputs[i].lastPathComponent): \(actual)px)")
} catch {
    fail("\(error)")
}

if verbose {
    for seg in result.plan.segments {
        FileHandle.standardError.write(Data("\(inputs[seg.imageIndex].lastPathComponent): rows \(seg.startY)..<\(seg.endY)\n".utf8))
    }
}

let outputURL: URL
if let outputPath {
    outputURL = URL(fileURLWithPath: outputPath)
} else {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
    let dir = inputs[0].deletingLastPathComponent()
    let base = "Stitched \(formatter.string(from: Date()))"
    var candidate = dir.appendingPathComponent(base + ".png")
    var n = 2
    while FileManager.default.fileExists(atPath: candidate.path) {
        candidate = dir.appendingPathComponent("\(base) \(n).png")
        n += 1
    }
    outputURL = candidate
}

guard let dest = CGImageDestinationCreateWithURL(outputURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fail("cannot write to \(outputURL.path)")
}
CGImageDestinationAddImage(dest, result.image, nil)
guard CGImageDestinationFinalize(dest) else { fail("failed to write \(outputURL.path)") }
print(outputURL.path)
