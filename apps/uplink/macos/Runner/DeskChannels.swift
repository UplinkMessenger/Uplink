import Cocoa
import CryptoKit
import FlutterMacOS
import AuthenticationServices
import AVFoundation
import Security
import LocalAuthentication
import UniformTypeIdentifiers
import UserNotifications
import zlib

/// What the Mac app asks of macOS itself (lib/desktop/platform.dart): the Mac's name, the Keychain for the pairing's
/// key, and Bonjour to find the phone on the local network. Everything else, the sealing and the connections, is
/// Dart (lib/desktop/link), so it is the same code the tests run.
final class DeskChannels: NSObject, FlutterStreamHandler, NetServiceBrowserDelegate, NetServiceDelegate {
  private let system: FlutterMethodChannel
  private let found: FlutterEventChannel
  private var sink: FlutterEventSink?
  private var browser: NetServiceBrowser?
  private var services: [NetService] = []

  init(messenger: FlutterBinaryMessenger) {
    system = FlutterMethodChannel(name: "ghost_desktop/system", binaryMessenger: messenger)
    found = FlutterEventChannel(name: "ghost_desktop/bonjour", binaryMessenger: messenger)
    super.init()
    found.setStreamHandler(self)
    // Where the voice message being played has got to, told to the screens as the phone tells its own.
    DeskSound.shared.heard = { [weak self] state in self?.system.invokeMethod("voice", arguments: state) }
    // A notification of the app's pressed (DeskNotices, below): Dart opens the conversation it was about.
    DeskNotices.shared.tell = { [weak self] key in self?.system.invokeMethod("noticeOpened", arguments: ["key": key]) }
    DeskNotices.shared.attach()
    system.setMethodCallHandler { [weak self] call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "helperSha256":
        guard let path = args["path"] as? String else { return result(nil) }
        DeskChannels.helperChecks.async {
          let digest = try? DeskChannels.helperSha256(path)
          DispatchQueue.main.async { result(digest) }
        }
      case "returnFromSignIn":
        if let window = NSApp.windows.first(where: { $0 is MainFlutterWindow }) {
          NSApp.activate(ignoringOtherApps: true)
          if window.isMiniaturized { window.deminiaturize(nil) }
          window.makeKeyAndOrderFront(nil)
        }
        result(nil)
      case "videoFrame":
        // A frame of the video at `path` as a PNG, for its preview in a Files space: a tenth of the way in, at least
        // a second, never past the first minute; at most 480 across. Nil where AVFoundation can't read it.
        guard let path = args["path"] as? String else { return result(nil) }
        DispatchQueue.global(qos: .userInitiated).async {
          let png = videoFramePNG(path)
          DispatchQueue.main.async { result(png.map { FlutterStandardTypedData(bytes: $0) }) }
        }
      case "name":
        // "Matt's MacBook Pro", as System Settings › General › About has it.
        result(Host.current().localizedName ?? ProcessInfo.processInfo.hostName)
      case "keptDir":
        // Where this build keeps what no backup takes (lib/net/kept_files_io.dart: the ledger the relay is checked by):
        // the person's Caches folder, which Time Machine leaves out, under the build's bundle id, as the app is outside
        // the sandbox and has no folder of its own there otherwise.
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        result(caches?.appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.infamousvague.ghostmessaging.mac", isDirectory: true).path)
      case "hasSigningTeam":
        result(DeskChannels.hasSigningTeam)
      case "keyRead", "keyWrite", "keyDelete":
        let method = call.method
        let account = args["account"] as? String ?? ""
        let value = args["value"] as? String
        DeskChannels.keychainQueue.async {
          let answer = DeskChannels.keychain(method, account: account, value: value)
          DispatchQueue.main.async { result(answer) }
        }
      // The app's own lock (lib/app_lock/app_lock.dart, GMFB-46): Touch ID or Face ID in the PIN's place, where the
      // person switched that on. Only ever yes or no; the PIN is checked in Dart and always works too.
      case "lockBioCan":
        result(LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil))
      case "lockBioAsk":
        let context = LAContext()
        // No "Enter Password" under it: the app's PIN is the other way in, not the device's passcode.
        context.localizedFallbackTitle = ""
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return result(false) }
        // macOS puts "Uplink is trying to" before it: the reason starts in lower case here.
        let reason = args["reason"] as? String ?? "unlock Uplink"
        context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason.prefix(1).lowercased() + reason.dropFirst()) { ok, _ in
          DispatchQueue.main.async { result(ok) }
        }
      // A security key as the lock's second step (DeskSecurityKey, below; lib/app_lock/security_key.dart).
      case "lockKeyCan":
        result(DeskSecurityKey.can())
      case "lockKeyMake":
        DeskSecurityKey.make(args) { result($0) }
      case "lockKeyAsk":
        DeskSecurityKey.ask(args) { result($0) }
      // What the message field has on a Mac that the phone has from Android: pictures to choose, the Mac's own
      // emoji, and a voice message to record and to play (DeskSound.swift).
      case "pickPictures":
        result(DeskChannels.pickPictures(most: args["most"] as? Int ?? 5))
      case "pasteImage":
        result(DeskChannels.pasteImage())
      // A Files space (lib/files/file_platform.dart): any files to add, where to save one, and the Mac's share menu.
      case "pickFiles":
        result(DeskChannels.pickFiles(most: args["most"] as? Int ?? 50))
      case "saveFile":
        result(DeskChannels.saveFile(name: args["name"] as? String ?? "File"))
      case "shareFile":
        DeskChannels.shareFile(path: args["path"] as? String ?? "")
        result(nil)
      case "copyImage":
        result(DeskChannels.copyImage(path: args["path"] as? String ?? ""))
      case "emoji":
        // The Mac's own "Emoji & Symbols": what is chosen there is typed into the field the cursor is in.
        NSApp.orderFrontCharacterPalette(nil)
        result(nil)
      case "voiceStart":
        DeskSound.shared.start(most: args["bytes"] as? Int ?? 0) { result($0) }
      case "voiceLevel":
        result(DeskSound.shared.level())
      case "voiceCancel":
        DeskSound.shared.cancel()
        result(nil)
      case "voiceStop":
        result(DeskSound.shared.stop().map { FlutterStandardTypedData(bytes: $0) })
      case "voicePlay":
        result(DeskSound.shared.play(part: args["part"] as? Int ?? -1, data: (args["bytes"] as? FlutterStandardTypedData)?.data))
      case "voicePause":
        DeskSound.shared.pause()
        result(nil)
      case "voiceHalt":
        DeskSound.shared.halt()
        result(nil)
      case "voiceLength":
        result((args["bytes"] as? FlutterStandardTypedData).map { DeskSound.length(of: $0.data) } ?? 0)
      // A video in a message (DeskVideo.swift): a picture of where it starts. It plays in the app's own player.
      case "videoPreview":
        guard let bytes = (args["bytes"] as? FlutterStandardTypedData)?.data else { return result(nil) }
        let id = args["id"] as? Int ?? 0, ext = args["ext"] as? String ?? "mp4"
        DispatchQueue.global(qos: .userInitiated).async {
          let made = DeskVideo.preview(data: bytes, id: id, ext: ext)
          DispatchQueue.main.async { result(made) }
        }
      case "badge":
        let count = args["count"] as? Int ?? 0
        NSApp.dockTile.badgeLabel = count > 0 ? "\(count)" : nil
        result(nil)
      // The Mac's own notifications (DeskNotices, below; lib/desktop/notices.dart): Dart is listening for one pressed
      // (and macOS is asked, the first time, whether the app may show any), one shown, one taken away.
      case "noticesReady":
        DeskNotices.shared.ask { _ in }
        result(DeskNotices.shared.takePending())
      case "notice":
        DeskNotices.shared.show(key: args["key"] as? String ?? "", title: args["title"] as? String ?? "", body: args["body"] as? String ?? "") { result($0) }
      case "noticeClear":
        DeskNotices.shared.clear(key: args["key"] as? String ?? "")
        result(nil)
      case "browse":
        self?.browse()
        result(nil)
      case "stopBrowsing":
        self?.stopBrowsing()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  // MARK: Choosing pictures

