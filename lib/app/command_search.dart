import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../compute/palette.dart';
import '../kit/fold.dart';

/// Never put a room seed, file key or message body in a saved reference.
String paletteId(List<Object?> parts) => base64Url.encode(sha256.convert(utf8.encode(jsonEncode(parts))).bytes);

enum Facet {
  from(label: 'From'),
  place(label: 'In'),
  tag(label: 'Tag'),
  has(label: 'Has'),
  when(label: 'When'),
  network(label: 'Network'),
  status(label: 'Status');

  const Facet({required this.label});
  final String label;
  String get prefix => switch (this) {
    place => 'in',
    network => 'on',
    status => 'is',
    _ => name,
  };
}

@immutable
class FilterValue {
  const FilterValue(this.field, this.id, this.label);
  final Facet field;
  final String id, label;
  @override
  int get hashCode => Object.hash(field, id);
  @override
  bool operator ==(Object other) => other is FilterValue && other.field == field && other.id == id;
  List<String> toJson() => [field.name, id, label];
  factory FilterValue.read(List v) => FilterValue(Facet.values.byName(v[0]), v[1], v[2]);
  factory FilterValue.personal(String text) => FilterValue(Facet.tag, 'own:${fold(text.trim())}', text.trim());
}

const withFile = FilterValue(Facet.has, 'file', 'File');
const withImage = FilterValue(Facet.has, 'image', 'Image');
const withLink = FilterValue(Facet.has, 'link', 'Link');
const unreadValue = FilterValue(Facet.status, 'unread', 'Unread');
const readValue = FilterValue(Facet.status, 'read', 'Read');
const draftValue = FilterValue(Facet.status, 'draft', 'Draft');
const selfValue = FilterValue(Facet.from, 'self', 'You');
const todayValue = FilterValue(Facet.when, 'today', 'Today');
const yesterdayValue = FilterValue(Facet.when, 'yesterday', 'Yesterday');
const weekValue = FilterValue(Facet.when, 'week', 'This week');
const sevenValue = FilterValue(Facet.when, '7d', 'Last 7 days');
const monthValue = FilterValue(Facet.when, '30d', 'Last 30 days');
const fixedFilters = [
  withFile,
  withImage,
  withLink,
  unreadValue,
  readValue,
  draftValue,
  selfValue,
  todayValue,
  yesterdayValue,
  weekValue,
  sevenValue,
  monthValue,
];

/// Calendar days, including across clock changes.
Iterable<FilterValue> dateFilters(DateTime stamp, DateTime now) sync* {
  final d = stamp.toLocal(), n = now.toLocal();
  final days = DateTime.utc(n.year, n.month, n.day).difference(DateTime.utc(d.year, d.month, d.day)).inDays;
  if (days < 0) return;
  if (days == 0) yield todayValue;
  if (days == 1) yield yesterdayValue;
  if (days < n.weekday) yield weekValue;
  if (days < 7) yield sevenValue;
  if (days < 30) yield monthValue;
}

class SearchSpec {
  SearchSpec(this.text, Iterable<FilterValue> filters, {this.kind = 'all', this.deep = false, this.scope})
    : filters = Set.unmodifiable(filters);
  final String text, kind;
  final Set<FilterValue> filters;
  final bool deep;
  final String? scope;
  Map<String, dynamic> toJson() => {'q': text, 'f': filters.toList(), 'k': kind, 'd': deep, 's': scope};
  factory SearchSpec.read(Map m) =>
      SearchSpec(m['q'], (m['f'] as List).cast<List>().map(FilterValue.read), kind: m['k'], deep: m['d'] == true, scope: m['s']);
}

/// Per-snapshot inverted lists. Start with the smallest candidate set and
/// count the requested dimension over matches before the display limit.
class FacetIndex<T extends Object> {
  final _rows = <T>[];
  final _values = <T, Set<FilterValue>>{};
  final _lookup = <FilterValue, Set<int>>{};
  final _options = <Facet, Set<FilterValue>>{};
  Iterable<T> get all => _rows;
  Iterable<FilterValue> options(Facet key) => _options[key] ?? const <FilterValue>{};
  Set<FilterValue> values(T row) => _values[row] ?? const {};
  void add(T row, Iterable<FilterValue> values) {
    final fields = values.toSet();
    final slot = _values.containsKey(row) ? _rows.indexOf(row) : _rows.length;
    if (slot == _rows.length) {
      _rows.add(row);
    } else {
      for (final previous in _values[row]!) {
        _lookup[previous]?.remove(slot);
      }
    }
    _values[row] = fields;
    for (final value in fields) {
      (_lookup[value] ??= {}).add(slot);
      (_options[value.field] ??= {}).add(value);
    }
  }

