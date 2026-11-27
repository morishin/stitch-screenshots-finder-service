import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import StitchCore

/// Screenshots taken on an iOS Simulator (iPhone 17 Pro, 1206x2622) while scrolling real apps.
/// Expected shifts (in pixels) were checked by inspecting the stitched results.
struct FixtureCase: CustomTestStringConvertible, Sendable {
    let name: String
    let shifts: [Int]
    var testDescription: String { name }
}

let fixtureCases = [
    // Large title collapses into a small blurred bar after the first scroll; fixed search bar at the bottom.
    FixtureCase(name: "settings-root", shifts: [1420, 247]),
    FixtureCase(name: "settings-general", shifts: [425]),
    FixtureCase(name: "settings-small-overlap", shifts: [1667]),
    FixtureCase(name: "settings-large-overlap", shifts: [326, 326]),
]

func loadFixture(_ name: String) throws -> [CGImage] {
    let dir = try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
    let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "png" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    return try files.map { url in
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }
}

@Test(arguments: fixtureCases)
func stitchesSimulatorScreenshots(_ fixture: FixtureCase) throws {
    let images = try loadFixture(fixture.name)
    let plan = try Stitcher.makePlan(images)

    #expect(plan.segments.map(\.imageIndex) == Array(images.indices))
    // Row `endY` of one image continues at row `startY` of the next, so the scroll distance is their difference.
    let shifts = zip(plan.segments, plan.segments.dropFirst()).map { $0.endY - $1.startY }
    #expect(shifts == fixture.shifts)
}

@Test func failsOnUnrelatedSimulatorScreenshots() throws {
    let images = [try loadFixture("settings-general")[0], try loadFixture("settings-root")[0]]
    #expect(throws: StitchError.noOverlap(index: 0)) { try Stitcher.makePlan(images) }
}

@Test func failsOnReversedOrder() throws {
    let images = try loadFixture("settings-root").reversed()
    #expect(throws: StitchError.noOverlap(index: 0)) { try Stitcher.makePlan(Array(images)) }
}
