/// What the app has to do with a search, which is the core's (native/core/src/search): whose it is, what was found last,
/// and what the core asks of whoever has the list of chats.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart';

import '../account/account.dart';
import '../app_core.dart';
import '../app_lock/app_lock.dart';
import '../app_state.dart';
import '../net/net.dart';
import 'calendar.dart';

/// The searches a person saved, with their tags, reminders and digest, and what was found last. One for each core. It
/// follows who is signed in for as long as anyone listens.
class Searches extends ChangeNotifier {
  Searches._(this._app, this.seat);
  factory Searches.of(AppState app) {
    // Watching a local search library should not bring up the account and
    // relay services. They attach to this same device when the app starts.
    final seat = AppCore.beforeStart(app);
    return _of[seat] ??= Searches._(app, seat);
  }
  static final _of = Expando<Searches>();

  final AppState _app;
  final AppCore seat;
  Core get core => seat.running;

  /// Whose they are. Nobody's while the app is locked; without an account they are of the phone's own messages.
  String get profile => _profile;
  static String get _profile => searchProfile(locked: AppLock.instance.locked, device: Net.instance.id, account: Account.instance.address);
  String _begunFor = '';

  SearchLibrary library = const (readable: true, searches: [], tags: [], reminders: 0, digest: 0, canUndo: false, runs: false);
  SavedSearch? named(String? name) => library.searches.where((it) => it.name == name).firstOrNull;

  /// What the core found, more than once for one question.
  final found = ValueNotifier<SearchAnswer?>(null);

  CorePart? _part;
  late Listenable _people;
  List<StreamSubscription<Object?>> _feeds = const [];

  static const _under = 'local_search_v1_';

  void _begin() {
    _begunFor = _profile;
    core.searchBegin(_begunFor, calendar()).ignore();
  }

  void _isOther() {
    if (_begunFor == _profile) return;
    found.value = null;
    _begin();
    notifyListeners();
  }

  @override
  void addListener(VoidCallback listener) {
    if (!hasListeners) {
      if (_part == null) {
        core.add(_part = CorePart(kept: _app.withPrefix(_under), under: const [_under], keep: _app.keep, begin: (_) => _begin()));
      } else {
        _isOther();
      }
      _people = Listenable.merge([Net.instance, Account.instance, AppLock.instance])..addListener(_isOther);
      _feeds = [
        core.searchLibrary().listen((it) {
          library = it;
          notifyListeners();
        }),
        core.searchAnswer().listen((it) => found.value = it),
      ];
    }
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (hasListeners) return;
    _people.removeListener(_isOther);
    for (final feed in _feeds) {
      unawaited(feed.cancel());
    }
    _feeds = const [];
    _begunFor = '';
    core.searchBegin(_begunFor, const []).ignore();
  }
}

/// Whoever has what is searched that the core has not: the app's list of chats.
abstract interface class SearchSource {
  /// Tells the core all places there are, and hands it what those have that it has not: more of them with [deep], and of
  /// the one it is narrowed to; with [files] the person's own too; and with [anew] as if it had nothing. Whether the list
  /// of chats is there as a whole.
  Future<bool> fill({required bool anew, required bool deep, required String? scope, required bool files});

  /// All messages of a conversation that only the app can read. [near] is without asking a phone for them.
  Future<List<SearchMessage>> thread(String place, {required bool near});

  /// It is time for so many reminders.
  void due(int count);
}

mixin SearchHost implements Host {
  SearchSource? searched;

  @override
  Future<bool> searchFill({required bool anew, required bool deep, String? scope, required bool files}) async =>
      await searched?.fill(anew: anew, deep: deep, scope: scope, files: files) ?? false;
  @override
  Future<List<SearchMessage>> searchThread(String place, bool near) async => await searched?.thread(place, near: near) ?? const [];
  @override
  void searchDue(int count) => searched?.due(count);
}
