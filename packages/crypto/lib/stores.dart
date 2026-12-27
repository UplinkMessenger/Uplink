/// Somewhere to keep a few things by their names: the system's store for secrets, or an ordinary one.
abstract class FsStore {
  Future<String?> read(String name);
  Future<void> write(String name, String value);
}

/// An [FsStore] in memory, for a test.
class MemoryFsStore implements FsStore {
  final Map<String, String> kept = {};
  int writes = 0;
  @override
  Future<String?> read(String name) async => kept[name];
  @override
  Future<void> write(String name, String value) async {
    writes++;
    kept[name] = value;
  }
}
