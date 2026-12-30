import AVFAudio
import Foundation

/// Writes a loop to a file.
public enum LoopExporter {
    /// The file extensions `export` can write.
    public static let supportedExtensions = ["wav", "aiff", "aif", "caf", "m4a"]

    /// Cuts the loop in `plan` from the recording at `source`.
    ///
    /// The format follows the destination's extension: 24-bit PCM for wav, aiff
    /// and caf, or AAC for m4a. The level stays as it is, except when the
    /// crossfade would clip. Then the whole loop gets just enough quieter.
    ///
    /// The file is written next to the destination first and moved into place at
    /// the end, so a failed or canceled export never leaves half a file. Call it
    /// off the main actor.
    ///
    /// - Throws: `LoopSeamError`, or `CancellationError` when the task is canceled.
    public static func export(
        _ plan: LoopPlan, from source: URL, to destination: URL, overwrite: Bool = false
    ) throws {
        guard source.isFileURL, destination.isFileURL else { throw LoopSeamError.notLocalFile }
        let type = destination.pathExtension.lowercased()
        guard supportedExtensions.contains(type) else { throw LoopSeamError.unsupportedOutputType }
        guard !isSameFile(source, destination) else { throw LoopSeamError.outputIsInput }
        let files = FileManager.default
        guard overwrite || !files.fileExists(atPath: destination.path) else { throw LoopSeamError.outputExists }

        let reader = try AudioReader(source)
        guard reader.length == plan.sourceFrames, reader.format.sampleRate == plan.sampleRate,
              plan.start >= 0, plan.fade > 0, plan.length >= 2 * plan.fade,
              plan.start + plan.length + plan.fade <= reader.length
        else { throw LoopSeamError.planMismatch }
        guard type != "m4a" || plan.sampleRate <= 48_000 else { throw LoopSeamError.sampleRateTooHighForAAC }

        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(".loopseam-\(UUID().uuidString).\(type)")
        defer { try? files.removeItem(at: temporary) }
        // The file is finished when its AVAudioFile goes away, so it has to be
        // gone before the move.
        try write(plan, reader: reader, to: temporary, type: type)

        do {
            if files.fileExists(atPath: destination.path) {
                guard overwrite else { throw LoopSeamError.outputExists }
                _ = try files.replaceItemAt(destination, withItemAt: temporary)
            } else {
                try files.moveItem(at: temporary, to: destination)
            }
        } catch let error as LoopSeamError {
            throw error
        } catch {
            throw LoopSeamError.writeFailed
        }
    }

    private static func isSameFile(_ a: URL, _ b: URL) -> Bool {
        if a.standardizedFileURL.resolvingSymlinksInPath() == b.standardizedFileURL.resolvingSymlinksInPath() { return true }
        // Also true on a disk that ignores case, or for a hard link.
        let id = { (url: URL) in try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier }
        guard let first = id(a), let second = id(b) else { return false }
        return first.isEqual(second)
    }

    private static func write(_ plan: LoopPlan, reader: AudioReader, to url: URL, type: String) throws {
        let file: AVAudioFile
        do {
            file = try AVAudioFile(
                forWriting: url,
                settings: settings(type: type, format: reader.format),
                commonFormat: .pcmFormatFloat32,
                interleaved: false
            )
        } catch {
            throw LoopSeamError.writeFailed
        }

        // The sound that followed the loop's end fades out over its start.
        let opening = try reader.read(from: plan.start, count: plan.fade)
        let following = try reader.read(from: plan.start + plan.length, count: plan.fade)
        let peak = crossfade(following, into: opening)
        let gain: Float = peak > 1 ? 0.999 / peak : 1

        func append(_ buffer: AVAudioPCMBuffer) throws {
            if gain != 1, let data = buffer.floatChannelData {
                for channel in 0..<reader.channels {
                    for i in 0..<Int(buffer.frameLength) { data[channel][i] *= gain }
                }
            }
            do { try file.write(from: buffer) } catch { throw LoopSeamError.writeFailed }
        }

        try append(opening)
        var position = plan.start + plan.fade
        let end = plan.start + plan.length
        while position < end {
            try Task.checkCancellation()
            let count = min(AudioReader.chunk, end - position)
            try autoreleasepool { try append(reader.read(from: position, count: count)) }
            position += count
        }
    }

    /// Mixes the two so the level holds steady, and returns the highest peak.
    ///
    /// An equal-power crossfade is right for unrelated sounds, such as two
    /// moments of rain. Sounds that are alike add up to more, or cancel, so the
    /// gain is corrected by how alike the two are.
    static func crossfade(_ outgoing: AVAudioPCMBuffer, into incoming: AVAudioPCMBuffer) -> Float {
        guard let out = outgoing.floatChannelData, let into = incoming.floatChannelData else { return 0 }
        let count = Int(incoming.frameLength)
        let channels = Int(incoming.format.channelCount)

        var (cross, outPower, inPower) = (0.0, 0.0, 0.0)
        for channel in 0..<channels {
            for i in 0..<count {
                let (a, b) = (Double(out[channel][i]), Double(into[channel][i]))
                cross += a * b
                outPower += a * a
                inPower += b * b
            }
        }
        let scale = (outPower * inPower).squareRoot()
        // Sounds that nearly cancel would need a huge boost, so that is limited.
        let likeness = scale > 0 ? Float(max(-0.5, min(1, cross / scale))) : 0

        var peak: Float = 0
        for i in 0..<count {
            let angle = Float(i) / Float(count) * .pi / 2
            let (rise, fall) = (sin(angle), cos(angle))
            let correction = 1 / (1 + 2 * likeness * rise * fall).squareRoot()
            for channel in 0..<channels {
                let mixed = (into[channel][i] * rise + out[channel][i] * fall) * correction
                into[channel][i] = mixed
                peak = max(peak, abs(mixed))
            }
        }
        return peak
    }

    private static func settings(type: String, format: AVAudioFormat) -> [String: Any] {
        var settings: [String: Any] = [
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: Int(format.channelCount)
        ]
        if type == "m4a" {
            settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
            settings[AVEncoderAudioQualityKey] = AVAudioQuality.high.rawValue
        } else {
            settings[AVFormatIDKey] = kAudioFormatLinearPCM
            settings[AVLinearPCMBitDepthKey] = 24
            settings[AVLinearPCMIsFloatKey] = false
            settings[AVLinearPCMIsBigEndianKey] = type == "aiff" || type == "aif"
        }
        return settings
    }
}
