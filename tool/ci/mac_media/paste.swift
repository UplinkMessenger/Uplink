// Run by tool/ci/mac_media.test.mjs with macos/Runner's own DeskChannels.swift: a picture on a clipboard pasted into a
// message. Every clipboard here is one of the program's own: the Mac's is never read nor written.
import Cocoa
import FlutterMacOS
import ImageIO
import ObjectiveC
import zlib

/// Where a pasted picture is written: this program's folder in place of the app's (DeskVideo.swift).
final class DeskVideo {
  static func place(named name: String) throws -> URL { URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name) }
  static func preview(data: Data, id: Int, ext: String) -> [String: Any?] { [:] }
}

/// Ends the program, and with it the test, where something is not as it should be.
func check(_ ok: Bool, _ what: String) {
  if ok { return }
  print("NOT SO: \(what)")
  exit(1)
}

/// How often a picture was turned into another kind of file.
var conversions = 0
extension NSImage {
  @objc dynamic var countedTiff: Data? {
    conversions += 1
    return self.countedTiff
  }
}
extension NSBitmapImageRep {
  @objc dynamic func counted(using type: FileType, properties: [PropertyKey: Any]) -> Data? {
    conversions += 1
    return self.counted(using: type, properties: properties)
  }
}

@main
enum Paste {
  static func main() {
    for (kind, of, by) in [
      (NSImage.self as AnyClass, #selector(getter: NSImage.tiffRepresentation), #selector(getter: NSImage.countedTiff)),
      (NSBitmapImageRep.self, #selector(NSBitmapImageRep.representation(using:properties:)), #selector(NSBitmapImageRep.counted(using:properties:))),
    ] {
      method_exchangeImplementations(class_getInstanceMethod(kind, of)!, class_getInstanceMethod(kind, by)!)
    }
    screenshot()
    sameAsConverted()
  }

  static func perf(_ what: String, _ n: Int, _ unit: String) { print("PERF|media2|\(what)|\(n)|\(unit)") }

  // MARK: What is on a clipboard

  /// A clipboard of the program's own with [items], each of the types and bytes given.
  static func board<T>(_ items: [[(NSPasteboard.PasteboardType, Data)]], _ use: (NSPasteboard) -> T) -> T {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.clearContents()
    board.writeObjects(items.map { types in
      let item = NSPasteboardItem()
      for (type, data) in types { item.setData(data, forType: type) }
      return item
    })
    return use(board)
  }

  /// The file a paste from [board] makes, read and put away.
  static func pasted(_ board: NSPasteboard) -> Data? {
    guard let path = DeskChannels.pasteImage(from: board) else { return nil }
    defer { try? FileManager.default.removeItem(atPath: path) }
    check(path.hasPrefix(CommandLine.arguments[1]) && path.hasSuffix(".png"), "the pasted picture's place: \(path)")
    return FileManager.default.contents(atPath: path)
  }

  /// The PNG a paste made of what is on [board] while every picture was converted, to hold it to.
  static func converted(_ board: NSPasteboard) -> Data? {
    guard let image = (board.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage])?.first, let tiff = image.tiffRepresentation else { return nil }
    return NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
  }

  // MARK: Pictures

  static func picture(_ width: Int, _ height: Int, space: CFString = CGColorSpace.sRGB, alpha: Bool = false, gray: Bool = false, bits: Int = 8) -> CGImage {
    let space = gray ? CGColorSpaceCreateDeviceGray() : CGColorSpace(name: space)!
    let info = gray ? CGImageAlphaInfo.none.rawValue : (alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue | (bits == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0)
    let on = CGContext(data: nil, width: width, height: height, bitsPerComponent: bits, bytesPerRow: 0, space: space, bitmapInfo: info)!
    // Flat grounds, lines of small marks and a shaded part: about what a screenshot of an app is made of.
    on.setFillColor(CGColor(srgbRed: 0.12, green: 0.13, blue: 0.16, alpha: alpha ? 0.4 : 1))
    on.fill(CGRect(x: 0, y: 0, width: width, height: height))
    for y in stride(from: 0, to: height, by: 9) {
      for x in stride(from: (y * 13) % 40, to: width - 6, by: 7 + (y * 3) % 5) where (x * 31 + y * 17) % 7 != 0 {
        on.setFillColor(CGColor(srgbRed: 0.9, green: CGFloat((x * 5 + y) % 256) / 255, blue: 0.8, alpha: alpha ? 0.7 : 1))
        on.fill(CGRect(x: x, y: y, width: 1 + (x * 7 + y) % 5, height: 1 + (x + y * 3) % 6))
      }
    }
    let shades = CGGradient(colorsSpace: nil, colors: [CGColor(srgbRed: 0.2, green: 0.3, blue: 0.9, alpha: 1), CGColor(srgbRed: 0.9, green: 0.4, blue: 0.2, alpha: 1)] as CFArray, locations: [0, 1])!
    on.clip(to: CGRect(x: width / 2, y: height / 4, width: width / 3, height: height / 3))
    on.drawLinearGradient(shades, start: .zero, end: CGPoint(x: width, y: height), options: [])
    return on.makeImage()!
  }

  /// [image] the other way up, and mirrored.
  static func turned(_ image: CGImage) -> CGImage {
    let on = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: image.colorSpace!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    on.translateBy(x: CGFloat(image.width), y: CGFloat(image.height))
    on.rotate(by: .pi)
    on.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return on.makeImage()!
  }

  static func encoded(_ image: CGImage, _ type: NSBitmapImageRep.FileType, _ properties: [CFString: Any] = [:]) -> Data {
    let data = NSMutableData()
    let kind: [NSBitmapImageRep.FileType: String] = [.png: "public.png", .tiff: "public.tiff", .jpeg: "public.jpeg"]
    let to = CGImageDestinationCreateWithData(data, kind[type]! as CFString, 1, nil)!
    CGImageDestinationAddImage(to, image, properties as CFDictionary)
    check(CGImageDestinationFinalize(to), "a picture to paste")
    return data as Data
  }

  static func be(_ n: Int) -> [UInt8] { (0..<4).map { UInt8(n >> (24 - $0 * 8) & 0xFF) } }

  /// A chunk of a PNG, its length before it and its sum after.
  static func chunk(_ type: String, _ body: [UInt8]) -> Data {
    let said = Array(type.utf8) + body
    return Data(be(body.count) + said + be(Int(crc32(0, said, uInt(said.count)))))
  }

  static func chunks(_ png: Data) -> [(type: String, whole: Data)] {
    let bytes = [UInt8](png)
    var all: [(String, Data)] = [], at = 8
    while at + 12 <= bytes.count {
      let end = at + 12 + bytes[at..<(at + 4)].reduce(0) { $0 << 8 | Int($1) }
      if end > bytes.count { break }
      all.append((String(decoding: bytes[(at + 4)..<(at + 8)], as: UTF8.self), Data(bytes[at..<end])))
      at = end
    }
    return all
  }

  static func png(_ chunks: [Data]) -> Data { chunks.reduce(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]), +) }