  /// A picture on the clipboard, for pasting into the message field: the path of an image file copied in the Finder,
  /// or a copied picture (a screenshot, an image copied from a page) written as a PNG to this run's folder. Nil where
  /// there is none, and
  /// the field pastes words as it always has.
  static func pasteImage(from board: NSPasteboard = .general) -> String? {
    if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
       let file = urls.first(where: { (try? $0.resourceValues(forKeys: [.contentTypeKey]).contentType?.conforms(to: .image)) == true }) {
      return file.path
    }
    guard let png = copiedPng(on: board).flatMap(pictureAlone) ?? madePng(on: board),
          let url = try? DeskVideo.place(named: "pasted-\(UUID().uuidString).png") else { return nil }
    do {
      try png.write(to: url)
      return url.path
    } catch {
      return nil
    }
  }

  /// The first picture on [board], of whatever kind it is, made into a PNG. For a screenshot of a whole screen that is
  /// about half a second, in which nothing on the screen moves.
  private static func madePng(on board: NSPasteboard) -> Data? {
    guard let image = (board.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage])?.first,
          let tiff = image.tiffRepresentation else { return nil }
    return NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
  }

  /// The first picture on [board] as the PNG it was copied as; nil where it was copied as something else. Chosen as
  /// NSImage chooses: the first thing copied that has a picture, and of its kinds the one NSImage would sooner have.
  private static func copiedPng(on board: NSPasteboard) -> Data? {
    let kinds = NSImage.readableTypes(for: board)
    for item in board.pasteboardItems ?? [] {
      if let kind = kinds.first(where: item.types.contains) { return kind == .png ? item.data(forType: .png) : nil }
    }
    return nil
  }

  /// [png] with the chunks alone that are its picture: what is said beside it (words, where and with what it was made)
  /// stays here, as it does when one is made. Nil where one has to be made for it to be the same picture in the end: one
  /// that isn't whole, isn't in full colour, says of its colours only how bright they are, is to be turned before it is
  /// shown, or moves.
  private static func pictureAlone(_ png: Data) -> Data? {
    // Every PNG begins alike; then come its size, its depth and how its colours are kept: 2 is red, green and blue, 6
    // those and how far it is seen through.
    guard png.count > 25, png.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13] + "IHDR".utf8),
          png[25] == 2 || png[25] == 6, let source = CGImageSourceCreateWithData(png as CFData, nil),
          let said = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          said[kCGImagePropertyOrientation] as? Int ?? 1 == 1 else { return nil }
    let picture: Set = ["IHDR", "PLTE", "tRNS", "iCCP", "sRGB", "gAMA", "cHRM", "cICP", "sBIT", "pHYs", "IDAT", "IEND"]
    func number(_ at: Int) -> Int { png[at..<(at + 4)].reduce(0) { $0 << 8 | Int($1) } }
    var out = png.prefix(8), at = 8, seen = Set<String>()
    // A chunk is how long it is, its name, what is in it, and the sum of its name and that.
    while !seen.contains("IEND") {
      guard at + 12 <= png.count, case let end = at + 12 + number(at), end <= png.count else { return nil }
      let name = String(decoding: png[(at + 4)..<(at + 8)], as: UTF8.self)
      let sum = png[(at + 4)..<(end - 4)].withUnsafeBytes { crc32_z(0, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
      // One that moves has frames beside its own picture; a name in capitals is what it can't be shown without knowing.
      guard Int(sum) == number(end - 4), picture.contains(name) || (name != "acTL" && name.first?.isLowercase == true) else { return nil }
      if picture.contains(name) { out += png[at..<end] }
      seen.insert(name)
      at = end
    }
    // Colours nothing is said of are taken for sRGB wherever it is shown.
    let known = seen.contains("sRGB") || seen.contains("iCCP") || seen.isDisjoint(with: ["gAMA", "cHRM", "cICP"])
    return seen.contains("IDAT") && known ? out : nil
  }

  /// The Mac's own panel for choosing files, for pictures alone: the paths chosen, [most] of them at most, none
  /// where it was put away.
  private static func pickPictures(most: Int) -> [String] {
    let panel = NSOpenPanel()
    panel.title = "Choose pictures"
    panel.prompt = "Add"
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = most > 1
    panel.allowedContentTypes = [.image, UTType(filenameExtension: "apng") ?? .png]
    guard panel.runModal() == .OK else { return [] }
    return panel.urls.prefix(max(1, most)).map { $0.path }
  }

  // MARK: A Files space's files

  /// The Mac's panel for choosing files of any kind: the paths chosen, none where it was put away.
  private static func pickFiles(most: Int) -> [String] {
    let panel = NSOpenPanel()
    panel.title = "Choose files"
    panel.prompt = "Add"
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = most > 1
    guard panel.runModal() == .OK else { return [] }
    return panel.urls.prefix(max(1, most)).map { $0.path }
  }

  /// The Mac's Save panel, starting in Downloads with the file's own name: the path chosen, nil where it was put away.
  /// The file is copied there by the app (Dart), which has it.
  private static func saveFile(name: String) -> String? {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = name
    panel.canCreateDirectories = true
    panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
    guard panel.runModal() == .OK, let url = panel.url else { return nil }
    return url.path
  }

  /// The picture at [path] put on the clipboard, to paste into another app (GMFB-92, Matt: "clicking should open
  /// fullscreen and give us options to copy, download, etc"). False where it is no picture the Mac can read.
  private static func copyImage(path: String) -> Bool {
    guard !path.isEmpty, let image = NSImage(contentsOf: URL(fileURLWithPath: path)) else { return false }
    let board = NSPasteboard.general
    board.clearContents()
    return board.writeObjects([image])
  }

  /// The Mac's share menu for the file at [path], shown from the middle of the window.
  private static func shareFile(path: String) {
    guard !path.isEmpty, let view = NSApp.keyWindow?.contentView ?? NSApp.mainWindow?.contentView else { return }
    let picker = NSSharingServicePicker(items: [URL(fileURLWithPath: path)])
    let at = NSRect(x: view.bounds.midX - 1, y: view.bounds.midY - 1, width: 2, height: 2)
    picker.show(relativeTo: at, of: view, preferredEdge: .minY)
  }

  // MARK: The login Keychain

  private static let service = Bundle.main.bundleIdentifier ?? "com.infamousvague.ghostmessaging.mac"
  private static let hasSigningTeam = UpdatesChannel.ownTeam()?.isEmpty == false
  // A single bounded reader avoids competing with the first frames. Always
  // hash the current bytes, even when this helper started earlier in the run.
  private static let helperChecks = DispatchQueue(label: "im.satellite.uplink.helper-checks", qos: .utility)

  private static func helperSha256(_ path: String) throws -> String {
    let file = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
    defer { try? file.close() }
    var hash = SHA256()
    while let block = try autoreleasepool(invoking: { try file.read(upToCount: 256 * 1024) }), !block.isEmpty {
      hash.update(data: block)
    }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
  }

  // Serialize callers off the UI thread. Once access is denied, even requests
  // already queued by other services must stop asking until the next launch.
  private static let keychainQueue = DispatchQueue(label: "im.satellite.uplink.keychain")
  private static var keychainBlocked = false

  private static func unavailable(_ status: OSStatus) -> FlutterError {
    if status == errSecAuthFailed || status == errSecUserCanceled || status == errSecInteractionNotAllowed || status == errSecInteractionRequired {
      keychainBlocked = true
    }
    return FlutterError(code: "keychain_unavailable", message: "Could not access the login keychain.", details: Int(status))
  }

  private static func keychain(_ method: String, account: String, value: String?) -> Any? {
    guard hasSigningTeam, !keychainBlocked else { return unavailable(errSecInteractionNotAllowed) }
    guard !account.isEmpty else { return unavailable(errSecParam) }
    var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    switch method {
    case "keyRead":
      q[kSecReturnData as String] = true
      q[kSecMatchLimit as String] = kSecMatchLimitOne
      var out: AnyObject?
      let status = SecItemCopyMatching(q as CFDictionary, &out)
      if status == errSecItemNotFound { return nil }
      guard status == errSecSuccess else { return unavailable(status) }
      guard let data = out as? Data, let text = String(data: data, encoding: .utf8) else { return unavailable(errSecDecode) }
      return text
    case "keyWrite":
      // Preserve the item's access list. Never delete an existing key to replace it.
      guard let data = value?.data(using: .utf8) else { return unavailable(errSecParam) }
      var status = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
      if status == errSecItemNotFound {
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        status = SecItemAdd(q as CFDictionary, nil)
      }
      guard status == errSecSuccess else { return unavailable(status) }
      return true
    case "keyDelete":
      let status = SecItemDelete(q as CFDictionary)
      guard status == errSecSuccess || status == errSecItemNotFound else { return unavailable(status) }
      return true
    default:
      return FlutterMethodNotImplemented
    }
  }

  // MARK: Bonjour: phones announcing _ghostmsg._tcp on this network (android DeskService.kt).

  private func browse() {
    if browser != nil { return }
    let b = NetServiceBrowser()
    b.delegate = self
    browser = b
    b.searchForServices(ofType: "_ghostmsg._tcp.", inDomain: "local.")
  }

  private func stopBrowsing() {
    browser?.stop()
    browser = nil
    services.removeAll()
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    publish()
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }

  /// A phone announced itself: it is told to Dart once its address is known (resolved).
  func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
    services.append(service)
    service.delegate = self
    service.resolve(withTimeout: 5)
  }

  func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
    services.removeAll { $0 == service }
    publish()
  }

  func netServiceDidResolveAddress(_ sender: NetService) { publish() }

  func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
    // It announced and could not be reached by name: asked again while it is still announced.
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
      guard let self = self, self.services.contains(sender) else { return }
      sender.resolve(withTimeout: 5)
    }
  }

  /// Every phone found and resolved: its name, its port, and its addresses as numbers.
  private func publish() {
    let list: [[String: Any]] = services.compactMap { s in
      guard s.port > 0 else { return nil }
      var addresses: [String] = []
      for data in s.addresses ?? [] {
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let ok = data.withUnsafeBytes { raw -> Bool in
          guard let base = raw.baseAddress else { return false }
          return getnameinfo(base.assumingMemoryBound(to: sockaddr.self), socklen_t(data.count), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0
        }
        if ok { addresses.append(String(cString: host)) }
      }
      if addresses.isEmpty, let name = s.hostName { addresses.append(name) }
      if addresses.isEmpty { return nil }
      return ["name": s.name, "port": s.port, "addresses": addresses]
    }
    sink?(list)
  }
}

