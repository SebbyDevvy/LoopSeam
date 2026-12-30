import Foundation
import Testing
@testable import LoopSeam

struct JoinReportTests {
    let folder: TestFolder
    init() throws { folder = try TestFolder() }

    private func problems(_ samples: [Float]) throws -> [JoinReport.Problem] {
        try JoinReport.measure(fileAt: folder.write([samples])).problems
    }

    @Test func wholeCyclesLoopAndHalfCyclesClick() throws {
        #expect(try problems(sine(100, seconds: 5)) == [])
        // 100.25 Hz for 5 seconds ends a quarter of a cycle in.
        #expect(try problems(sine(100.25, seconds: 5)).contains(.click))
    }

    @Test(arguments: 1...12) func steadyNoiseLoops(_ seed: UInt64) throws {
        #expect(try problems(noise(seconds: 20, seed: seed)) == [])
    }

    @Test func aFadeOutIsADrop() throws {
        var samples = noise(seconds: 30)
        for i in 0..<16_000 { samples[samples.count - 1 - i] *= Float(i) / 16_000 }
        let found = try problems(samples)
        #expect(found.contains { if case .drop(let depth) = $0 { depth > 10 } else { false } })
    }

    @Test func aSlowChangeInLevelIsAJumpAtTheJoin() throws {
        var samples = noise(seconds: 30)
        for i in samples.indices { samples[i] *= 1 + Float(i) / Float(samples.count) }
        let found = try problems(samples)
        #expect(found.contains { if case .levelJump(let change) = $0 { abs(change - 6) < 1 } else { false } })
    }

    @Test func silenceLoops() throws {
        #expect(try problems([Float](repeating: 0, count: 80_000)) == [])
    }

    @Test func unreadableFilesAreReported() throws {
        #expect(throws: LoopSeamError.fileUnreadable) { try JoinReport.measure(fileAt: folder.file("missing.wav")) }
        let web = try #require(URL(string: "https://example.com/rain.wav"))
        #expect(throws: LoopSeamError.notLocalFile) { try JoinReport.measure(fileAt: web) }
    }
}