  /// A picture of 64 by 32 kept as numbers into a list of 256 colours, which are [colours]' own.
  static func listed(_ colours: Data) -> Data {
    var list: [UInt8] = [], rows: [UInt8] = []
    for n in 0..<256 { list += [UInt8(n), UInt8(n * 7 % 256), UInt8(255 - n)] }
    for y in 0..<32 {
      rows.append(0)
      for x in 0..<64 { rows.append(UInt8((x * 4 + y * 3) % 256)) }
    }
    var packed = [UInt8](repeating: 0, count: rows.count + 100), n = uLong(packed.count)
    check(compress(&packed, &n, rows, uLong(rows.count)) == Z_OK, "a picture to paste")
    return png([chunk("IHDR", be(64) + be(32) + [8, 3, 0, 0, 0]), colours, chunk("PLTE", list), chunk("IDAT", Array(packed.prefix(Int(n)))), chunk("IEND", [])])
  }

  /// [png] with [more] put in before its pixels.
  static func with(_ more: [Data], _ whole: Data, without: Set<String> = []) -> Data {
    let all = chunks(whole).filter { !without.contains($0.type) }, at = all.firstIndex { $0.type == "IDAT" }!
    return png(all[..<at].map(\.whole) + more + all[at...].map(\.whole))
  }