/// A frame of the video at [path], a tenth of the way in (at least a second, never past the first minute), as a CGImage
/// at most 480 across.
func videoFrameImage(_ path: String) -> CGImage? {
  let asset = AVURLAsset(url: URL(fileURLWithPath: path))
  let secs = CMTimeGetSeconds(asset.duration)
  let at = secs.isFinite && secs > 0 ? min(max(secs * 0.1, min(1, secs / 2)), 60) : 1
  let gen = AVAssetImageGenerator(asset: asset)
  gen.appliesPreferredTrackTransform = true
  gen.maximumSize = CGSize(width: 480, height: 480)
  gen.requestedTimeToleranceBefore = CMTime(seconds: 2, preferredTimescale: 600)
  gen.requestedTimeToleranceAfter = CMTime(seconds: 2, preferredTimescale: 600)
  return try? gen.copyCGImage(at: CMTime(seconds: at, preferredTimescale: 600), actualTime: nil)
}

/// The same frame as a PNG's bytes, for Dart; nil where the video can't be read.
func videoFramePNG(_ path: String) -> Data? {
  guard let cg = videoFrameImage(path) else { return nil }
  return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
}

/// The Mac's own notifications for the app (lib/desktop/notices.dart). The Mac
/// app told of a new message with its sound and the number on its dock icon alone: nothing said who wrote or what,
/// and with the window out of sight nothing was seen at all.
///
/// Shown by Notification Center, one per conversation (a newer one takes the older one's place, by its key). Never
/// while the app is in front, where the message is on the screen. With no sound of its own: the app plays its own
/// (lib/sounds.dart), which the person can change or switch off. Pressed, the app comes forward and Dart is told
/// which one, to open that conversation. What Notification Center still holds goes once the app is brought forward.
final class DeskNotices: NSObject, UNUserNotificationCenterDelegate {
  static let shared = DeskNotices()

