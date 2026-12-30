# LoopSeam

Turn a recording of rain, waves or other steady sound into a seamless loop.

LoopSeam cuts a loop out of a long recording so that its end runs straight into its start: no click, no gap and no dip in the level. It can also tell you whether a file you already have loops cleanly.

```
$ loopseam rain.mp3
Length     1:00:04
On repeat  the sound drops by 39 dB, the level jumps by 17.2 dB
Can make   a loop of up to 59:36

$ loopseam rain.mp3 --minutes 3
Cut from   37:28 to 40:28
On repeat  seamless
Saved      /Users/me/rain loop.m4a
```

It's a Swift package and a command-line tool, with no dependencies.

## How it works

1. **Skip the ends.** Fades and silence at the start and end of the recording are left out.
2. **Find the best cut.** It compares the low, middle and high sounds at both ends of every possible cut, and picks the one where they are most alike and nothing sudden happens.
3. **Join the ends.** It takes a few extra seconds and fades them out over the loop's start. The first frame of the loop is then the one that came right after its last frame in the recording.

A plain linear crossfade makes rain dip by about 3 dB in the middle. LoopSeam's crossfade measures how alike the two sounds are and adjusts to keep the level steady. The rest of the loop is copied as it is.

## Command line

You need a Mac with Swift 6.

```bash
git clone https://github.com/SebbyDevvy/LoopSeam
cd LoopSeam
swift run -c release loopseam ~/Desktop/rain.mp3 --minutes 3
```

| Option | Does |
|---|---|
| `--minutes`, `--seconds` | How long the loop should be. Leave it out to check how the file sounds on repeat |
| `--fade` | The crossfade in seconds. Normally 6, or less for a short loop |
| `-o`, `--output` | Where to save it, as wav, aiff, caf or m4a |
| `--force` | Replaces the output if it exists. The recording itself is never replaced |

Checking a file exits with 0 when it loops seamlessly and 1 when it doesn't, so you can use it in a script.

## In your app

```swift
.package(url: "https://github.com/SebbyDevvy/LoopSeam", from: "0.1.0")
```

```swift
import LoopSeam

let profile = try SoundProfile.analyze(fileAt: recording)
let plan = try LoopPlanner.plan(profile, length: .seconds(180))
try LoopExporter.export(plan, from: recording, to: output)

let join = try JoinReport.measure(fileAt: output)
print(join.isSeamless, join.problems)
```

Analyzing, exporting and measuring read a lot of audio, so call them off the main actor.

- `LoopPlanner.longestLoop(in: profile)` tells you how long a loop can be.
- `SoundProfile` is `Codable`, so you can analyze a recording once and keep the result.
- To play the loop, set `numberOfLoops = -1` on an `AVAudioPlayer`.

`JoinReport` also works as a test that the loops you ship are still clean:

```swift
#expect(try JoinReport.measure(fileAt: rain).isSeamless)
```

## What it can't do

- It isn't for music. It doesn't know about beats or melodies, so a song will jump.
- A steady hum or a held note may wobble during the crossfade.
- A sound you'd recognize, such as one bird call, still comes back every time around. Make the loop longer to hide it.
- The check compares a file with itself and only looks at the join. "Seamless" means no click, drop or sudden change in level there, so listen to it too.
- It doesn't change the loudness. If the crossfade would clip, the whole loop gets just enough quieter.
- An m4a loop is exact in Apple's players. Some others ignore the file's trim information and add up to 23 ms at the end. Use wav for those.
- It supports mono and stereo.

## Requirements

Swift 6. macOS 13, iOS 16 or visionOS 1, or later.

## License

[MIT](LICENSE)
