import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'motion.dart';

/// **Unfold**, for a short column (or a row) whose parts come and go: one that comes opens where it stands and one that
/// goes closes up from where it stood, while the rest only make room. What is there in the first frame is simply there.
///
/// A part is known by its key, or by its type where it has none ([same] says otherwise). A change of more than [most]
/// at once is another list, not something that came, and [group] says outright when it is one: neither moves.
class Comings extends StatefulWidget {
  const Comings({
    super.key,
    required this.children,
    this.axis = Axis.vertical,
    this.from,
    this.cross = CrossAxisAlignment.stretch,
    this.same,
    this.most = 6,
    this.rise = Pace.rise,
    this.ms = Pace.medium,
    this.group,
  });
  final List<Widget> children;
  final Axis axis;

  /// The edge each opens from: by default the one before it.
  final Alignment? from;
  final CrossAxisAlignment cross;
  final bool Function(Widget a, Widget b)? same;
  final int most, ms;
  final double rise;
  final Object? group;

  @override
  State<Comings> createState() => _ComingsState();
}

/// One part, and whether it came after the first frame or is on its way out.
class _Part {
  _Part(this.child, {this.came = false}) : id = _next++;
  static int _next = 0;
  final int id;
  Widget child;
  final bool came;
  bool gone = false;
}

class _ComingsState extends State<Comings> {
  late List<_Part> _parts = [for (final c in widget.children) _Part(c)];

  bool _same(Widget a, Widget b) => Widget.canUpdate(a, b) && (widget.same?.call(a, b) ?? true);

  @override
  void didUpdateWidget(Comings old) {
    super.didUpdateWidget(old);
    final here = [for (final p in _parts) if (!p.gone) p], next = widget.children;
    if (widget.group != old.group) {
      _parts = [for (final c in next) _Part(c)];
    } else if (!_stay(here, next)) {
      _match(here, next);
    }
  }

  /// Most rebuilds change nothing about who is here: each part takes its new self, and that is all.
  bool _stay(List<_Part> here, List<Widget> next) {
    if (here.length != next.length) return false;
    for (var i = 0; i < next.length; i++) {
      if (!Widget.canUpdate(here[i].child, next[i])) return false;
    }
    for (var i = 0; i < next.length; i++) {
      here[i].child = next[i];
    }
    return true;
  }

  void _match(List<_Part> here, List<Widget> next) {
    // The longest run both have in common, in order: what stays.
    final n = here.length, m = next.length;
    final run = [for (var i = 0; i <= n; i++) List.filled(m + 1, 0)];
    for (var i = n - 1; i >= 0; i--) {
      for (var j = m - 1; j >= 0; j--) {
        run[i][j] = _same(here[i].child, next[j]) ? run[i + 1][j + 1] + 1 : math.max(run[i + 1][j], run[i][j + 1]);
      }
    }
    final kept = run[0][0];
    final still = Pace.still(context) || (kept == 0 && n > 0) || math.max(n, m) - kept > widget.most;
    final now = <_Part>[], out = <_Part>[], came = <Widget>[];

    // Between two that stay: one of the same kind takes the place of one that went, and the rest go or come.
    void close() {
      while (out.isNotEmpty || came.isNotEmpty) {
        final p = out.isEmpty ? null : out.removeAt(0), w = came.isEmpty ? null : came.removeAt(0);
        if (p != null && w != null && Widget.canUpdate(p.child, w)) {
          now.add(p..child = w);
          continue;
        }
        if (p != null && !still) now.add(p..gone = true);
        if (w != null) now.add(_back(w, still) ?? _Part(w, came: !still));
      }
    }

    var i = 0, j = 0;
    while (i < n || j < m) {
      if (i < n && j < m && _same(here[i].child, next[j])) {
        close();
        now.add(here[i++]..child = next[j++]);
      } else if (j < m && (i == n || run[i][j + 1] >= run[i + 1][j])) {
        came.add(next[j++]);
      } else {
        out.add(here[i++]);
      }
    }
    close();
    // What was already leaving stays beside what it stood after.
    if (!still) {
      for (var at = 0; at < _parts.length; at++) {
        final p = _parts[at];
        if (!p.gone || now.contains(p)) continue;
        now.insert(at == 0 ? 0 : now.indexOf(_parts[at - 1]) + 1, p);
      }
    }
    _parts = now;
  }

  /// One that comes again while it is still on its way out turns round, and is not there twice.
  _Part? _back(Widget w, bool still) {
    if (still) return null;
    for (final p in _parts) {
      if (p.gone && _same(p.child, w)) {
        return p
          ..gone = false
          ..child = w;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => Flex(
    direction: widget.axis,
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: widget.cross,
    children: [
      for (final p in _parts)
        Unfold(
          key: ValueKey(p.id),
          axis: widget.axis,
          from: widget.from ?? (widget.axis == Axis.vertical ? Alignment.topCenter : Alignment.centerLeft),
          rise: widget.rise,
          ms: widget.ms,
          onInsert: p.came,
          onGone: () => _forget(p),
          child: p.gone ? null : p.child,
        ),
    ],
  );

  /// It has closed up: its place is no longer kept.
  void _forget(_Part p) {
    if (mounted && p.gone) setState(() => _parts.remove(p));
  }
}
