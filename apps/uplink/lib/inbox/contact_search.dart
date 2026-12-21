import 'dart:async';

import 'package:flutter/foundation.dart';

import '../friends/buddies.dart';
import '../friends/friends.dart';
import '../sms.dart';
import 'inbox.dart';
import 'people.dart';
import 'workspaces.dart';

/// A search lasts for one query, network selection and set of linked accounts.
/// Each source can answer independently, including when the phone is offline.
class ContactSearch extends ChangeNotifier {
  ContactSearch() {
    _sources.addListener(_changed);
    _accounts = _linked();
    _search();
  }

  final _sources = Listenable.merge([Inbox.instance.changes, Friends.instance, Buddies.instance]);
  List<InboxNetwork> get networks => Inbox.instance.ready;
  bool get hasPhone => !Sms.browser && Sms.texts;
  bool get showFilters => networks.isNotEmpty || Friends.instance.friends.isNotEmpty || Buddies.instance.friends.isNotEmpty;
  String filter = 'all';
  String query = '';
  final pending = <String>{};
  final failed = <String>{};
  final _hits = <String, List<InboxContact>>{};
  List<Map<String, String?>> _recent = const [];
  List<Map<String, String?>> _phone = const [];
  Timer? _timer;
  int _generation = 0;

  late List<(InboxNetwork, String?, String, int)> _accounts;
  List<(InboxNetwork, String?, String, int)> _linked() => [
    for (final n in networks)
      (n, n.account, n is InboxWorkspaces ? (n as InboxWorkspaces).workspaces.map((w) => w.id).join(',') : '', Object.hashAllUnordered(n.hiddenFromDirectory)),
  ];

  final _local = <InboxNetwork, (int, List<InboxContact>)>{};

  /// How many times the list has been put together ([gather]), for a test to count.
  @visibleForTesting
  static int gathered = 0;

  void _changed() {
    final now = _linked();
    final removed = filter != 'all' && (!showFilters || !{'friends', if (hasPhone) 'phone', for (final n in networks) n.id}.contains(filter));
    if (removed || !listEquals(now, _accounts)) {
      _accounts = now;
      _local.clear();
      if (removed) filter = 'all';
      _search();
    }
    notifyListeners();
  }

  void type(String value) {
    if (value.trim() == query) return;
    query = value.trim();
    _search(debounce: query.isNotEmpty);
    notifyListeners();
  }

  void select(String id) {
    if (filter == id) return;
    filter = id;
    _search();
    notifyListeners();
  }

  void retry() {
    _search();
    notifyListeners();
  }

  void _search({bool debounce = false}) {
    final generation = ++_generation;
    _timer?.cancel();
    failed.clear();
    _hits.clear();
    _phone = const [];
    final q = query;
    final ask = [for (final n in networks) if (q.isNotEmpty && (filter == 'all' || filter == n.id)) n];
    final phone = hasPhone && (filter == 'all' || filter == 'phone' || filter == 'friends');
    pending
      ..clear()
      ..addAll([if (phone) 'phone', for (final n in ask) n.id]);

    Future<void> read<T>(String source, Future<T> Function() fetch, void Function(T) take) async {
      try {
        final result = await fetch().timeout(const Duration(seconds: 8));
        if (generation == _generation) take(result);
      } catch (_) {
        if (generation == _generation) failed.add(source);
      } finally {
        if (generation == _generation) {
          pending.remove(source);
          notifyListeners();
        }
      }
    }

    void start() {
      if (phone) {
        unawaited(read('phone', () => Sms.instance.searchContacts(q), (result) {
          _phone = result;
          if (q.isEmpty) _recent = result;
        }));
      }
      for (final n in ask) {
        unawaited(read(n.id, () => n.findPeople(q), (result) => _hits[n.id] = result));
      }
    }

    if (debounce) {
      _timer = Timer(const Duration(milliseconds: 180), start);
    } else {
      start();
    }
  }

  /// Keep the original phone names and all the ways to reach a match even
  /// when the search matched a different alias. A phone search can also find
  /// contacts outside the initial list of frequently used numbers.
  List<Someone> get people {
    final book = <(String?, String?), Map<String, String?>>{
      for (final c in [..._recent, ..._phone]) (c['address'], c['name']): c,
    };
    final byDigits = {for (final c in book.values) Friends.digits(c['address'] ?? ''): c};
    final phone = <PhoneContact>[];
    for (final s in Friends.instance.friends) {
      final c = byDigits[Friends.digits(s.address)];
      phone.add(PhoneContact(
        address: s.person?.address ?? c?['address'] ?? s.address,
        name: s.person?.name ?? c?['name'],
        photo: s.person?.photo ?? c?['photo'],
        label: c?['label'],
        friend: true,
      ));
    }
    for (final c in book.values) {
      final address = c['address'] ?? '';
      // Username entries come from Uplink's friend list below, never via SMS.
      if (address.isEmpty || address.startsWith('@') || Friends.instance.isFriend(address)) continue;
      phone.add(PhoneContact(address: address, name: c['name'], photo: c['photo'], label: c['label']));
    }

    final contacts = <InboxContact>[];
    for (final n in networks) {
      final hidden = n.hiddenFromDirectory;
      if (_local[n]?.$1 != n.stamp) _local[n] = (n.stamp, n.directory);
      final unique = {for (final c in _local[n]!.$2) c.key: c};
      for (final c in _hits[n.id] ?? const <InboxContact>[]) {
        if (c.network == n.id && c.id.isNotEmpty && !hidden.contains(c.id)) unique[c.key] = c;
      }
      contacts.addAll(unique.values);
    }
    gathered++;
    final people = gather(phone, contacts);
    final listed = {for (final s in people) if (s.number != null) s.number!.toLowerCase()};
    for (final b in Buddies.instance.shownFriends) {
      final address = '@${b.username}';
      if (listed.add(address.toLowerCase())) {
        people.add(Someone(name: b.shown, number: address, friend: true, reaches: [Reach.phone(address)]));
      }
    }

    final nativeMatches = {for (final c in _phone) c['address']};
    bool matches(Someone s) {
      if (query.isEmpty) return true;
      if ((filter == 'all' || filter == 'phone' || filter == 'friends') && s.inPhone && nativeMatches.contains(s.number)) return true;
      if (filter == 'all' || filter == 'phone' || filter == 'friends') {
        return answers(s, query, includeNetworks: filter == 'all');
      }
      return s.reaches.any((r) => r.kind == filter && r.contact != null && contactAnswers(r.contact!, query));
    }
    return friendsFirst(narrowed(people, filter).where(matches).toList());
  }

  @override
  void dispose() {
    _generation++;
    _timer?.cancel();
    _sources.removeListener(_changed);
    super.dispose();
  }
}
