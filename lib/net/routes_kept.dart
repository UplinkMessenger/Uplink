import 'package:uplink_crypto/stores.dart' show FsStore;
import 'package:uplink_core/uplink_core.dart' show Turns, CorePart, networkFiles;
import '../app_core.dart';

/// The device's route history stays outside backups.
class RoutesKept {
  RoutesKept({required this.store, required this.host}) {
    host.routeFiles = store;
  }
  static final name = networkFiles().routes;
  final FsStore store;
  final AppCore host;
  // After a core restart the switchboard is reattached first. Restore the
  // file too so changes made after the restart still reach the store.
  Future<void>? _reading;
  int _attempt = 0;
  late final _part = CorePart(begin: (_) {
    _reading = _load(++_attempt);
    _reading!.ignore();
  });

  Future<void> read() {
    if (_reading == null) host.running.add(_part);
    return _reading!;
  }

  Future<void> _load(int attempt) async {
    String? text;
    try {
      text = await store.read(name);
    } catch (_) {
      // The core can still keep subsequent changes on this device.
    }
    if (_attempt == attempt && identical(host.routeFiles, store)) await host.running.routesRead(text);
  }

  Future<void> flush() async {
    await host.running.netSave();
    await host.networkWrites;
  }

  Future<void> wipe() async {
    _detach();
    try {
      await host.running.routesWipe();
      await host.networkWrites;
    } finally {
      dispose();
    }
  }

  void _detach() {
    _attempt++;
    if (_reading != null) host.running.remove(_part);
  }

  void dispose() {
    _detach();
    if (identical(host.routeFiles, store)) host.routeFiles = null;
  }

  static Future<void> forget(FsStore store) => store.write(name, '');
}
