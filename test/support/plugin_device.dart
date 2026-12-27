import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/plugins/plugin_sync.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import 'shared_record.dart';

/// A device, with its plugins as a map.
class PluginDevice extends PluginSync {
  PluginDevice(this.relay, {this.account = 'acct-1', this.packsAllowed = true, Map<String, String> had = const {}}) {
    app.keep('acct_address', account);
    had.forEach(app.keep);
  }
  final FakeRecord relay;
  @override
  String account;
  @override
  bool told = true;
  final bool packsAllowed;
  final app = AppState();

  /// Whether each plugin this device has is on (built-ins and started networks; installed packs).
  final plugins = <String, bool>{};
  final networks = <String>{}, signedIn = <String>{};
  final packVersions = <String, String>{};

  /// Plugins switched by hand here; the rest are at their defaults.
  final explicit = <String>{};

  /// The Marketplace's listings this device can see, each pack's version.
  final listings = <String, String>{};
  final fetched = <String>[], turns = <String>[];

  late final _seat = RecordSeat(relay, app);
  void open() => begin(app, _seat);
  Future<void> close() => _seat.running.end();

  @override
  List<core.PluginHere> here() => [
    for (final MapEntry(key: id, value: on) in plugins.entries)
      (id: id, on: on, signedIn: signedIn.contains(id), version: packVersions[id], chosen: explicit.contains(id) || (networks.contains(id) && on) || packVersions.containsKey(id)),
  ];

  @override
  Future<void> turn(String id, bool on) async {
    turns.add('$id ${on ? 'on' : 'off'}');
    plugins[id] = on;
    // What a switch does in the app: the registry tells plugin sync, which must tell this from the person's.
    switched(id, on);
  }

  @override
  Future<PackFetch> fetch(String packId, String? version) async {
    if (!packsAllowed) return PackFetch.never;
    final listed = listings[packId];
    if (listed == null || !PluginSync.listingWillDo(listed, version)) return PackFetch.later;
    fetched.add('$packId@$listed');
    plugins['x$packId'] = true;
    packVersions['x$packId'] = listed;
    switched('x$packId', true, version: listed);
    return PackFetch.done;
  }

  /// The person moves a switch here.
  void press(String id, bool on, {String? version}) {
    plugins[id] = on;
    explicit.add(id);
    switched(id, on, version: version);
  }

  /// A Marketplace pack is on it.
  void has(String id, String version) {
    plugins[id] = true;
    packVersions[id] = version;
  }
}
