import Foundation
import Security

/// Deleting from the login Keychain, for DeskChannels.swift. Apart from it, so that the test can compile this alone
/// (tool/ci/mac_keychain.test.mjs).
enum KeychainItems {
  /// Deletes what [query] names. Its class, service and account have to be in it: nothing else narrows what goes.
  ///
  /// An item notes the app that made it by its path as well. Where no app is there any more and this one has been
  /// updated since, SecItemDelete refuses it for good (errSecInvalidOwnerEdit), though the same app, by its identifier
  /// and team, still reads and changes it. So it was for everything kept while the app was "Ghost Messaging.app": a
  /// phone paired then could not be unpaired. Such an item is found and deleted by its reference instead.
  static func delete(_ query: [String: Any]) -> OSStatus {
    let status = SecItemDelete(query as CFDictionary)
    guard status == errSecInvalidOwnerEdit else { return status }
    var all = query
    all[kSecReturnRef as String] = true
    all[kSecMatchLimit as String] = kSecMatchLimitAll
    var found: CFTypeRef?
    let looked = SecItemCopyMatching(all as CFDictionary, &found)
    // Of several, those before the one refused may have gone already.
    if looked == errSecItemNotFound { return errSecSuccess }
    guard looked == errSecSuccess, let items = found as? [AnyObject], !items.isEmpty else { return status }
    for item in items {
      guard CFGetTypeID(item) == SecKeychainItemGetTypeID() else { return status }
      let gone = SecKeychainItemDelete(item as! SecKeychainItem)
      guard gone == errSecSuccess || gone == errSecItemNotFound else { return gone }
    }
    return errSecSuccess
  }
}
