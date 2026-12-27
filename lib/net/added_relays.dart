/// Relays people add by hand: a community relay someone runs (relay/, set up with `relay init`), kept beside Uplink's
/// own (official_relays.dart) in Settings › Routes › Relay server and the title bar's relay pill, timed while something
/// shows them, and moved to the way any relay is ([Net.useRelay], asked first with what moving means).
///
/// A relay is added only once an Uplink relay answers at the address; nothing about this install is sent to it in asking.
library;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart';

import '../app_core.dart';
import 'official_relays.dart';
import 'relay_choice.dart' show notRelayWords;

class AddedRelays extends RelaysShown {
  AddedRelays([AppCore? core]) {
    if (core != null) follow(core);
  }

  /// The app's own, which follows the device's core.
  static final AddedRelays instance = AddedRelays();

  /// What they are kept under.
  static const keptAs = 'net_relays';

  /// The relays added, oldest first.
  List<String> urls = const [];
  final Map<String, RelayStatus> _status = {};

  @override
  void heard(RelaysNow now) {
    final plan = relayAddedUpdates(previous: urls, held: _status.keys.toList(), now: now);
    urls = plan.urls;
    for (final update in plan.changes) {
      if (update.row case final i?) {
        _status[update.hub] = RelayStatus.of(now.relays[i]);
      } else {
        _status.remove(update.hub);
      }
    }
    if (plan.changed) notifyListeners();
  }

  /// How [url] answered last; null before it was asked.
  RelayStatus? statusOf(String url) => _status[url];

  /// The relays added that said where they are, for the relay map, oldest first.
  List<({String url, RelayAt place})> get placed => [
        for (final i in windowIndexes([for (final u in urls) _status[u]?.place != null]))
          (url: urls[i], place: _status[urls[i]]!.place!),
      ];

  /// As if [url] had answered with [status]: a test's or a picture's.
  @visibleForTesting
  void debugSay(String url, RelayStatus status) {
    _status[url] = status;
    notifyListeners();
  }

  /// Adds the relay at [typed] once an Uplink relay answers there. Says why it wasn't added, or null where it was (or
  /// was already).
  Future<String?> add(String typed) async => await core?.addRelay(typed);

  /// Takes [url] off the list. The relay in use stays in use: moving off it is Routes' "Go back to Uplink's relay".
  Future<void> remove(String url) async => await core?.running.relayRemove(url);

  /// The host an added relay is shown by: `relay.example.com`, with its port where that isn't the scheme's own.
  static String hostOf(String url) {
    final u = Uri.tryParse(url);
    return relayHostLabel(
      url: url,
      scheme: u?.scheme ?? '',
      host: u?.host ?? '',
      port: u != null && u.hasPort ? u.port : null,
    );
  }
}

/// Why a relay was not added, in words to show.
String notAddedWords(RelayNotAdded no, RelayWhy? why, String? said) => switch (no) {
      RelayNotAdded.noAddress => 'That isn\'t a relay server\'s address. It looks like relay.example.com or wss://relay.example.com/hub.',
      RelayNotAdded.official => 'That\'s one of Uplink\'s own relays, already listed.',
      RelayNotAdded.tooMany => 'You can keep 20 relays here. Remove one to add another.',
      RelayNotAdded.noAnswer when why == null => 'No Uplink relay answered there.',
      RelayNotAdded.noAnswer => notRelayWords(why!, said),
    };
