import 'dart:async';
import 'dart:convert';

import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/net/added_relays.dart';
import 'package:ghost_messaging/net/homes.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/net/hub_link.dart';
import 'package:ghost_messaging/net/official_relays.dart';
import 'package:uplink_core/uplink_core.dart';
import 'package:uplink_crypto/crypto.dart';

/// The relays an app knows of, for tests: what each says of itself is told here, and nothing is dialled.

/// How long one of Uplink's relays took to answer, and what it says of the others (`/mesh`); null where it doesn't answer.
typedef Meshed = ({int ms, Map<String, Object?>? mesh});

/// Uplink's relays as they stand, for a screen that shows them: said at once, by nobody's asking.
class StandingRelays extends OfficialRelays {
  /// [ms]: how long each took to answer; null where it doesn't. All take 30 ms where it is not given.
  StandingRelays([int? Function(OfficialRelay relay)? ms]) {
    stand(ms ?? (_) => 30);
  }

  void stand(int? Function(OfficialRelay relay) ms) => heard((
        relays: [for (final it in officialRelays) (hub: it.hub, known: true, up: ms(it) != null, ms: ms(it), links: const [], talks: false, place: null)],
        added: null,
      ));
}

/// The relays the person added, as they stand, for a screen that shows them.
class StandingAdded extends AddedRelays {
  StandingAdded(Map<String, ({int? ms, bool talks, RelayAt? place})> all) {
    heard((
      relays: [for (final MapEntry(:key, :value) in all.entries) (hub: key, known: true, up: value.ms != null, ms: value.ms, links: const [], talks: value.talks, place: value.place)],
      added: all.keys.toList(),
    ));
  }
}

/// The relays of one app, in a core of their own.
class RelaysApp {
  /// [ask]: how one of Uplink's answers. [dial]: what is at any other address ([greets]). [kept]: the relays that were added
  /// before. [now]: the clock, where a test moves it. [core]: one that says something of its own.
  RelaysApp({Future<Meshed?> Function(OfficialRelay relay)? ask, HubDial? dial, this.kept = '', DateTime Function()? now, AppCore? core}) : core = core ?? AppCore(now: now) {
    this.core
      ..askRelay = ((relay) async => switch (await ask?.call(relay)) {
            (:final ms, :final mesh) => (ms: ms, mesh: mesh == null ? '' : jsonEncode(mesh)),
            null => null,
          })
      ..dialElsewhere = (dial ?? ((url) async => throw StateError('nothing answers there')))
      ..beginRelays(added: kept, keep: (all) => kept = all);
  }

  final AppCore core;

  /// The relays that were added, as they are kept.
  String kept;
  late final official = OfficialRelays(core);
  late final added = AddedRelays(core);

  HubCarrier? _hub;
  Homes? _homes;

  /// Has the app be on the relay at [url], which can't be reached.
  void use(String url) {
    final signer = KeysSigner(_relay), had = _hub;
    final homes = _homes ??= Homes(signer: signer, read: (_) => '', write: (_, _) {}, core: core);
    final hub = _hub = HubCarrier(url: url, signer: signer, dial: (_) async => throw StateError('nothing answers there'), core: core);
    homes.attach(hub);
    unawaited(hub.start());
    unawaited(had?.stop());
  }

  /// Has all of them asked, as a map of them does while it is shown, until each has said how it stands.
  Future<void> look() async {
    final told = Completer<void>();
    void see() {
      final all = officialRelays.every((it) => official.statusOf(it) != null) && added.urls.every((it) => added.statusOf(it) != null);
      if (all && !told.isCompleted) told.complete();
    }

    official.closely.addListener(see);
    added.closely.addListener(see);
    await core.running.settled;
    see();
    await told.future;
    official.closely.removeListener(see);
    added.closely.removeListener(see);
  }

  Future<void> stop() async {
    official.dispose();
    added.dispose();
    _homes?.dispose();
    await _hub?.stop();
    await core.running.end();
  }
}

/// A connection to a relay at [url] that says who it is, and nothing more.
HubLink greets(String url, {bool talks = false, RelayAt? place}) => _Greeting(jsonEncode({
      'hello': 'ab' * 32,
      'relay': {'id': _relay.id, 'key': base64Encode(_relay.public), 'url': url, if (talks) 'fed': true},
      if (place != null) 'place': {'city': place.city, 'lat': place.lat, 'lon': place.lon},
    }));

final _relay = NetKeys.generate();

class _Greeting implements HubLink {
  _Greeting(String words) : said = Stream.value(words);
  @override
  final Stream<Object> said;
  @override
  void say(Object message) {}
  @override
  Future<void> close() async {}
}