  /// [png] as it is seen: its size, its density, and its pixels in sRGB with sixteen bits to a part.
  static func seen(_ png: Data) -> (width: Int, height: Int, density: Int, pixels: [UInt16]) {
    let source = CGImageSourceCreateWithData(png as CFData, nil)!, image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
    let said = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    check(said?[kCGImagePropertyOrientation] as? Int ?? 1 == 1, "a pasted picture lies as it is seen")
    var pixels = [UInt16](repeating: 0, count: image.width * image.height * 4)
    pixels.withUnsafeMutableBytes {
      let on = CGContext(data: $0.baseAddress, width: image.width, height: image.height, bitsPerComponent: 16, bytesPerRow: image.width * 8, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)!
      on.setBlendMode(.copy)
      on.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return (image.width, image.height, (said?[kCGImagePropertyDPIWidth] as? NSNumber)?.intValue ?? 72, pixels)
  }

  /// Everything a PNG may hold that is the picture itself. The rest is said beside it: words, where and with what it was
  /// made, when.
  static let itself: Set<String> = ["IHDR", "PLTE", "tRNS", "iCCP", "sRGB", "gAMA", "cHRM", "cICP", "sBIT", "pHYs", "IDAT", "IEND"]

  // MARK: What is looked at

  static func cpu() -> Double {
    var t = rusage()
    getrusage(RUSAGE_SELF, &t)
    return Double(t.ru_utime.tv_sec + t.ru_stime.tv_sec) * 1000 + Double(t.ru_utime.tv_usec + t.ru_stime.tv_usec) / 1000
  }

  /// A Mac's whole screen, copied as the Mac copies a screenshot.
  static func screenshot() {
    let shot = encoded(picture(3024, 1964, space: CGColorSpace.displayP3), .png, [
      kCGImagePropertyDPIWidth: 144, kCGImagePropertyDPIHeight: 144, kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "Screenshot"],
    ])
    board([[(.png, shot)]]) { board in
      _ = pasted(board)
      var took: [Double] = []
      conversions = 0
      for _ in 0..<5 {
        let from = cpu()
        _ = pasted(board)
        took.append(cpu() - from)
      }
      perf("a screenshot of a whole screen pasted: times the picture is made into another kind of file inside the key press", conversions / 5, "conversions")
      check(conversions == 0, "a screenshot is pasted as it was copied")
      perf("a screenshot of a whole screen pasted: work done for it inside the key press (a noisy timing, the middle one of five)", Int(took.sorted()[2].rounded()), "milliseconds")
    }
  }

