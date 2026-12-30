import AVFAudio
import Foundation
import Testing
@testable import LoopSeam

/// The same random numbers every run.
struct SeededNoise {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed }

    mutating func next() -> Float {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Float(state >> 40) / Float(1 << 23) - 1
    }
}

/// A folder of audio files that goes away with the test.
final class TestFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("LoopSeamTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func file(_ name: String) -> URL { url.appendingPathComponent(name) }

    func write(_ channels: [[Float]], rate: Double = 8000, to name: String = "source.caf") throws -> URL {
        let url = file(name)
        let output = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
            AVNumberOfChannelsKey: channels.count, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = try #require(AVAudioPCMBuffer(
            pcmFormat: output.processingFormat, frameCapacity: AVAudioFrameCount(channels[0].count)
        ))
        buffer.frameLength = buffer.frameCapacity
        for (index, samples) in channels.enumerated() {
            for (i, sample) in samples.enumerated() { buffer.floatChannelData?[index][i] = sample }
        }
        try output.write(from: buffer)
        return url
    }
}

func read(_ url: URL) throws -> [[Float]] {
    let reader = try AudioReader(url)
    let buffer = try reader.read(from: 0, count: reader.length)
    let data = try #require(buffer.floatChannelData)
    return (0..<reader.channels).map { channel in
        (0..<Int(buffer.frameLength)).map { data[channel][$0] }
    }
}

func noise(seconds: Double, rate: Double = 8000, level: Float = 0.2, seed: UInt64 = 1) -> [Float] {
    var source = SeededNoise(seed)
    return (0..<Int(seconds * rate)).map { _ in source.next() * level }
}

func sine(_ frequency: Double, seconds: Double, rate: Double = 8000, level: Float = 0.2) -> [Float] {
    (0..<Int(seconds * rate)).map { level * Float(sin(2 * .pi * frequency * Double($0) / rate)) }
}

func levelOf(_ samples: some Collection<Float>) -> Double {
    decibels(samples.reduce(0.0) { $0 + Double($1 * $1) } / Double(samples.count))
}