  /// Tells Dart a notification was pressed, by its key: set once the channel to Dart is up (DeskChannels).
  var tell: ((String) -> Void)?

  /// Whether Dart has asked for what was pressed before it was listening ("noticesReady"): from then on it is told
  /// as it happens. Until then the newest one pressed is kept, since the app may have been opened by pressing it.
  private var ready = false
  private var pending: String?
  private var attached = false

  /// Notification Center, where this is the app in its bundle: it has none to give a bare program (a test's).
  private var center: UNUserNotificationCenter? {
    Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
  }

  /// Listens for a notification pressed, from the app's start: macOS hands a press that opened the app to the
  /// delegate it finds as the app finishes starting. And clears what is still shown each time the app is brought
  /// forward: it is all in front of the person then.
  func attach() {
    guard !attached, let center else { return }
    attached = true
    center.delegate = self
    NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
      self?.center?.removeAllDeliveredNotifications()
    }
  }

  /// Asks macOS whether the app may show notifications: its own question the first time, and after that its answer
  /// as it stands in System Settings › Notifications. [done] is told on the main thread.
  func ask(_ done: @escaping (Bool) -> Void) {
    guard let center else { return done(false) }
    center.requestAuthorization(options: [.alert]) { granted, _ in
      DispatchQueue.main.async { done(granted) }
    }
  }

  /// Shows [title] over [body] under [key]. [done] is told false where nothing was shown: the app is in front, or
  /// the person has its notifications off.
  func show(key: String, title: String, body: String, done: @escaping (Bool) -> Void) {
    if key.isEmpty || NSApp.isActive { return done(false) }
    ask { [weak self] granted in
      guard granted, let center = self?.center else { return done(false) }
      let content = UNMutableNotificationContent()
      content.title = title
      content.body = body
      content.threadIdentifier = key
      content.userInfo = ["key": key]
      center.add(UNNotificationRequest(identifier: key, content: content, trigger: nil)) { error in
        DispatchQueue.main.async { done(error == nil) }
      }
    }
  }

  /// Takes away what was shown under [key], and what is about to be.
  func clear(key: String) {
    center?.removePendingNotificationRequests(withIdentifiers: [key])
    center?.removeDeliveredNotifications(withIdentifiers: [key])
  }

  /// Dart is listening: the key of one pressed before it was, if any.
  func takePending() -> String? {
    ready = true
    defer { pending = nil }
    return pending
  }

  /// macOS asks how to show one that comes while the app is running: as a banner and in Notification Center, and
  /// not at all while the app is in front ([show] sends none then; one may come as the app is brought forward).
  func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
    DispatchQueue.main.async { completionHandler(NSApp.isActive ? [] : [.banner, .list]) }
  }

  /// One was pressed (not put away): the app comes forward with its window, and Dart is told which, now or once it
  /// is listening.
  func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
    let key = response.notification.request.content.userInfo["key"] as? String
    let pressed = response.actionIdentifier == UNNotificationDefaultActionIdentifier
    DispatchQueue.main.async {
      if pressed, let key {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0 is MainFlutterWindow }) {
          if window.isMiniaturized { window.deminiaturize(nil) }
          window.makeKeyAndOrderFront(nil)
        }
        if self.ready, let tell = self.tell { tell(key) } else { self.pending = key }
      }
      completionHandler()
    }
  }
}

