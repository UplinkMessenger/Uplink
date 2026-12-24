import 'package:uplink_crypto/forward_secrecy.dart' show FsStore;

/// Kept for the same name as the io half's (kept_files_io.dart): a browser keeps nothing in folders, so it is unused.
String? keptBase;

/// Shared startup code can ask for a cache directory. Browsers have none.
Future<Null> keptDir(String name) async => null;

/// In a browser (kept_files.dart): no files, and so no ledger, which a browser has no direct route to compare anyway.
FsStore? ledgerFiles() => null;

/// And nowhere to keep which route each person was last on (routes_kept.dart): a browser starts each time knowing none.
FsStore? routesFiles() => null;
