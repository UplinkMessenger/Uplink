import 'package:meta/meta.dart';

/// No system vault (a browser): nothing is kept, and the callers keep their own way ([SystemVault]).
class SystemVault {
  SystemVault._();

  @visibleForTesting
  static Future<bool> Function()? usableForTest;

  @visibleForTesting
  static Future<String?> Function(String account)? readForTest;

  @visibleForTesting
  static Future<bool> Function(String account, String value)? writeForTest;

  @visibleForTesting
  static Future<bool> Function(String account)? deleteForTest;

  @visibleForTesting
  static void resetForTest() {
    usableForTest = null;
    readForTest = null;
    writeForTest = null;
    deleteForTest = null;
  }

  static Future<bool> usable() {
    final override = usableForTest;
    if (override != null) return override();
    if (readForTest != null || writeForTest != null || deleteForTest != null) return Future.value(true);
    return Future.value(false);
  }

  static Future<String?> read(String account) async {
    if (!await usable()) return null;
    final override = readForTest;
    if (override != null) return override(account);
    return null;
  }

  static Future<bool> write(String account, String value) async {
    if (!await usable()) return false;
    final override = writeForTest;
    if (override != null) return override(account, value);
    return false;
  }

  static Future<bool> delete(String account) async {
    if (!await usable()) return false;
    final override = deleteForTest;
    if (override != null) return override(account);
    return false;
  }
}
