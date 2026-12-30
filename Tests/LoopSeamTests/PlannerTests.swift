import Foundation
import Testing
@testable import LoopSeam

struct PlannerTests {
    let folder: TestFolder
    init() throws { folder = try TestFolder() }

    @Test func aPlanHasTheLengthAskedForAndFitsTheRecording() throws {
        let profile = try SoundProfile.analyze(fileAt: folder.write([noise(seconds: 40)]))
        let plan = try LoopPlanner.plan(profile, length: .seconds(12.345), fade: .seconds(2))
        #expect(plan.length == 98_760)
        #expect(plan.fade == 16_000)
        #expect(plan.start >= 0)
        #expect(plan.start + plan.length + plan.fade <= plan.sourceFrames)
    }

    @Test func fadesAtTheEndsAreLeftOut() throws {
        var samples = noise(seconds: 40)
        for i in 0..<40_000 {
            samples[i] *= Float(i) / 40_000
            samples[samples.count - 1 - i] *= Float(i) / 40_000
        }
        let source = try folder.write([samples])
        let plan = try LoopPlanner.plan(SoundProfile.analyze(fileAt: source), length: .seconds(20), fade: .seconds(3))
        // The recording is at its usual level from second 5 to second 35.
        #expect(plan.startTime.inSeconds > 3)
        #expect((plan.startTime + plan.duration + plan.fadeDuration).inSeconds < 37)
    }

    @Test func aSuddenSoundIsKeptOutOfTheCrossfade() throws {
        var samples = noise(seconds: 30)
        // Loud from second 2 to 3, where the simplest cut would put the fade.
        for i in 16_000..<24_000 { samples[i] *= 4 }
        let source = try folder.write([samples])
        let plan = try LoopPlanner.plan(SoundProfile.analyze(fileAt: source), length: .seconds(15), fade: .seconds(3))
        let (start, fade) = (plan.startTime.inSeconds, plan.fadeDuration.inSeconds)
        #expect(start >= 2.9 || start + fade <= 2.1)
    }

    @Test func bothEndsOfTheCutSoundAlike() throws {
        // The level swells and falls every 7 seconds, so a good 10 second cut
        // has to find two moments that match.
        var samples = noise(seconds: 60)
        for i in samples.indices { samples[i] *= Float(0.55 + 0.45 * sin(2 * .pi * Double(i) / 8000 / 7)) }
        let source = try folder.write([samples])
        let plan = try LoopPlanner.plan(SoundProfile.analyze(fileAt: source), length: .seconds(10), fade: .seconds(0.5))
        let head = samples[Int(plan.start)..<Int(plan.start + plan.fade)]
        let tail = samples[Int(plan.start + plan.length)..<Int(plan.start + plan.length + plan.fade)]
        #expect(abs(levelOf(head) - levelOf(tail)) < 1.5)
    }

    @Test func tooLongIsRefusedWithTheLongestThatWorks() throws {
        let profile = try SoundProfile.analyze(fileAt: folder.write([noise(seconds: 20)]))
        let longest = LoopPlanner.longestLoop(in: profile, fade: .seconds(2))
        #expect(throws: LoopSeamError.recordingTooShort(longest: longest)) {
            try LoopPlanner.plan(profile, length: .seconds(19), fade: .seconds(2))
        }
        #expect(try LoopPlanner.plan(profile, length: longest, fade: .seconds(2)).duration == longest)
    }

    @Test func withoutALengthItUsesWhatTheRecordingAllows() throws {
        let profile = try SoundProfile.analyze(fileAt: folder.write([noise(seconds: 20)]))
        let plan = try LoopPlanner.plan(profile)
        #expect(plan.duration == LoopPlanner.longestLoop(in: profile))
    }

    @Test(arguments: [0.0, -1, 1e9]) func badLengthsAreRefused(_ seconds: Double) throws {
        let profile = try SoundProfile.analyze(fileAt: folder.write([noise(seconds: 5)]))
        #expect(throws: LoopSeamError.invalidLength) { try LoopPlanner.plan(profile, length: .seconds(seconds)) }
    }

    @Test func aFadeLongerThanHalfTheLoopIsRefused() throws {
        let profile = try SoundProfile.analyze(fileAt: folder.write([noise(seconds: 20)]))
        #expect(throws: LoopSeamError.invalidLength) {
            try LoopPlanner.plan(profile, length: .seconds(4), fade: .seconds(3))
        }
    }

    @Test func silenceAndVeryShortFilesDoNotCrash() throws {
        let silent = try SoundProfile.analyze(fileAt: folder.write([[Float](repeating: 0, count: 80_000)]))
        #expect(try LoopPlanner.plan(silent, length: .seconds(5)).length == 40_000)
        let short = try folder.write([noise(seconds: 0.05)], to: "short.caf")
        #expect(throws: LoopSeamError.unsupportedFormat) { try SoundProfile.analyze(fileAt: short) }
    }
}