  Iterable<T> matching(Iterable<FilterValue> filters, {Facet? except}) {
    final groups = <Facet, List<Set<int>>>{};
    for (final value in filters) {
      if (value.field != except) (groups[value.field] ??= []).add(_lookup[value] ?? const <int>{});
    }
    if (groups.isEmpty) return all;
    // A single posting is already in encounter order. No set operation needed.
    if (groups.length == 1 && groups.values.single.length == 1) {
      return groups.values.single.single.map((i) => _rows[i]);
    }
    return intersectPostings(_rows.length, groups.values.toList()).map((i) => _rows[i]);
  }

  Map<FilterValue, int> counts(
    Facet key,
    Iterable<FilterValue> filters,
    bool Function(T) accepts, {
    Map<FilterValue, List<T>>? examples,
    Iterable<T> Function(Iterable<T>)? search,
  }) {
    final eligible = matching(filters, except: key).where(accepts);
    final rows = (search?.call(eligible) ?? eligible).toList(growable: false);
    final ids = <FilterValue, int>{};
    final pairs = <int>[];
    for (var i = 0; i < rows.length; i++) {
      for (final value in values(rows[i])) {
        if (value.field != key) continue;
        pairs.add(ids.putIfAbsent(value, () => ids.length));
        pairs.add(i);
      }
    }
    final counts = countValues(pairs, ids.length);
    final totals = <FilterValue, int>{};
    for (final entry in ids.entries) {
      final at = entry.value * 5;
      final count = totals[entry.key] = counts[at];
      if (examples != null) {
        examples[entry.key] = [for (var i = 1; i <= count && i <= 4; i++) rows[counts[at + i]]];
      }
    }
    return totals;
  }
}

class ParsedSearch {
  ParsedSearch(this.text, this.filters, this.pending, this.fragment);
  final String text, fragment;
  final Set<FilterValue> filters;
  final Facet? pending;
  static final _operator = RegExp(r'(?:^|\s)(from|in|tag|has|when|on|is):("[^"]*"|[^\s"]*)', caseSensitive: false);
  static bool hasOperator(String text) => text.contains(':') && _operator.hasMatch(text);
  factory ParsedSearch.parse(String input, Iterable<FilterValue> Function(Facet) options) {
    final filters = <FilterValue>{};
    Facet? pending;
    var fragment = '';
    final text = input.replaceAllMapped(_operator, (m) {
      final field = Facet.values.firstWhere((f) => f.prefix == m[1]!.toLowerCase());
      final value = fold(m[2]!.replaceAll('"', '').replaceFirst(RegExp(r'^#'), ''));
      if (value.isNotEmpty) {
        final exact = selectRows(
          options(field),
          MatchMode.exact,
          value,
          (v) => MatchFields(fold(v.label), other: v.id),
          limit: 2,
        ).items;
        if (exact.length == 1) {
          filters.add(exact.single);
          return ' ';
        }
      }
      if (m.end == input.length) {
        pending = field;
        fragment = value;
        return ' ';
      }
      return m[0]!;
    }).trim();
    return ParsedSearch(text, filters, pending, fragment);
  }
}

enum SearchTrigger { manual, arrival, weekday }

enum SearchEffect { review, remind, digest }

class SavedSearch {
  SavedSearch(this.name, this.spec);
  final String name;
  final SearchSpec spec;
  SearchTrigger trigger = SearchTrigger.manual;
  SearchEffect? effect;
  int? enabledAt;
  int? lastMorning;
  final Map<String, int> processed = {};
  bool get enabled => enabledAt != null;

  void configure(SearchTrigger when, SearchEffect? then) {
    trigger = when;
    effect = then;
    enabledAt = null;
    lastMorning = null;
    processed.clear();
  }

  bool due(DateTime now) {
    if (!enabled || effect == null || trigger == SearchTrigger.manual) return false;
    if (trigger == SearchTrigger.arrival) return true;
    final morning = DateTime(now.year, now.month, now.day, 9).millisecondsSinceEpoch;
    return now.weekday <= 5 && now.hour >= 9 && enabledAt! <= morning && (lastMorning ?? 0) < morning;
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'spec': spec,
    'trigger': trigger.name,
    'effect': effect?.name,
    'since': enabledAt,
    'last': lastMorning,
    'seen': processed,
  };
  factory SavedSearch.read(Map m) => SavedSearch(m['name'], SearchSpec.read(m['spec']))
    ..trigger = SearchTrigger.values.byName(m['trigger'])
    ..effect = m['effect'] == null ? null : SearchEffect.values.byName(m['effect'])
    ..enabledAt = m['since']
    ..lastMorning = m['last']
    ..processed.addAll(Map<String, int>.from(m['seen'] as Map));
}

