// Run by tool/ci/mac_media.test.mjs with the app's own Scribe.swift and CallRecorder.swift (apple/): a recorded voice
// opened in the mixer, and the time someone missed in the file they are recorded to.
import AVFoundation
import FlutterMacOS

/// The call's picture is not looked at here.
final class CallVideo {
  static let shared = CallVideo()
  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) -> Bool { false }
}

/// Ends the program, and with it the test, where something is not as it should be.
func check(_ ok: Bool, _ what: String) {
  if ok { return }
  print("NOT SO: \(what)")
  exit(1)
}

@main
enum Voice {
  static func main() throws {
    let args = CommandLine.arguments
    switch args[1] {
    case "make": try make(minutes: Int(args[2])!, folder: args[3])
    case "open": try open(path: args[2], track: Int(args[3])!, out: args[4])
    case "same": try same(folder: args[2])
    case "missed": try missed(folder: args[2])
    default: fatalError("no \(args[1])")
    }
  }

  static func perf(_ what: String, _ n: Int64, _ unit: String) { print("PERF|media1|\(what)|\(n)|\(unit)") }

  /// A hum that comes and goes, no two seconds alike, as the samples of a recorded voice.
  static func hum(seconds: Int, voice: Int, each: (Data) throws -> Void) rethrows {
    var phase = 0.0
    for second in 0..<seconds {
      let step = 2 * Double.pi * Double(110 + (second * 37 + voice * 53) % 700) / 48000, loud = Double((second * 7919) % 20000)
      let pcm = (0..<48000).map { _ -> Int16 in phase += step; return Int16(sin(phase) * loud) }
      try each(pcm.withUnsafeBytes { Data($0) })
    }
  }

  /// A recording of two voices, one of a minute and one of [minutes], made as the app makes one (call.mp4); and a minute
  /// and a half of a voice as a sound file nothing has been left out of (whole.wav: a recording's own AAC is not read
  /// alike twice, a sample in a few thousand comes out one higher or lower).
  static func make(minutes: Int, folder: String) throws {
    var inputs: [String] = []
    for (voice, long) in [1, minutes].enumerated() {
      let path = "\(folder)/\(voice).pcm"
      FileManager.default.createFile(atPath: path, contents: nil)
      let file = FileHandle(forWritingAtPath: path)!
      try hum(seconds: long * 60, voice: voice) { try file.write(contentsOf: $0) }
      try file.close()
      inputs.append(path)
    }
    let made = CallRecorder.mux(inputs: inputs, out: "\(folder)/call.mp4")
    check(made.error == nil, made.error ?? "")
    var pcm = Data()
    hum(seconds: 90, voice: 2) { pcm += $0 }
    func le(_ n: Int, _ bytes: Int) -> Data { Data((0..<bytes).map { UInt8(n >> ($0 * 8) & 0xFF) }) }
    var wav = Data("RIFF".utf8) + le(36 + pcm.count, 4) + Data("WAVEfmt ".utf8) + le(16, 4)
    wav += le(1, 2) + le(1, 2) + le(48000, 4) + le(96000, 4) + le(2, 2) + le(16, 2) + Data("data".utf8) + le(pcm.count, 4)
    try (wav + pcm).write(to: URL(fileURLWithPath: "\(folder)/whole.wav"))
  }