// MARK: - A security key as the app lock's second step

/// A YubiKey or any FIDO2 key as the app lock's optional second step (lib/app_lock/security_key.dart, whose top says
/// what each call takes and gives: `lockKeyCan`, `lockKeyMake`, `lockKeyAsk`). Only the key is spoken to here: the
/// signature is checked in Dart, against the public key the lock keeps, so nothing here decides whether the lock opens.
/// Apple makes the client data itself (with the challenge in it), so the `clientDataHash` Dart passes is not used, and
/// `clientData` goes back for Dart to hash. Apple lets the app ask for satellite.im's credentials only where its
/// entitlements name `webcredentials:satellite.im` and satellite.im's apple-app-site-association names the app
/// (apps/website/public/.well-known). Cancelled, timed out, refused or failed: nil.
final class DeskSecurityKey: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
  /// The one asking, kept until the key has answered: the controller does not keep its delegate.
  private static var asking: DeskSecurityKey?
  private let done: ([String: Any]?) -> Void
  private var controller: ASAuthorizationController?

  private init(done: @escaping ([String: Any]?) -> Void) { self.done = done }

  /// Whether this device can be asked for a security key at all.
  static func can() -> Bool {
    #if targetEnvironment(simulator)
    // The Simulator reaches no key, over NFC or a port.
    return false
    #elseif os(macOS)
    // Without the associated domain (a build signed with no profile: Debug's ad-hoc one, or Developer ID without the
    // VPN's profiles) macOS refuses every request for satellite.im, so the lock is not offered a key it can't use.
    return hasWebCredentials()
    #else
    return true
    #endif
  }

  #if os(macOS)
  /// Whether this copy was signed with `webcredentials:satellite.im` among its associated domains.
  private static func hasWebCredentials() -> Bool {
    guard let task = SecTaskCreateFromSelf(nil),
          let value = SecTaskCopyValueForEntitlement(task, "com.apple.developer.associated-domains" as CFString, nil) else { return false }
    return (value as? [String])?.contains { $0 == "webcredentials:satellite.im" || $0.hasPrefix("webcredentials:satellite.im?") } ?? false
  }
  #endif

  static func make(_ args: [String: Any], done: @escaping ([String: Any]?) -> Void) {
    guard can(), asking == nil,
          let rp = args["rpId"] as? String,
          let user = (args["userId"] as? String).flatMap(unb64),
          let challenge = (args["challenge"] as? String).flatMap(unb64) else { return done(nil) }
    let name = args["userName"] as? String ?? "Uplink"
    let provider = ASAuthorizationSecurityKeyPublicKeyCredentialProvider(relyingPartyIdentifier: rp)
    let request = provider.createCredentialRegistrationRequest(challenge: challenge, displayName: name, name: name, userID: user)
    request.credentialParameters = [ASAuthorizationPublicKeyCredentialParameters(algorithm: .ES256)]
    request.userVerificationPreference = .discouraged
    request.attestationPreference = .none
    request.residentKeyPreference = .discouraged
    run(request, done: done)
  }

  static func ask(_ args: [String: Any], done: @escaping ([String: Any]?) -> Void) {
    guard can(), asking == nil,
          let rp = args["rpId"] as? String,
          let challenge = (args["challenge"] as? String).flatMap(unb64) else { return done(nil) }
    let ids = (args["ids"] as? [String] ?? []).compactMap(unb64)
    guard !ids.isEmpty else { return done(nil) }
    let provider = ASAuthorizationSecurityKeyPublicKeyCredentialProvider(relyingPartyIdentifier: rp)
    let request = provider.createCredentialAssertionRequest(challenge: challenge)
    request.allowedCredentials = ids.map {
      ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor(credentialID: $0, transports: ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor.Transport.allSupported)
    }
    request.userVerificationPreference = .discouraged
    run(request, done: done)
  }

  private static func run(_ request: ASAuthorizationRequest, done: @escaping ([String: Any]?) -> Void) {
    let one = DeskSecurityKey(done: done)
    let controller = ASAuthorizationController(authorizationRequests: [request])
    controller.delegate = one
    controller.presentationContextProvider = one
    one.controller = controller
    asking = one
    controller.performRequests()
  }

  private func finish(_ answer: [String: Any]?) {
    DispatchQueue.main.async {
      self.done(answer)
      self.controller = nil
      if DeskSecurityKey.asking === self { DeskSecurityKey.asking = nil }
    }
  }

  func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
    if let made = authorization.credential as? ASAuthorizationSecurityKeyPublicKeyCredentialRegistration {
      // The attestation object is CBOR: {fmt, attStmt, authData}. Dart reads the key out of authData.
      guard let attestation = made.rawAttestationObject, let auth = DeskSecurityKey.authData(of: attestation) else { return finish(nil) }
      finish(["id": DeskSecurityKey.b64(made.credentialID), "pub": NSNull(), "authData": DeskSecurityKey.b64(auth)])
    } else if let signed = authorization.credential as? ASAuthorizationSecurityKeyPublicKeyCredentialAssertion {
      // The signature is DER already, as Dart wants it.
      finish([
        "id": DeskSecurityKey.b64(signed.credentialID),
        "authData": DeskSecurityKey.b64(signed.rawAuthenticatorData),
        "sig": DeskSecurityKey.b64(signed.signature),
        "clientData": DeskSecurityKey.b64(signed.rawClientDataJSON),
      ])
    } else {
      finish(nil)
    }
  }

  func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
    finish(nil)
  }

  func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
    #if os(macOS)
    return NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first ?? NSWindow()
    #else
    let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
    return windows.first { $0.isKeyWindow } ?? windows.first ?? UIWindow()
    #endif
  }

  static func b64(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
  }

  static func unb64(_ text: String) -> Data? {
    var s = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while s.count % 4 != 0 { s += "=" }
    return Data(base64Encoded: s)
  }

  /// The `authData` byte string of a CBOR attestation object (a map with text keys); nil where it has none.
  static func authData(of object: Data) -> Data? {
    let bytes = [UInt8](object)
    var at = 0
    /// The head at `at`: major type and its argument; nil past the end or for what this never needs.
    func head() -> (Int, Int)? {
      guard at < bytes.count else { return nil }
      let first = bytes[at]; at += 1
      let major = Int(first >> 5), info = Int(first & 31)
      if info < 24 { return (major, info) }
      let size: Int
      switch info { case 24: size = 1; case 25: size = 2; case 26: size = 4; case 27: size = 8; default: return nil }
      guard at + size <= bytes.count else { return nil }
      var n = 0
      for _ in 0..<size { n = (n << 8) | Int(bytes[at]); at += 1 }
      return n < 0 ? nil : (major, n)
    }
    /// Steps over one item; false where it can't.
    func skip() -> Bool {
      guard let (major, n) = head() else { return false }
      switch major {
      case 0, 1, 7: return true
      case 2, 3:
        guard n <= bytes.count - at else { return false }
        at += n
        return true
      case 4: for _ in 0..<n { if !skip() { return false } }; return true
      case 5: for _ in 0..<(n * 2) { if !skip() { return false } }; return true
      case 6: return skip()
      default: return false
      }
    }
    guard let (major, count) = head(), major == 5 else { return nil }
    for _ in 0..<count {
      guard let (kind, length) = head() else { return nil }
      // An attestation object's keys are all text.
      guard kind == 3, length <= bytes.count - at else { return nil }
      let key = String(bytes: bytes[at..<(at + length)], encoding: .utf8)
      at += length
      if key == "authData" {
        guard let (valueKind, size) = head(), valueKind == 2, size <= bytes.count - at else { return nil }
        return Data(bytes[at..<(at + size)])
      }
      if !skip() { return nil }
    }
    return nil
  }
}
