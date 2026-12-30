import AVFAudio
import Foundation

/// How a recording's level changes over time, in low, middle and high sounds.
///
/// Analyze a recording once, then plan as many loops from it as you like.
public struct SoundProfile: Sendable, Equatable, Codable {
    public let sampleRate: Double
    public let totalFrames: Int64
    /// Frames in each measured window, about 100 ms.
    let window: Int64
    /// The level of each window in dB, all sound together.
    let levels: [Double]
    /// The same for sounds below 300 Hz, up to 3 kHz, and above.
    let bands: [[Double]]

    public var duration: Duration { Duration(frames: totalFrames, at: sampleRate) }

    /// Measures the recording at `url`. It decodes the whole file, so call it
    /// off the main actor.
    ///
    /// - Throws: `LoopSeamError`, or `CancellationError` when the task is canceled.
    public static func analyze(fileAt url: URL) throws -> SoundProfile {
        let reader = try AudioReader(url)
        let rate = reader.format.sampleRate
        let window = max(1, Int64((rate / 10).rounded()))
        let channels = reader.channels
        let lowPole = Float(1 - exp(-2 * Double.pi * 300 / rate))
        let midPole = Float(1 - exp(-2 * Double.pi * min(3000, rate / 3) / rate))

        var states = [(low: Float, mid: Float)](repeating: (0, 0), count: channels)
        var levels: [Double] = []
        var bands: [[Double]] = [[], [], []]
        // Whole windows per chunk, so a window never spans two chunks.
        try reader.forEachChunk(of: max(1, AudioReader.chunk / window) * window) { buffer in
            guard let data = buffer.floatChannelData else { throw LoopSeamError.unsupportedFormat }
            let frames = Int(buffer.frameLength)
            var start = 0
            // A partial window at the very end is left out.
            while start + Int(window) <= frames {
                var sums = (all: Float(0), low: Float(0), mid: Float(0), high: Float(0))
                for channel in 0..<channels {
                    var (low, mid) = states[channel]
                    for i in start..<start + Int(window) {
                        let x = data[channel][i]
                        low += lowPole * (x - low)
                        mid += midPole * (x - mid)
                        sums.all += x * x
                        sums.low += low * low
                        sums.mid += (mid - low) * (mid - low)
                        sums.high += (x - mid) * (x - mid)
                    }
                    states[channel] = (low, mid)
                }
                let count = Double(Int(window) * channels)
                levels.append(decibels(Double(sums.all) / count))
                bands[0].append(decibels(Double(sums.low) / count))
                bands[1].append(decibels(Double(sums.mid) / count))
                bands[2].append(decibels(Double(sums.high) / count))
                start += Int(window)
            }
        }
        guard !levels.isEmpty else { throw LoopSeamError.unsupportedFormat }
        return SoundProfile(
            sampleRate: rate, totalFrames: reader.length, window: window, levels: levels, bands: bands
        )
    }

    /// The windows left after dropping a fade or silence at each end: from the
    /// first to the last window within 3 dB of the usual level.
    var usable: Range<Int> {
        let limit = percentile(levels, 0.5) - 3
        guard let first = levels.firstIndex(where: { $0 >= limit }),
              let last = levels.lastIndex(where: { $0 >= limit })
        else { return 0..<levels.count }
        return first..<last + 1
    }

    var usableFrames: Int64 { Int64(usable.count) * window }
}
