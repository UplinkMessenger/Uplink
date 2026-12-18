# Native features and Uplink Vault

## What reviewers approve

`ghost-plugin/4` declares a built-in feature. The canonical Vault declaration has ID `vault`, name `Vault`, minimum version `0.14.5`, permissions `["core.vault"]`, and rules `{"core":"vault"}`. This format supports one operation. It offers no code, callbacks, input fields, navigation URLs, remote settings or data return path. It cannot register SMS classifiers, workspace forms or effects. The store signs the exact package hash. The native code ships separately in the app, so a package signature does not certify a particular client binary. Review the client and its tests before approving the listing.

The kit and relay share a closed vocabulary, tested for equality. Future core operations require a client implementation, disclosure in review and installation, updated validators and a fresh consent decision. Keep existing rules fail-closed. Development mode, Try it, a listing and an unsigned installation cannot open the device vault. The native host checks the reviewed installation, current switch and generation, app lock state and account throughout a session.

## Storage and transport

- The app uses its normal device authentication prompt. Without biometrics a configured App lock PIN is required. A PIN verifies local access. It is never used as an encryption key.
- Each item is sealed with a new random 256-bit key on every save. The account-specific document contains those keys, encrypted items, collections and grants. It is sealed with the existing AES-256-GCM implementation under an account-domain key derived from fresh random material on every commit. Two alternating files allow the new file to be flushed before the OS secret store is updated. The key record selects exactly one slot. A missing or mismatched record with files present fails closed. There is no plaintext fallback.
- The key record uses Android Keystore through AccountVault, Keychain on Apple devices, DPAPI on Windows or Secret Service on Linux. The app enforces its unlock prompt. The OS key itself does not require a new biometric assertion per read. Malware running with the user’s privileges, a modified client, and rollback of both storage and the device key are outside this protection.
- A chat card contains a random 128-bit reference, mode and expiry. It carries no title, username field, password or decryption key. The owner checks an active grant against the authenticated sender ID, current accepted friendship, identity key and marked safety number. The standard sealed Uplink peer route carries the request and response. An additional ephemeral P-256 exchange binds each encrypted response to the owner, viewer, grant and request. Pending keys expire after 15 seconds or on lock.
- Serialized owner-side redemption consumes one-time grants durably before releasing data. Revocation blocks subsequent reads. A regular view refreshes every ten seconds while open and listens for change signals. A missed invalidation can leave the previous view visible until refresh or timeout. Expiry relies on device clocks. The sender must have the original device unlocked and online.
- Vault locks on loss of app focus and after one minute of local inactivity. Copy attempts to clear unchanged clipboard text after 30 seconds. Clipboard history, synced devices, screenshots and a recipient’s own copies can outlive the session. Managed Dart strings cannot reliably be wiped. Rotate shared credentials after revoking access.

## Verification

Run `flutter test test/vault_test.dart`, `cd relay && dart test test/market_core_test.dart test/market_pack_test.dart test/market_test.dart` and `node --test site-src/redesigns/*.test.mjs` from the root in separate shells. Use only fake values in testing.

Before general availability, test with two distinct verified accounts on physical devices. Check the PIN and biometric prompts, backgrounding, one-time races, clipboard replacement, revocation, stale replies, changing or blocking a friend, storage failures, switching accounts and withdrawing the plugin. An independent review of the native boundary, protocol and platform storage is recommended before using real credentials.