  /// What `ghost/scribe` answers to `decode`, asked as lib/voice/recording_playback.dart asks it.
  static func decode(_ arguments: [String: Any]) -> Any? {
    Scribe.shared.register(messenger: NoMessenger())
    var answer: Any??
    FlutterMethodChannel.handlers["ghost/scribe"]!(FlutterMethodCall("decode", arguments)) { answer = .some($0) }
    while answer == nil { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01)) }
    return answer!
  }

  /// The most memory this program has had, and what it has now.
  static func memory() -> (most: Int64, now: Int64) {
    var info = rusage_info_v4()
    _ = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
    }
    return (Int64(info.ri_lifetime_max_phys_footprint), Int64(info.ri_phys_footprint))
  }

  /// Says how much more memory than before there was at most while a voice was read out of a recording for the mixer.
  static func open(path: String, track: Int, out: String) throws {
    // Once first for what the system's own reader takes, whatever is read.
    _ = decode(["path": path, "track": 9, "out": out])
    let before = memory().now
    let answer = decode(["path": path, "track": track, "out": out]) as? [String: Any]
    let most = memory().most - before
    let size = try FileManager.default.attributesOfItem(atPath: out)[.size] as! Int
    check(answer?["rate"] as? Int == 48000 && answer?["channels"] as? Int == 1 && answer?["samples"] as? Int == size / 2, "\(answer ?? [:]) of \(size) bytes")
    print(most)
  }

  /// A track of [path] as it was read while it was held whole, to hold it to.
  static func whole(path: String, track: Int, rate: Int) throws -> [Int16] {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: asset.tracks(withMediaType: .audio)[track], outputSettings: [
      AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
    ])
    reader.add(output)
    check(reader.startReading(), "a voice that can be read")
    var samples: [Int16] = []
    while let buffer = output.copyNextSampleBuffer() {
      guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
      let n = CMBlockBufferGetDataLength(block)
      var chunk = [Int16](repeating: 0, count: n / 2)
      chunk.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n, destination: $0.baseAddress!) }
      samples.append(contentsOf: chunk)
    }
    return samples
  }

  /// The samples are what they were, for the mixer and for speech, and a voice that can't be read leaves no file.
  static func same(folder: String) throws {
    let wav = "\(folder)/whole.wav", call = "\(folder)/call.mp4", out = "\(folder)/same.raw", none = "\(folder)/none.raw"
    func opened(_ path: String, _ track: Int) throws -> Data {
      let answer = decode(["path": path, "track": track, "out": out]) as? [String: Any]
      let made = try Data(contentsOf: URL(fileURLWithPath: out))
      check(answer?["rate"] as? Int == 48000 && answer?["channels"] as? Int == 1 && answer?["samples"] as? Int == made.count / 2, "the answer: \(answer ?? [:])")
      return made
    }
    // The longer one first: nothing of it is left behind the shorter.
    for (track, minutes) in [(1, 12), (0, 1)] {
      let made = try opened(call, track), was = try whole(path: call, track: track, rate: 48000)
      check(made.count == was.count * 2 && abs(was.count - minutes * 60 * 48000) < 4800, "\(made.count) bytes of voice \(track), not \(was.count * 2)")
      let most = made.withUnsafeBytes { zip($0.bindMemory(to: Int16.self), was).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) } }
      check(most <= 1 && was.contains { abs(Int($0)) > 10000 }, "voice \(track) of the recording: a sample \(most) off")
    }
    let made = try opened(wav, 0)
    check(try Data(contentsOf: URL(fileURLWithPath: wav)).dropFirst(44) == made, "every sample of a voice nothing was left out of")
    let speech = try Scribe.decode(path: wav, track: 0), was = try whole(path: wav, track: 0, rate: 16000)
    check(speech.count == was.count && speech.count > 89 * 16000, "\(speech.count) samples for speech, not \(was.count)")
    // The system's own change to 16 kHz comes out otherwise in a sample or two where its buffers meet, each time anew.
    let other = zip(speech, was).filter { $0 != $1 }.count
    check(other < was.count / 1000, "the voice for speech, but for \(other) samples")
    for (path, track, why) in [(call, 9, "no track 9"), ("\(folder)/none.mp4", 0, "no track 0")] {
      let error = decode(["path": path, "track": track, "out": none]) as? FlutterError
      check(error?.code == "decode" && error?.message == why, "\(why), but \(error?.message ?? "no error")")
      check(!FileManager.default.fileExists(atPath: none), "no file of a voice that can't be read")
    }
    check((decode(["path": call, "track": 0, "out": "\(folder)/none/v.raw"]) as? FlutterError)?.code == "decode", "an error where there is nowhere to write it")
  }

  /// Room [path] takes on the disk, and its length.
  static func room(_ path: String) -> (disk: Int64, size: Int64) {
    var s = stat()
    check(stat(path, &s) == 0, "\(path) is there")
    return (Int64(s.st_blocks) * 512, Int64(s.st_size))
  }

  /// Someone's file as their voice comes late, stops and goes on: what the time they missed costs, and that every byte
  /// is what it should be.
  static func missed(folder: String) throws {
    let minute: Int64 = 60 * 48000
    // Someone first heard half an hour in, and someone who left 55 minutes before the end.
    for (what, begin, end) in [("someone first heard half an hour in", 30 * minute, 30 * minute + 480), ("someone who left 55 minutes before the end", 480, 55 * minute + 480)] {
      let path = "\(folder)/\(begin).pcm"
      let track = CallRecorder.Track(path: path)!
      let from = DispatchTime.now().uptimeNanoseconds
      track.write(due: begin, frames: 480, rate: 48000, channels: 1) { i, _ in Float(i + 1) }
      track.pad(to: end)
      let took = Int64((DispatchTime.now().uptimeNanoseconds - from) / 1000)
      track.close()
      let got = room(path)
      check(got.size == end * 2 && track.written == end, "\(end) samples, not \(track.written) in \(got.size) bytes")
      perf("\(what), of whom 10 ms are heard: the room their file takes on the disk", got.disk, "bytes")
      check(got.disk <= 65536, "\(what): their file takes \(got.disk) bytes of the disk")
      perf("\(what): how long the thread of the sound, or Stop, is held up by the time they missed (a noisy timing)", took, "microseconds")
    }
    // Any order of blocks, gaps and blocks let go: the same bytes as a file kept in memory by the same rules.
    var chance = SystemRandomNumberGenerator()
    for round in 0..<40 {
      let path = "\(folder)/r\(round).pcm"
      let track = CallRecorder.Track(path: path)!
      var want = [Int16](), due: Int64 = 0
      for _ in 0..<200 {
        // The clock goes on by a block, by a gap, or not at all (a voice that runs ahead).
        due += [480, 480, 480, 480, 0, 4700, 4801, 5280, 5281, 48000, 200_000].randomElement(using: &chance)!
        if Int.random(in: 0..<20, using: &chance) == 0 {
          track.pad(to: due)
          if due > want.count { want += [Int16](repeating: 0, count: Int(due) - want.count) }
        }
        let first = Int16.random(in: -20000...20000, using: &chance)
        track.write(due: due, frames: 480, rate: 48000, channels: 1) { i, _ in Float(first) + Float(i) }
        if due - Int64(want.count) > 4800 { want += [Int16](repeating: 0, count: Int(due) - 480 - want.count) }
        if Int64(want.count) - due <= 4800 { want += (0..<480).map { first + Int16($0) } }
      }
      due += Int64.random(in: 0..<100_000, using: &chance)
      track.pad(to: due)
      track.pad(to: due - 1)
      if due > want.count { want += [Int16](repeating: 0, count: Int(due) - want.count) }
      track.close()
      check(track.written == want.count, "\(track.written) samples of \(want.count)")
      check(try Data(contentsOf: URL(fileURLWithPath: path)) == want.withUnsafeBytes { Data($0) }, "the file of round \(round)")
      try FileManager.default.removeItem(atPath: path)
    }
  }
}
