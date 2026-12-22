// What macos/Runner's and ios/Runner's files take from Flutter and from WebRTC, as far as tool/ci/mac_media.test.mjs
// goes: the app's own files are compiled as they are, against this in place of the frameworks.
import AVFoundation

public protocol FlutterBinaryMessenger {}
public struct NoMessenger: FlutterBinaryMessenger { public init() {} }

public typealias FlutterResult = (Any?) -> Void
public let FlutterMethodNotImplemented = NSObject()

public final class FlutterError: NSObject {
  public let code: String, message: String?, details: Any?
  public init(code: String, message: String?, details: Any?) { (self.code, self.message, self.details) = (code, message, details) }
}

public final class FlutterMethodCall: NSObject {
  public let method: String, arguments: Any?
  public init(_ method: String, _ arguments: Any?) { (self.method, self.arguments) = (method, arguments) }
}

/// Keeps what each channel is answered by, for the programs to call it as Dart would.
public final class FlutterMethodChannel: NSObject {
  public typealias Handler = (FlutterMethodCall, @escaping FlutterResult) -> Void
  public private(set) static var handlers: [String: Handler] = [:]
  private let name: String
  public init(name: String, binaryMessenger: FlutterBinaryMessenger) { self.name = name }
  public func setMethodCallHandler(_ handler: Handler?) { FlutterMethodChannel.handlers[name] = handler }
  public func invokeMethod(_ method: String, arguments: Any?) {}
}

public typealias FlutterEventSink = (Any?) -> Void
public protocol FlutterStreamHandler: AnyObject {
  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError?
  func onCancel(withArguments arguments: Any?) -> FlutterError?
}
public final class FlutterEventChannel: NSObject {
  public init(name: String, binaryMessenger: FlutterBinaryMessenger) {}
  public func setStreamHandler(_ handler: FlutterStreamHandler?) {}
}
public final class FlutterStandardTypedData: NSObject {
  public let data: Data
  public init(bytes data: Data) { self.data = data }
}

public protocol RTCAudioRenderer: AnyObject { func render(pcmBuffer: AVAudioPCMBuffer) }
public final class RTCAudioTrack: NSObject {
  public func add(_ renderer: RTCAudioRenderer) {}
  public func remove(_ renderer: RTCAudioRenderer) {}
}
public final class FlutterWebRTCPlugin: NSObject {
  public static func sharedSingleton() -> FlutterWebRTCPlugin? { nil }
  public func remoteTrack(forId id: String) -> Any? { nil }
}
