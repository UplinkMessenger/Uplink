/// The device's copy of the phone rows. The core keeps their order and knows which copy of a row is current.
library;

import 'dart:async';

import 'package:uplink_core/uplink_core.dart';

import '../app_core.dart';
import '../sms.dart';

class PhoneList {
  PhoneList(Core? running) : _own = running == null ? AppCore() : null {
    _core = running ?? _own!.running;
    _core.add(_part);
  }

  static int _last = 0;
  final _view = ++_last;
  final AppCore? _own;
  late final Core _core;
  late final _part = CorePart(
    begin: (_) {
      if (_held.isNotEmpty) _page(_held, start: true, last: true).ignore();
    },
  );
  List<Conversation> _held = const [];
  DateTime? floor;

  Future<PhonePage> _page(List<Conversation> lot, {required bool start, required bool last, DateTime? floor, List<int> gone = const []}) =>
      _core.listPage(
        view: _view,
        start: start,
        last: last,
        floor: floor?.millisecondsSinceEpoch,
        gone: gone,
        lot: [for (final c in lot) (id: c.id, at: c.date.millisecondsSinceEpoch, pinned: c.pinned)],
      );

  Future<List<Conversation>> read(
    List<Conversation> lot, {
    required bool start,
    required bool last,
    DateTime? floor,
    List<int> gone = const [],
  }) async {
    final page = await _page(lot, start: start, last: last, floor: floor, gone: gone);
    this.floor = page.floor == null ? null : DateTime.fromMillisecondsSinceEpoch(page.floor!);
    final changed = {...page.gone, for (final place in page.put) lot[place.from].id};
    final left = _held.where((it) => !changed.contains(it.id)).iterator;
    final next = <Conversation>[];
    for (final place in page.put) {
      while (next.length < place.index && left.moveNext()) {
        next.add(left.current);
      }
      next.add(lot[place.from]);
    }
    while (left.moveNext()) {
      next.add(left.current);
    }
    return _held = next;
  }

  void patch(List<Conversation> rows) => _held = rows;

  void remove(List<Conversation> rows, Set<int> gone) {
    _held = rows;
    _page(const [], start: false, last: false, gone: gone.toList()).ignore();
  }

  void dispose() {
    _core.remove(_part);
    unawaited(_core.listPagesEnd(_view));
    unawaited(_own?.end());
  }
}
