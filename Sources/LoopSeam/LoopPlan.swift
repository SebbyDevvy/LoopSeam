import Foundation

/// Which part of a recording becomes the loop.
///
/// The loop is `length` frames long but uses `length + fade` frames of the
/// recording. The extra frames at the end are faded into the start, so the
/// loop's first frame is the one that came right after its last.
public struct LoopPlan: Sendable, Equatable, Codable {
    public let sampleRate: Double
    /// The length of the recording the plan was made from.
    public let sourceFrames: Int64
    /// The first frame used.
    public let start: Int64
    /// The length of the finished loop.
    public let length: Int64
    /// The length of the crossfade at the start of the loop.
    public let fade: Int64

    public var duration: Duration { Duration(frames: length, at: sampleRate) }
    /// Where in the recording the loop starts.
    public var startTime: Duration { Duration(frames: start, at: sampleRate) }
    public var fadeDuration: Duration { Duration(frames: fade, at: sampleRate) }
}

public enum LoopPlanner {
    /// The crossfade used when you don't choose one, if the recording has room.
    public static let defaultFade: Duration = .seconds(6)
    /// The loop length used when you don't choose one, if the recording has room.
    public static let defaultLength: Duration = .seconds(180)

    /// The longest loop this recording can make.
    public static func longestLoop(in profile: SoundProfile, fade: Duration? = nil) -> Duration {
        let fade = fadeFrames(fade, in: profile)
        return Duration(frames: max(0, profile.usableFrames - fade), at: profile.sampleRate)
    }

    /// Finds the best place in the recording to cut a loop of this length.
    ///
    /// It compares the sound at both ends of every possible cut, and picks the
    /// one where the two are most alike and nothing sudden happens.
    ///
    /// - Parameters:
    ///   - length: the loop's length. Without one, 3 minutes or as long as the
    ///     recording allows.
    ///   - fade: the crossfade's length. Without one, 6 seconds, or less for a
    ///     short loop or recording.
    /// - Throws: `LoopSeamError.recordingTooShort` or `.invalidLength`.
    public static func plan(
        _ profile: SoundProfile, length: Duration? = nil, fade: Duration? = nil
    ) throws -> LoopPlan {
        let rate = profile.sampleRate
        for value in [length, fade].compactMap({ $0?.inSeconds }) {
            // The limit keeps frame counts well inside Int64.
            guard value > 0, value <= 604_800 else { throw LoopSeamError.invalidLength }
        }
        var fadeFrames = fadeFrames(fade, in: profile)
        let loop: Int64
        if let length {
            loop = Int64((length.inSeconds * rate).rounded())
            if fade == nil { fadeFrames = min(fadeFrames, loop / 4) }
        } else {
            loop = min(Int64(defaultLength.inSeconds * rate), profile.usableFrames - fadeFrames)
        }
        guard loop + fadeFrames <= profile.usableFrames else {
            throw LoopSeamError.recordingTooShort(
                longest: Duration(frames: max(0, profile.usableFrames - fadeFrames), at: rate)
            )
        }
        guard fadeFrames > 0, loop >= 2 * fadeFrames else { throw LoopSeamError.invalidLength }

        return LoopPlan(
            sampleRate: rate,
            sourceFrames: profile.totalFrames,
            start: bestStart(profile, loop: loop, fade: fadeFrames),
            length: loop,
            fade: fadeFrames
        )
    }

    private static func fadeFrames(_ fade: Duration?, in profile: SoundProfile) -> Int64 {
        if let fade { return Int64((max(0, min(fade.inSeconds, 604_800)) * profile.sampleRate).rounded()) }
        return min(Int64(defaultFade.inSeconds * profile.sampleRate), profile.usableFrames / 5)
    }

    private static func bestStart(_ profile: SoundProfile, loop: Int64, fade: Int64) -> Int64 {
        let window = profile.window
        let usable = profile.usable
        let first = Int64(usable.lowerBound) * window
        let lastStart = first + profile.usableFrames - loop - fade
        let steps = Int(max(1, fade / window))
        let distance = Int(loop / window)

        // Very quiet bands can't be heard under the others, so a difference
        // there doesn't count.
        let floor = percentile(profile.levels, 0.5) - 40
        let bands = profile.bands.map { $0.map { max($0, floor) } }
        let usual = percentile(profile.levels, 0.5)

        var best = (cost: Double.infinity, start: first)
        for index in usable.lowerBound...Int(lastStart / window) {
            let start = Int64(index) * window
            guard start >= first, start <= lastStart else { continue }
            var cost = 0.0
            for step in 0..<steps {
                let head = index + step
                let tail = min(head + distance, profile.levels.count - 1)
                for band in bands { cost += abs(band[head] - band[tail]) }
                // A sudden sound is worse inside the fade than elsewhere.
                cost += max(0, abs(profile.levels[head] - usual) - 3)
                cost += max(0, abs(profile.levels[tail] - usual) - 3)
                if cost >= best.cost { break }
            }
            if cost < best.cost { best = (cost, start) }
        }
        return best.start
    }
}
