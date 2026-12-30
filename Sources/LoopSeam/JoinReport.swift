import AVFAudio
import Foundation

/// What happens where a file's end meets its start when it repeats.
public struct JoinReport: Sendable, Equatable {
    public enum Problem: Sendable, Equatable {
        /// The waveform jumps, which is heard as a click.
        case click
        /// The level changes suddenly, by this many dB.
        case levelJump(Double)
        /// The sound drops away around the join, this many dB below the
        /// file's own quiet moments. Usually a fade-in, fade-out or silence.
        case drop(Double)
    }

    /// The jump at the join, compared with the sharpest change within a second
    /// of it. 1 is as sharp as the sound itself gets.
    public let sharpness: Double
    /// How much the level changes across the join, in dB.
    public let levelChange: Double
    public let problems: [Problem]

    public var isSeamless: Bool { problems.isEmpty }

    /// Measures how the file at `url` would sound on repeat. It decodes the
    /// whole file, so call it off the main actor.
    ///
    /// The file is compared with itself: a change that is normal in ocean waves
    /// can be a problem in steady rain. It can't hear a melody or rhythm break.
    ///
    /// - Throws: `LoopSeamError`, or `CancellationError` when the task is canceled.
    public static func measure(fileAt url: URL) throws -> JoinReport {
        let reader = try AudioReader(url)
        guard reader.length >= 256 else { throw LoopSeamError.unsupportedFormat }
        let rate = reader.format.sampleRate
        // 250 ms, or less so a short file still has enough windows to compare.
        let window = max(1, min(Int64(rate / 4), reader.length / 16))
        let edge = 4 * window

        var levels: [Double] = []
        try reader.forEachChunk(of: max(1, AudioReader.chunk / window) * window) { buffer in
            var start = 0
            while start + Int(window) <= Int(buffer.frameLength) {
                levels.append(level(buffer, from: start, count: Int(window)))
                start += Int(window)
            }
        }
        // The middle of the file shows what is normal for it.
        let margin = levels.count / 10
        let middle = Array(levels[margin..<levels.count - margin])
        let changes = zip(middle, middle.dropFirst()).map { abs($0 - $1) }

        let head = try reader.read(from: 0, count: edge)
        let tail = try reader.read(from: reader.length - edge, count: edge)
        let nearby = (0..<4).flatMap { index in
            [head, tail].map { level($0, from: index * Int(window), count: Int(window)) }
        }
        let change = abs(
            level(head, from: 0, count: Int(window)) - level(tail, from: 3 * Int(window), count: Int(window))
        )
        let sharpness = sharpness(from: tail, to: head)
        let drop = percentile(middle, 0.05) - (nearby.min() ?? 0)

        var problems: [Problem] = []
        if sharpness > 1.5 { problems.append(.click) }
        if drop > 3 { problems.append(.drop(drop)) }
        if change > max(1.5, percentile(changes, 0.99)) { problems.append(.levelJump(change)) }
        return JoinReport(sharpness: sharpness, levelChange: change, problems: problems)
    }

    private static func level(_ buffer: AVAudioPCMBuffer, from start: Int, count: Int) -> Double {
        guard let data = buffer.floatChannelData else { return -120 }
        let channels = Int(buffer.format.channelCount)
        var sum: Float = 0
        for channel in 0..<channels {
            for i in start..<start + count { sum += data[channel][i] * data[channel][i] }
        }
        return decibels(Double(sum) / Double(count * channels))
    }

    /// Compares how sharply the waveform bends at the join with the sharpest
    /// bend on either side of it.
    private static func sharpness(from tail: AVAudioPCMBuffer, to head: AVAudioPCMBuffer) -> Double {
        guard let before = tail.floatChannelData, let after = head.floatChannelData else { return 0 }
        let count = Int(tail.frameLength)
        func bend(_ a: Float, _ b: Float, _ c: Float) -> Float { abs(a - 2 * b + c) }

        var worst = 0.0
        for channel in 0..<Int(tail.format.channelCount) {
            let (x, y) = (before[channel], after[channel])
            var usual: Float = 0
            for i in 2..<count {
                usual = max(usual, bend(x[i - 2], x[i - 1], x[i]), bend(y[i - 2], y[i - 1], y[i]))
            }
            let join = max(bend(x[count - 2], x[count - 1], y[0]), bend(x[count - 1], y[0], y[1]))
            // Below 16-bit resolution there is nothing to hear.
            guard join > 1 / 32_768 else { continue }
            worst = max(worst, Double(join / max(usual, 1 / 32_768)))
        }
        return worst
    }
}
