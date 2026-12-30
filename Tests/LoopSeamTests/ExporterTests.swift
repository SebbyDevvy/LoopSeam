import Foundation
import Testing
@testable import LoopSeam

struct ExporterTests {
    let folder: TestFolder
    init() throws { folder = try TestFolder() }

    private func loop(
        _ channels: [[Float]], seconds: Double, fade: Double, rate: Double = 8000, as name: String = "loop.wav"
    ) throws -> (plan: LoopPlan, url: URL) {
        let source = try folder.write(channels, rate: rate)
        let plan = try LoopPlanner.plan(
            SoundProfile.analyze(fileAt: source), length: .seconds(seconds), fade: .seconds(fade)
        )
        try LoopExporter.export(plan, from: source, to: folder.file(name))
        return (plan, folder.file(name))
    }

    @Test func theStartContinuesFromTheEnd() throws {
        let samples = noise(seconds: 20)
        let (plan, url) = try loop([samples], seconds: 10, fade: 2)
        let result = try read(url)[0]
        let (start, length, fade) = (Int(plan.start), Int(plan.length), Int(plan.fade))
        #expect(result.count == length)
        // The first frame is the one that followed the last in the recording.
        #expect(abs(result[0] - samples[start + length]) < 0.001)
        #expect(abs(result[length - 1] - samples[start + length - 1]) < 0.001)
        // After the crossfade it is the recording itself.
        let unchanged = (fade..<length).allSatisfy { abs(result[$0] - samples[start + $0]) < 0.001 }
        #expect(unchanged)
    }

    @Test func unrelatedSoundKeepsItsLevelInTheCrossfade() throws {
        let (plan, url) = try loop([noise(seconds: 40)], seconds: 20, fade: 4)
        let result = try read(url)[0]
        let usual = levelOf(result[Int(plan.fade)...])
        for step in 0..<8 {
            let part = result[step * 4000..<(step + 1) * 4000]
            #expect(abs(levelOf(part) - usual) < 0.5)
        }
    }

    @Test func soundThatRepeatsExactlyDoesNotGetLouder() throws {
        // A loop of whole cycles, so both ends of the crossfade are the same.
        let (plan, url) = try loop([sine(100, seconds: 40)], seconds: 20, fade: 4)
        let result = try read(url)[0]
        let middle = result[Int(plan.fade) / 2 - 400..<Int(plan.fade) / 2 + 400]
        #expect(abs(levelOf(middle) - levelOf(result[Int(plan.fade)...])) < 0.1)
    }

    @Test func aLoudCrossfadeIsTurnedDownInsteadOfClipping() throws {
        // Square-ish noise at full scale, so a sum of two goes over it.
        let samples = noise(seconds: 20, level: 1).map { $0 < 0 ? Float(-0.98) : 0.98 }
        let (_, url) = try loop([samples], seconds: 10, fade: 2)
        let result = try read(url)[0]
        #expect((result.map(abs).max() ?? 0) <= 1)
        // Clipping would show as many frames at the very top.
        #expect(result.filter { abs($0) > 0.9985 }.count < result.count / 100)
        #expect(try JoinReport.measure(fileAt: url).isSeamless)
    }

    @Test func stereoChannelsStayApart() throws {
        let (left, right) = (noise(seconds: 20, seed: 1), noise(seconds: 20, level: 0.05, seed: 2))
        let (plan, url) = try loop([left, right], seconds: 10, fade: 2)
        let result = try read(url)
        #expect(result.count == 2)
        let frame = Int(plan.length) / 2
        #expect(abs(result[0][frame] - left[Int(plan.start) + frame]) < 0.001)
        #expect(abs(result[1][frame] - right[Int(plan.start) + frame]) < 0.001)
    }

    @Test(arguments: ["wav", "aiff", "aif", "caf", "m4a"]) func everyFormatIsExactAndSeamless(_ type: String) throws {
        let samples = [noise(seconds: 12, rate: 44_100, seed: 3), noise(seconds: 12, rate: 44_100, seed: 4)]
        let (plan, url) = try loop(samples, seconds: 5.5, fade: 1, rate: 44_100, as: "loop.\(type)")
        #expect(try AudioReader(url).length == plan.length)
        #expect(try JoinReport.measure(fileAt: url).problems == [])
    }

    @Test func aHighSampleRateNeedsAnUncompressedFormat() throws {
        let samples = [noise(seconds: 6, rate: 96_000)]
        #expect(throws: LoopSeamError.sampleRateTooHighForAAC) {
            try loop(samples, seconds: 3, fade: 0.5, rate: 96_000, as: "loop.m4a")
        }
        _ = try loop(samples, seconds: 3, fade: 0.5, rate: 96_000, as: "loop.wav")
    }

    @Test func filesAreNeverReplacedByAccident() throws {
        let source = try folder.write([noise(seconds: 10)])
        let plan = try LoopPlanner.plan(SoundProfile.analyze(fileAt: source), length: .seconds(4))
        let output = folder.file("loop.wav")
        try Data("keep".utf8).write(to: output)
        #expect(throws: LoopSeamError.outputExists) { try LoopExporter.export(plan, from: source, to: output) }
        #expect(try Data(contentsOf: output) == Data("keep".utf8))
        #expect(throws: LoopSeamError.outputIsInput) {
            try LoopExporter.export(plan, from: source, to: source, overwrite: true)
        }
        #expect(throws: LoopSeamError.unsupportedOutputType) {
            try LoopExporter.export(plan, from: source, to: folder.file("loop.mp3"))
        }
        try LoopExporter.export(plan, from: source, to: output, overwrite: true)
        #expect(try AudioReader(output).length == plan.length)
        // Nothing temporary is left behind.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path).sorted() == ["loop.wav", "source.caf"])
    }

    @Test func aPlanFromAnotherFileIsRefused() throws {
        let plan = try LoopPlanner.plan(
            SoundProfile.analyze(fileAt: folder.write([noise(seconds: 10)])), length: .seconds(4)
        )
        let other = try folder.write([noise(seconds: 9)], to: "other.caf")
        #expect(throws: LoopSeamError.planMismatch) {
            try LoopExporter.export(plan, from: other, to: folder.file("loop.wav"))
        }
    }
}
