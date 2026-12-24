/// The computer's own place for secrets where it isn't a Mac: Windows' Data Protection (DPAPI) and Linux's Secret
/// Service (GNOME Keyring, KWallet, KeePassXC). A Mac keeps them in its Keychain (macos/Runner), which this stands in
/// for on the others ([MacPlatform.keyRead], [MacPlatform.keyWrite], [MacPlatform.keyDelete]).
///
/// Before this (the audit of 2026-12-14, Matt's finding) Windows and Linux had none: every write to the Keychain
/// failed there, and the account's recovery words, its password key, the key its devices share and the identity's
/// key went into the app's folder as they are, readable by anything run as the person or any copy of the folder.
library;

export 'system_vault_io.dart' if (dart.library.js_interop) 'system_vault_web.dart';