  /// Whatever is on a clipboard is pasted as the picture it was pasted as while every one was converted, with nothing
  /// beside the picture in it. Each with whether it has a PNG of its own that says all of that picture.
  static func sameAsConverted() {
    let small = encoded(picture(200, 100), .png), wide = encoded(picture(300, 40), .png)
    let tiff = encoded(picture(120, 90), .tiff), jpeg = encoded(picture(80, 60), .jpeg)
    let exif: [UInt8] = [0x4D, 0x4D, 0, 0x2A, 0, 0, 0, 8, 0, 1, 1, 0x12, 0, 3, 0, 0, 0, 1, 0, 6, 0, 0, 0, 0, 0, 0]
    let said = [chunk("tEXt", Array("Author\0Someone".utf8)), chunk("iTXt", Array("Comment\0\0\0\0\0where it was made".utf8)), chunk("tIME", [7, 234, 12, 21, 9, 8, 7])]
    // Two pictures one after the other, and the file's own, which is what an app that knows of no moving ones shows.
    let all = chunks(small), size = be(200) + be(100) + be(0) + be(0) + [0, 1, 0, 10, 0, 0]
    func frame(_ n: Int, _ picture: CGImage) -> [Data] {
      let pixels = chunks(encoded(picture, .png)).filter { $0.type == "IDAT" }.flatMap { [UInt8]($0.whole.dropFirst(8).dropLast(4)) }
      return [chunk("fcTL", be(n) + size), chunk("fdAT", be(n + 1) + pixels)]
    }
    let still = all.filter { $0.type != "IEND" }.map(\.whole)
    let moving = png([still[0], chunk("acTL", be(2) + be(0))] + still.dropFirst() + frame(0, turned(picture(200, 100))) + frame(2, picture(200, 100)) + [chunk("IEND", [])])
    var cut = small
    cut.removeLast(200)
    var wrong = [UInt8](small)
    wrong[wrong.count - 14] ^= 0x55
    let cases: [(String, [[(NSPasteboard.PasteboardType, Data)]], Bool)] = [
      ("a picture", [[(.png, small)]], true),
      ("one with a density", [[(.png, encoded(picture(200, 100), .png, [kCGImagePropertyDPIWidth: 144, kCGImagePropertyDPIHeight: 144]))]], true),
      ("one of a wide screen's colours", [[(.png, encoded(picture(200, 100, space: CGColorSpace.displayP3), .png))]], true),
      ("one seen through", [[(.png, encoded(picture(200, 100, alpha: true), .png))]], true),
      ("one of sixteen bits", [[(.png, encoded(picture(200, 100, bits: 16), .png))]], true),
      ("one in rows that come by and by", [[(.png, encoded(picture(200, 100), .png, [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGInterlaceType: 1]]))]], true),
      ("one with words, a time and a place beside it", [[(.png, with(said, small))]], true),
      ("one as a TIFF too, the TIFF first", [[(.tiff, tiff), (.png, small)]], true),
      ("one with words beside it on the clipboard", [[(.string, Data("words".utf8)), (.html, Data("<img>".utf8)), (.png, small)]], true),
      ("words first, then a picture", [[(.string, Data("words".utf8))], [(.png, small)]], true),
      ("two pictures", [[(.png, wide)], [(.png, small)]], true),
      ("a gray one that doesn't say how gray", [[(.png, encoded(picture(200, 100, gray: true), .png))]], false),
      ("a gray one that says how gray", [[(.png, with([chunk("sRGB", [0])], encoded(picture(200, 100, gray: true), .png)))]], false),
      ("one with a list of a wide screen's colours", [[(.png, listed(chunks(encoded(picture(8, 8, space: CGColorSpace.displayP3), .png)).first { $0.type == "iCCP" }!.whole))]], false),
      ("one that says nothing of its colours", [[(.png, with([], small, without: ["sRGB", "eXIf"]))]], true),
      ("one that says no more of its colours than how bright they are", [[(.png, with([chunk("gAMA", be(100000))], small, without: ["sRGB", "eXIf"]))]], false),
      ("one lying on its side", [[(.png, with([chunk("eXIf", exif)], small, without: ["eXIf"]))]], false),
      ("one that moves", [[(.png, moving)]], false),
      ("one with a wrong sum", [[(.png, Data(wrong))]], false),
      ("one with something more after its end", [[(.png, small + Data("more".utf8))]], true),
      ("a TIFF alone", [[(.tiff, tiff)]], false),
      ("a JPEG", [[(NSPasteboard.PasteboardType("public.jpeg"), jpeg)]], false),
      ("a PNG and a JPEG", [[(.png, small), (NSPasteboard.PasteboardType("public.jpeg"), jpeg)]], false),
      ("a TIFF, then a PNG", [[(.tiff, tiff)], [(.png, small)]], false),
    ]
    var own = 0, made = 0
    for (what, items, itsOwn) in cases {
      board(items) { board in
        conversions = 0
        let new = pasted(board)
        if itsOwn { (own, made) = (own + 1, made + (conversions > 0 ? 1 : 0)) }
        check((conversions == 0) == itsOwn, "\(what): converted \(conversions) times")
        guard let new, let was = converted(board) else { return check(false, "\(what) is pasted") }
        if itsOwn {
          let copied = items.joined().first { $0.0 == .png }!.1
          check(new == png(chunks(copied).filter { itself.contains($0.type) }.map(\.whole)), "\(what): every byte of its picture, and nothing else")
        }
        let a = seen(was), b = seen(new)
        check(a.width == b.width && a.height == b.height && a.density == b.density, "\(what): \(b.width) by \(b.height) at \(b.density), not \(a.width) by \(a.height) at \(a.density)")
        let most = zip(a.pixels, b.pixels).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) }
        check(most == 0, "\(what): a pixel \(most) of 65535 off")
        // The conversion's own EXIF says the size alone.
        let more = chunks(new).map(\.type).filter { !itself.contains($0) && $0 != "eXIf" }
        check(more.isEmpty, "\(what): \(more) beside the picture")
      }
    }
    perf("clipboards with a whole PNG of their own whose picture is made anew all the same, of \(own) kinds", made, "kinds")
    for (what, items) in [("half a picture", [[(NSPasteboard.PasteboardType.png, cut)]]), ("no picture", [[(.png, Data("words".utf8))]]), ("words", [[(.string, Data("words".utf8))]]), ("nothing", [])] {
      board(items) { check(pasted($0) == nil && converted($0) == nil, "nothing is pasted of \(what)") }
    }
  }
}
