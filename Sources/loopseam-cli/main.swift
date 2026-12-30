import Foundation
import LoopSeam

let usage = """
    Turn a recording of rain, waves or other steady sound into a seamless loop.

    usage: loopseam <file>                       check how it sounds on repeat
           loopseam <file> --minutes <n> [options]

    options:
      --minutes <n>     how long the loop should be, such as 3 or 1.5
      --seconds <n>     the same, in seconds
      --fade <n>        the crossfade in seconds
                        (default: 6, or less for a short loop)
      -o, --output <file>
                        where to save it: wav, aiff, caf or m4a
                        (default: next to the recording, as "<name> loop.m4a")
      --force           replace the output if it exists
      -h, --help        show this help
    """

/// Exit codes: 1 when the job can't be done or the file doesn't loop
/// seamlessly, 2 when the command is wrong.
func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("loopseam: \(message)\n".utf8))
    exit(code)
}

/// Rounded down, so a length shown as possible can be asked for.
func clock(_ duration: Duration) -> String {
    let seconds = Int(duration.components.seconds)
    let (hours, minutes) = (seconds / 3600, seconds / 60 % 60)
    let rest = String(format: "%02d", seconds % 60)
    return hours > 0 ? "\(hours):\(String(format: "%02d", minutes)):\(rest)" : "\(minutes):\(rest)"
}

func explain(_ error: any Error, input: URL, output: URL) -> String {
    switch error as? LoopSeamError {
    case .fileUnreadable, .notLocalFile: "can't read \(input.path)"
    case .unsupportedFormat: "\(input.lastPathComponent) is empty or too short, or isn't mono or stereo"
    case .invalidLength: "the loop has to be at least twice as long as its crossfade"
    case .recordingTooShort(let longest):
        "\(input.lastPathComponent) can make a loop of up to \(clock(longest)) with this crossfade"
    case .planMismatch: "\(input.lastPathComponent) changed while it was being read"
    case .unsupportedOutputType: "the output has to end in .wav, .aiff, .caf or .m4a"
    case .sampleRateTooHighForAAC: "m4a can't hold this sample rate; save it as wav, aiff or caf with --output"
    case .outputExists: "\(output.path) already exists; add --force to replace it"
    case .outputIsInput: "the output is the recording itself; choose another name"
    case .writeFailed: "can't write \(output.path)"
    case nil: error.localizedDescription
    }
}

func describe(_ join: JoinReport) -> String {
    guard !join.isSeamless else { return "seamless" }
    return join.problems.map { problem in
        switch problem {
        case .click: "it clicks"
        case .levelJump(let change): String(format: "the level jumps by %.1f dB", change)
        case .drop(let depth): String(format: "the sound drops by %.0f dB", depth)
        }
    }.joined(separator: ", ")
}

// MARK: - Arguments

var input: String?
var output: String?
var length: Duration?
var fade: Duration?
var overwrite = false

var arguments = Array(CommandLine.arguments.dropFirst())
@MainActor func value(for option: String) -> String {
    guard !arguments.isEmpty else { fail("\(option) needs a value", code: 2) }
    return arguments.removeFirst()
}
@MainActor func duration(for option: String, unit: Double = 1) -> Duration {
    let text = value(for: option)
    guard let number = Double(text), number > 0, number * unit <= 604_800 else {
        fail("\(option) needs a number above 0, not \"\(text)\"", code: 2)
    }
    return .seconds(number * unit)
}

var onlyFiles = false
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    switch argument {
    case _ where onlyFiles || !argument.hasPrefix("-"):
        guard input == nil else { fail("one file at a time, please", code: 2) }
        input = argument
    case "--": onlyFiles = true
    case "-h", "--help": print(usage); exit(0)
    case "--minutes": length = duration(for: argument, unit: 60)
    case "--seconds": length = duration(for: argument)
    case "--fade": fade = duration(for: argument)
    case "-o", "--output": output = value(for: argument)
    case "--force": overwrite = true
    default: fail("unknown option \(argument)\n\n\(usage)", code: 2)
    }
}
guard let input else { fail("which file?\n\n\(usage)", code: 2) }
if length == nil, output != nil || fade != nil {
    fail("add --minutes or --seconds to say how long the loop should be", code: 2)
}

// MARK: - Work

let source = URL(fileURLWithPath: input)
let destination = output.map { URL(fileURLWithPath: $0) }
    ?? source.deletingLastPathComponent()
        .appendingPathComponent("\(source.deletingPathExtension().lastPathComponent) loop.m4a")

do {
    guard let length else {
        let join = try JoinReport.measure(fileAt: source)
        let profile = try SoundProfile.analyze(fileAt: source)
        print("Length     \(clock(profile.duration))")
        print("On repeat  \(describe(join))")
        if !join.isSeamless {
            print("Can make   a loop of up to \(clock(LoopPlanner.longestLoop(in: profile)))")
        }
        exit(join.isSeamless ? 0 : 1)
    }

    let profile = try SoundProfile.analyze(fileAt: source)
    let plan = try LoopPlanner.plan(profile, length: length, fade: fade)
    try LoopExporter.export(plan, from: source, to: destination, overwrite: overwrite)
    print("Cut from   \(clock(plan.startTime)) to \(clock(plan.startTime + plan.duration))")
    print("On repeat  \(describe(try JoinReport.measure(fileAt: destination)))")
    print("Saved      \(destination.path)")
} catch {
    fail(explain(error, input: source, output: destination))
}
