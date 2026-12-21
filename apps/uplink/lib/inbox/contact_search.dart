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
    _inbox.addListener(_changed);
    _friends.addListener(_friendsChanged);
    _accounts = _linked();
    _hadPhone = hasPhone;
    _search();
  }

  // Told apart: a friend's change always shows here, while most of what a network says (someone typing, a receipt,
  // a message) changes nobody in the list.
  final _inbox = Inbox.instance.changes;
  final _friends = Listenable.merge([Friends.instance, Buddies.instance]);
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

  /// [people] as last put together, until something it is made from changes: null says to make it again. Whatever
  /// sets it null tells the listeners too.
  List<Someone>? _people;

  /// The linked accounts [_people] was made for ([_linked]), so a page drawn again for a reason of its own still sees
  /// a block or a sign-out that nobody told of.
  List<(InboxNetwork, String?, String, int)>? _peopleFor;
  late bool _hadPhone;

  void _friendsChanged() {
    _people = null;
    _changed();
  }

  /// A network said something. The page is drawn again only where that changed who is listed or how: the accounts
  /// linked, or someone in a network's [InboxNetwork.directory]. The directory is still read at each telling, which is
  /// little next to putting the list together and drawing the page.
  void _changed() {
    final now = _linked();
    final removed = filter != 'all' && (!showFilters || !{'friends', if (hasPhone) 'phone', for (final n in networks) n.id}.contains(filter));
    if (removed || !listEquals(now, _accounts)) {
      _accounts = now;
      _local.clear();
      if (removed) filter = 'all';
      _search();
    } else if (_people != null) {
      for (final n in networks) {
        final had = _local[n];
        if (had?.$1 == n.stamp) continue;
        final there = n.directory;
        // Left as it was read before where it differs: [people] reads it again as it makes the list.
        if (had == null || !_sameContacts(had.$2, there)) {
          _people = null;
          break;
        }
        _local[n] = (n.stamp, there);
      }
    }
    // The Phone filter is offered by this, which no listener tells of.
    if (_hadPhone != hasPhone) {
      _hadPhone = hasPhone;
      _people = null;
    }
    if (_people == null) notifyListeners();
  }

  /// Whether two readings of a network's people list the same people, in the same order, each as they were: every
  /// field of [InboxContact], which has no == of its own.
  static bool _sameContacts(List<InboxContact> a, List<InboxContact> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final x = a[i], y = b[i];
      if (identical(x, y)) continue;
      if (x.network != y.network || x.id != y.id || x.name != y.name || x.number != y.number || x.avatar != y.avatar ||
          x.handle != y.handle || x.workspace != y.workspace || x.workspaceName != y.workspaceName || x.fromLookup != y.fromLookup) {
        return false;
      }
    }
    return true;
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
    _people = null;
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
        if (generation == _generation) {
          take(result);
          _people = null;
        }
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
    final had = _people, linked = _linked();
    if (had != null && listEquals(linked, _peopleFor)) return had;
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
    _peopleFor = linked;
    return _people = friendsFirst(narrowed(people, filter).where(matches).toList());
  }

  @override
  void dispose() {
    _generation++;
    _timer?.cancel();
    _inbox.removeListener(_changed);
    _friends.removeListener(_friendsChanged);
    super.dispose();
  }
}
