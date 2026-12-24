import Foundation
import Security

// The app's KeychainItems.swift tried on a keychain of the test's own: items <what> <keychain> <account>. It says the
// status of what was asked. Nothing is asked of whoever is at the Mac: what would need them fails instead.
@main
enum Items {
  static func main() {
    let args = CommandLine.arguments
    var keychain: SecKeychain?
    SecKeychainOpen(args[2], &keychain)
    SecKeychainUnlock(keychain, 4, "test", true)
    SecKeychainSetUserInteractionAllowed(false)
    var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "uplink-keychain-test", kSecAttrAccount as String: args[3]]
    if args[1] == "add" {
      query[kSecUseKeychain as String] = keychain!
      query[kSecValueData as String] = Data("one".utf8)
      print(SecItemAdd(query as CFDictionary, nil))
      return
    }
    query[kSecMatchSearchList as String] = [keychain!]
    switch args[1] {
    case "read":
      query[kSecReturnData as String] = true
      var out: AnyObject?
      print(SecItemCopyMatching(query as CFDictionary, &out))
    case "plain": print(SecItemDelete(query as CFDictionary))
    case "delete": print(KeychainItems.delete(query))
    default: exit(2)
    }
  }
}
