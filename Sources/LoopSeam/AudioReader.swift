import AVFAudio
import Foundation

/// Reads any stretch of a mono or stereo file, always in full.
final class AudioReader {
    static let chunk: Int64 = 1 << 16

    private let file: AVAudioFile
    var format: AVAudioFormat { file.processingFormat }
    var channels: Int { Int(format.channelCount) }
    let length: Int64

    init(_ url: URL) throws {
        guard url.isFileURL else { throw LoopSeamError.notLocalFile }
        do { file = try AVAudioFile(forReading: url) } catch { throw LoopSeamError.fileUnreadable }
        length = file.length
        let format = file.processingFormat
        guard length > 0, format.sampleRate > 0, (1...2).contains(format.channelCount),
              format.commonFormat == .pcmFormatFloat32, !format.isInterleaved
        else { throw LoopSeamError.unsupportedFormat }
    }

    func read(from start: Int64, count: Int64) throws -> AVAudioPCMBuffer {
        guard start >= 0, count > 0, start + count <= length else { throw LoopSeamError.planMismatch }
        let result = try Self.makeBuffer(format, frames: count)
        guard let to = result.floatChannelData else { throw LoopSeamError.unsupportedFormat }
        if file.framePosition != start { file.framePosition = start }
        // One read can return fewer frames than asked for.
        while Int64(result.frameLength) < count {
            let part = try Self.makeBuffer(format, frames: count - Int64(result.frameLength))
            do { try file.read(into: part) } catch { throw LoopSeamError.fileUnreadable }
            guard part.frameLength > 0, let from = part.floatChannelData else { throw LoopSeamError.fileUnreadable }
            for channel in 0..<channels {
                (to[channel] + Int(result.frameLength)).update(from: from[channel], count: Int(part.frameLength))
            }
            result.frameLength += part.frameLength
        }
        return result
    }

    /// Reads the whole file in order, one piece at a time.
    func forEachChunk(of size: Int64 = chunk, _ body: (AVAudioPCMBuffer) throws -> Void) throws {
        var start: Int64 = 0
        while start < length {
            try Task.checkCancellation()
            let count = min(size, length - start)
            try autoreleasepool { try body(read(from: start, count: count)) }
            start += count
        }
    }

    static func makeBuffer(_ format: AVAudioFormat, frames: Int64) throws -> AVAudioPCMBuffer {
        guard let capacity = AVAudioFrameCount(exactly: frames),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity)
        else { throw LoopSeamError.unsupportedFormat }
        return buffer
    }
}

/// Decibels for a mean square, with a floor so silence stays a number.
func decibels(_ meanSquare: Double) -> Double {
    max(-120, 10 * log10(max(meanSquare, 1e-12)))
}

/// The value a share of the way through the sorted list.
func percentile(_ values: [Double], _ share: Double) -> Double {
    guard !values.isEmpty else { return 0 }
    let sorted = values.sorted()
    return sorted[Int((Double(sorted.count - 1) * share).rounded())]
}

extension Duration {
    var inSeconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }

    init(frames: Int64, at sampleRate: Double) {
        self = .seconds(Double(frames) / sampleRate)
    }
}
