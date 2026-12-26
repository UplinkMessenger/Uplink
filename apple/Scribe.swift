// Writes out a recorded call on the Mac and the iPhone. macos/Runner and ios/Runner each hold this file, and the two
// must stay the same: tool/ci/mac_media.test.mjs compares them. They differ only in which Flutter they import (`#if`).
import AVFoundation
import Foundation
import Speech
#if canImport(FlutterMacOS)
import FlutterMacOS
#else
import Flutter
#endif

/// Words from a recorded call, on the Mac and the iPhone (the same file in macos/Runner and ios/Runner;
/// lib/voice/scribe.dart): one track of a
/// recording's MP4 (one person's voice) read, cut where they pause, and each stretch heard by Apple's speech recognition
/// on the device. As android Scribe.kt: each line has its time from the cut, and the track says whose voice it is.
final class Scribe: NSObject {
  static let shared = Scribe()
  static let rate = 16000
  private var channel: FlutterMethodChannel?

  /// The `ghost/scribe` channel: available, and transcribe (one track of a file, off the main thread, once the person
  /// has allowed speech recognition).
  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "ghost/scribe", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "available":
        let r = SFSpeechRecognizer()
        result(r?.supportsOnDeviceRecognition ?? false)
      case "decode":
        // One track of a recording as 48 kHz mono 16-bit samples, written to a file, for the recording opened in the
        // mixer (lib/voice/recording_playback.dart).
        let path = args["path"] as? String ?? ""
        let track = args["track"] as? Int ?? 0
        let out = args["out"] as? String ?? ""
        DispatchQueue.global(qos: .userInitiated).async {
          do {
            let samples = try Scribe.decode(path: path, track: track, to: out)
            DispatchQueue.main.async { result(["rate": 48000, "channels": 1, "samples": samples]) }
          } catch {
            DispatchQueue.main.async { result(FlutterError(code: "decode", message: "\(error)", details: nil)) }
          }
        }
      case "transcribe":
        let path = args["path"] as? String ?? ""
        let track = args["track"] as? Int ?? 0
        let language = args["language"] as? String
        SFSpeechRecognizer.requestAuthorization { status in
          guard status == .authorized else {
            DispatchQueue.main.async { result(FlutterError(code: "denied", message: "Speech recognition isn't allowed for Uplink", details: nil)) }
            return
          }
          DispatchQueue.global(qos: .userInitiated).async {
            do {
              let lines = try Scribe.transcribe(path: path, track: track, language: language)
              DispatchQueue.main.async { result(lines) }
            } catch {
              DispatchQueue.main.async { result(FlutterError(code: "scribe", message: "\(error)", details: nil)) }
            }
          }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  /// Why a transcription could not be made, in words: they go to Dart as the error's message.
  struct Failure: Error, CustomStringConvertible { let description: String }

  /// The stretches of [track] in [path] with words in them, as `{start, end, text}` (milliseconds). In [language] where
  /// the device knows it, else the device's own.
  static func transcribe(path: String, track: Int, language: String?) throws -> [[String: Any]] {
    let recognizer = (language.map { SFSpeechRecognizer(locale: Locale(identifier: $0)) } ?? SFSpeechRecognizer()) ?? SFSpeechRecognizer()
    guard let recognizer, recognizer.supportsOnDeviceRecognition else { throw Failure(description: "no on-device speech recognition here") }
    let pcm = try decode(path: path, track: track)
    var out: [[String: Any]] = []
    for (from, to) in stretches(pcm) {
      guard let text = recognize(recognizer, pcm, from, to), !text.isEmpty else { continue }
      out.append(["start": from * 1000 / rate, "end": to * 1000 / rate, "text": text])
    }
    return out
  }

  /// [track] of [path] as mono 16-bit samples at 16 kHz, for speech.
  static func decode(path: String, track: Int) throws -> [Int16] {
    var samples: [Int16] = []
    try read(path: path, track: track, rate: rate) { samples.append(contentsOf: $0) }
    return samples
  }

  /// [track] of [path] as 48 kHz mono 16-bit samples in a file of their own at [out], and how many there are. Each piece
  /// is written as it is read: held whole, a voice is 346 MB an hour.
  static func decode(path: String, track: Int, to out: String) throws -> Int {
    let url = URL(fileURLWithPath: out)
    try Data().write(to: url)
    do {
      let file = try FileHandle(forWritingTo: url)
      var samples = 0
      try read(path: path, track: track, rate: 48000) { piece in
        try file.write(contentsOf: piece.withUnsafeBytes { Data($0) })
        samples += piece.count
      }
      try file.close()
      return samples
    } catch {
      // What there is of it is no voice to open.
      try? FileManager.default.removeItem(at: url)
      throw error
    }
  }

  /// Hands [give] [track] of [path] as mono 16-bit samples at [rate], piece by piece.
  private static func read(path: String, track: Int, rate: Int, give: ([Int16]) throws -> Void) throws {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let tracks = asset.tracks(withMediaType: .audio)
    guard track < tracks.count else { throw Failure(description: "no track \(track)") }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: tracks[track], outputSettings: [
      AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
    ])
    reader.add(output)
    guard reader.startReading() else { throw Failure(description: reader.error?.localizedDescription ?? "can't read") }
    while let buffer = output.copyNextSampleBuffer() {
      guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
      let n = CMBlockBufferGetDataLength(block)
      var chunk = [Int16](repeating: 0, count: n / 2)
      chunk.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n, destination: $0.baseAddress!) }
      try give(chunk)
    }
  }

  /// Where someone is talking, as android Scribe.kt finds it: 30 ms blocks louder than the track's quiet, joined
  /// across pauses under 0.7 s, each stretch at most 25 s and at least 0.3 s.
  static func stretches(_ pcm: [Int16]) -> [(Int, Int)] {
    let block = rate * 30 / 1000
    let count = pcm.count / block
    guard count > 0 else { return [] }
    var levels = [Double](repeating: 0, count: count)
    for b in 0..<count {
      var sum = 0.0
      for i in (b * block)..<((b + 1) * block) { sum += Double(pcm[i]) * Double(pcm[i]) }
      levels[b] = (sum / Double(block)).squareRoot()
    }
    let quiet = levels.sorted()[count / 10]
    let loud = max(300, quiet * 3)
    var out: [(Int, Int)] = []
    var start = -1, lastLoud = -1
    let gap = 700 / 30, most = 25_000 / 30
    for (b, l) in levels.enumerated() {
      if l >= loud {
        if start < 0 { start = b }
        lastLoud = b
      }
      if start >= 0 && (b - lastLoud > gap || b - start >= most || b == count - 1) {
        let end = lastLoud + 1
        if end - start >= 10 { out.append((max(0, start - 5) * block, min(count, end + 5) * block)) }
        start = -1
      }
    }
    return out
  }

  /// What on-device recognition hears in [pcm] from [from] to [to]; nil where it heard nothing, or gave no answer in a
  /// minute.
  static func recognize(_ recognizer: SFSpeechRecognizer, _ pcm: [Int16], _ from: Int, _ to: Int) -> String? {
    guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(rate), channels: 1, interleaved: false),
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(to - from)) else { return nil }
    buffer.frameLength = AVAudioFrameCount(to - from)
    pcm.withUnsafeBufferPointer { src in buffer.int16ChannelData![0].update(from: src.baseAddress! + from, count: to - from) }
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.requiresOnDeviceRecognition = true
    request.shouldReportPartialResults = false
    request.append(buffer)
    request.endAudio()
    let done = DispatchSemaphore(value: 0)
    var heard: String?
    let task = recognizer.recognitionTask(with: request) { result, error in
      if let result, result.isFinal { heard = result.bestTranscription.formattedString; done.signal() } else if error != nil { done.signal() }
    }
    if done.wait(timeout: .now() + 60) == .timedOut { task.cancel() }
    return heard
  }
}
