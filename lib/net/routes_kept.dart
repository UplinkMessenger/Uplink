import 'package:uplink_crypto/stores.dart' show FsStore;
import 'package:uplink_core/uplink_core.dart' show Turns, networkFiles;
import '../app_core.dart';

/// The device's route history stays outside backups.
class RoutesKept {
  RoutesKept({required this.store, required this.host}) {
    host.routeFiles = store;
  }
  static final name = networkFiles().routes;
  final FsStore store;
  final AppCore host;
  Future<void> read() async {
    final text = await store.read(name) ?? '';
    if (identical(host.routeFiles, store)) await host.running.routesRead(text);
  }

  Future<void> flush() async {
    await host.running.netSave();
    await host.networkWrites;
  }

  Future<void> wipe() async {
    await host.running.routesWipe();
    await host.networkWrites;
    dispose();
  }

  void dispose() {
    if (identical(host.routeFiles, store)) host.routeFiles = null;
  }

  static Future<void> forget(FsStore store) => store.write(name, '');
}
