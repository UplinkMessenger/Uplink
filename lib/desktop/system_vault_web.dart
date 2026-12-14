/// No system vault (a browser): nothing is kept, and the callers keep their own way ([SystemVault]).
class SystemVault {
  SystemVault._();
  static Future<bool> usable() async => false;
  static Future<String?> read(String account) async => null;
  static Future<bool> write(String account, String value) async => false;
  static Future<bool> delete(String account) async => false;
}
