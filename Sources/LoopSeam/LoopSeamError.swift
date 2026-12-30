import Foundation

public enum LoopSeamError: Error, Equatable, Sendable {
    /// Only files on this device can be read or written.
    case notLocalFile
    /// The file is missing, or AVFAudio can't open or read it.
    case fileUnreadable
    /// The file is empty or very short, or it isn't mono or stereo.
    case unsupportedFormat
    /// The length or the crossfade isn't a usable number. A loop has to be at
    /// least twice as long as its crossfade.
    case invalidLength
    /// The recording can't make a loop this long. `longest` is what it can make.
    case recordingTooShort(longest: Duration)
    /// The plan was made from a different file.
    case planMismatch
    /// The output's file extension isn't wav, aiff, caf or m4a.
    case unsupportedOutputType
    /// AAC (m4a) can't hold this sample rate. Use wav, aiff or caf.
    case sampleRateTooHighForAAC
    /// There is already a file at the output, and overwriting wasn't allowed.
    case outputExists
    /// The output is the recording itself.
    case outputIsInput
    /// The output couldn't be written.
    case writeFailed
}
