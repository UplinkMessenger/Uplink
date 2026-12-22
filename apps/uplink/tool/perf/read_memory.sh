#!/bin/sh
# How much memory the loops that read a file piece by piece hold while they run: an update's check
# (UpdatesChannel.downloadRefused, 200 MB), a helper's (DeskChannels.helperSha256, 51 MB) and a call's recording put
# together (CallRecorder.muxed, two voices of ten minutes). The functions are taken as they stand in macos/Runner, and
# each runs in a process of its own, on a queue as the app runs it; no app is built. Prints the largest rise of the
# process's footprint, and stops where an answer is wrong.
#
#   tool/perf/read_memory.sh [folder for what it makes]
set -e
here=$(cd "$(dirname "$0")/../.." && pwd)
out=${1:-$(mktemp -d)}
mkdir -p "$out"

# A function of the class it is in, as written, from its first line to the brace that closes it.
taken() { awk -v first="static func $2(" 'index($0, first) { on = 1 } on { sub(/^  private /, "  "); print } on && $0 == "  }" { exit }' "$here/macos/Runner/$1.swift"; }

{
  cat <<'SWIFT'
import AVFoundation
import CryptoKit
import Foundation

func footprint() -> Int {
  var info = task_vm_info_data_t()
  var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
  let kr = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
  return kr == KERN_SUCCESS ? Int(info.phys_footprint) : 0
}

/// The largest rise of the footprint while [work] runs on [queue], looked at every half a millisecond.
func rise(on queue: DispatchQueue, _ work: @escaping () -> Void) -> Int {
  let ended = DispatchSemaphore(value: 0)
  let before = footprint()
  var most = before
  queue.async { work(); ended.signal() }
  while ended.wait(timeout: .now() + .microseconds(500)) == .timedOut { most = max(most, footprint()) }
  return most - before
}

/// What is in each track of the recording at [path], as it was encoded: its own times and marks differ every time.
func tracks(_ path: String) -> String {
  let asset = AVURLAsset(url: URL(fileURLWithPath: path))
  return asset.tracks(withMediaType: .audio).map { track in
    guard let reader = try? AVAssetReader(asset: asset) else { return "unread" }
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    reader.add(output)
    reader.startReading()
    var hash = SHA256(), bytes = 0
    while let sample = output.copyNextSampleBuffer() {
      autoreleasepool {
        guard let block = CMSampleBufferGetDataBuffer(sample) else { return }
        var data = Data(count: CMBlockBufferGetDataLength(block))
        let length = data.count
        data.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!) }
        hash.update(data: data)
        bytes += length
      }
    }
    return "\(bytes) bytes \(hash.finalize().map { String(format: "%02x", $0) }.joined().prefix(16))"
  }.joined(separator: ", ")
}

enum Taken {
  static let rate = 48000

SWIFT
  taken UpdatesChannel downloadRefused
  taken DeskChannels helperSha256
  taken CallRecorder muxed
  cat <<'SWIFT'
}

let args = CommandLine.arguments
func say(_ what: String, _ bytes: Int) { print(String(format: "PERF|start24|%@|%.1f|MB", what, Double(bytes) / 1_000_000)) }
func stop(_ why: String) -> Never { print("WRONG: \(why)"); exit(1) }

switch args[1] {
case "update":
  let zip = URL(fileURLWithPath: args[2]), bytes = (try! FileManager.default.attributesOfItem(atPath: args[2]))[.size] as! Int
  var why: String? = "not run"
  let most = rise(on: .global(qos: .userInitiated)) { why = Taken.downloadRefused(zip, sha256: args[3], bytes: bytes) }
  if let why { stop(why) }
  say("largest rise of memory held while a \(bytes / 1_000_000) MB update is checked", most)
case "helper":
  var found = ""
  let most = rise(on: DispatchQueue(label: "helper-checks", qos: .utility)) { found = (try? Taken.helperSha256(args[2])) ?? "" }
  if found != args[3] { stop("another digest") }
  say("largest rise of memory held while a 51 MB helper is checked", most)
default:
  let to = args[4]
  var why: String? = "not run"
  let most = rise(on: .global(qos: .userInitiated)) { why = Taken.muxed(inputs: [args[2], args[3]], out: to, video: nil).error }
  if let why { stop(why) }
  say("largest rise of memory held while a recording of two ten-minute voices is put together", most)
  print("in the recording: \(tracks(to))")
}
SWIFT
} > "$out/main.swift"
swiftc -swift-version 5 -O "$out/main.swift" -o "$out/read_memory" 2> "$out/swiftc.log" || { cat "$out/swiftc.log"; exit 1; }

[ -f "$out/update" ] || head -c 200000000 /dev/urandom > "$out/update"
[ -f "$out/helper" ] || head -c 51000000 /dev/urandom > "$out/helper"
[ -f "$out/one" ] || head -c 57600000 /dev/urandom > "$out/one"
[ -f "$out/two" ] || head -c 57600000 /dev/urandom > "$out/two"
sha() { shasum -a 256 "$1" | cut -d ' ' -f 1; }
"$out/read_memory" update "$out/update" "$(sha "$out/update")"
"$out/read_memory" helper "$out/helper" "$(sha "$out/helper")"
"$out/read_memory" recording "$out/one" "$out/two" "$out/made.mp4"
[ -n "$1" ] || rm -rf "$out"