typedef SearchTarget = ({String ref, int at, String? thread});

/// Local, owner-bound preferences. Only opaque references survive a run.
/// Re-resolve the results against the current visible index before display.
class SearchLibrary extends ChangeNotifier {
  SearchLibrary(this._save, {String raw = ''}) {
    if (raw.isEmpty) return;
    try {
      final m = jsonDecode(raw) as Map;
      searches.addAll((m['searches'] as List).cast<Map>().map(SavedSearch.read));
      for (final e in (m['tags'] as Map).entries) {
        tags[e.key] = (e.value as List).cast<String>().toSet();
      }
      threads.addAll(Map<String, String>.from(m['threads'] ?? const {}));
      reminders.addAll(Map<String, int>.from(m['reminders']));
      digest.addAll((m['digest'] as List).cast<String>());
    } catch (_) {
      searches.clear();
      tags.clear();
      threads.clear();
      reminders.clear();
      digest.clear();
      readable = false;
    }
  }
  final void Function(String) _save;
  bool readable = true;
  final searches = <SavedSearch>[];
  final tags = <String, Set<String>>{};
  // Resolve older tagged items from just these threads in the local cache.
  final threads = <String, String>{};
  final reminders = <String, int>{};
  final digest = <String>{};
  final _undo = <void Function()>[];
  bool get canUndo => _undo.isNotEmpty;
  bool get scheduled => searches.any((s) => s.enabled);
  bool get hasWork => scheduled || reminders.isNotEmpty;
  Iterable<String> get tagNames => tags.values.expand((s) => s).toSet();
  void commit() {
    if (!readable) return;
    threads.removeWhere((ref, _) => !tags.containsKey(ref) && !reminders.containsKey(ref) && !digest.contains(ref));
    _save(
      jsonEncode({
        'searches': searches,
        'tags': tags.map((k, v) => MapEntry(k, v.toList())),
        'threads': threads,
        'reminders': reminders,
        'digest': digest.toList(),
      }),
    );
    notifyListeners();
  }

  void toggleTag(String ref, String label, {String? thread}) {
    if (thread != null) threads[ref] = thread;
    _undo.clear();
    final existing = tags[ref] ??= {};
    final match = existing.where((t) => fold(t) == fold(label)).firstOrNull;
    if (match == null) {
      existing.add(label.trim());
    } else {
      existing.remove(match);
    }
    if (existing.isEmpty) tags.remove(ref);
    commit();
  }

  bool eligible(String ref, SearchEffect effect) => switch (effect) {
    SearchEffect.review => !(tags[ref]?.any((v) => fold(v) == 'review') ?? false),
    SearchEffect.remind => !reminders.containsKey(ref),
    SearchEffect.digest => !digest.contains(ref),
  };
  void undo() {
    for (final change in _undo.reversed) {
      change();
    }
    _undo.clear();
    commit();
  }

  void removeItem(String ref, SearchEffect effect) {
    _undo.clear();
    if (effect == SearchEffect.remind) reminders.remove(ref);
    if (effect == SearchEffect.digest) digest.remove(ref);
    commit();
  }

  int run(SavedSearch rule, Iterable<SearchTarget> targets, DateTime now, {bool automatic = false}) {
    final effect = rule.effect;
    if (!readable || effect == null || automatic && !rule.due(now)) return 0;
    final next = DateTime(now.year, now.month, now.day + 1, 9).millisecondsSinceEpoch;
    var count = 0, dirty = false;
    if (automatic && rule.trigger == SearchTrigger.weekday) {
      rule.lastMorning = now.millisecondsSinceEpoch;
      dirty = true;
    }
    for (final item in targets) {
      final ref = item.ref;
      if (automatic) {
        if (rule.trigger == SearchTrigger.arrival && item.at <= rule.enabledAt!) continue;
        if (rule.processed.containsKey(ref)) continue;
        rule.processed[ref] = item.at;
        dirty = true;
      }
      if (!eligible(ref, effect)) continue;
      if (item.thread != null) threads[ref] = item.thread!;
      if (count == 0) _undo.clear();
      switch (effect) {
        case SearchEffect.review:
          (tags[ref] ??= {}).add('Review');
          _undo.add(() {
            tags[ref]?.remove('Review');
            if (tags[ref]?.isEmpty ?? false) tags.remove(ref);
          });
        case SearchEffect.remind:
          reminders[ref] = next;
          _undo.add(() => reminders.remove(ref));
        case SearchEffect.digest:
          digest.add(ref);
          _undo.add(() => digest.remove(ref));
      }
      count++;
    }
    if (dirty || count > 0) commit();
    return count;
  }
}
