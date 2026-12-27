/// What a link's thing is, as it stands: what the post said of it first, then what the app itself says, asked again while
/// it is under way. Both looks draw from this.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../app_state.dart';
import '../../work/work_item.dart';
import '../../work/work_link.dart';
import '../../work/work_net.dart';
import '../common/boned.dart';
import 'work_source.dart';

/// One thing to draw.
@immutable
class WorkEntry {
  const WorkEntry(this.link, {this.copy, this.said = '', this.at, this.onMenu, this.from, this.focused = false, this.still = false});
  final WorkLink link;

  /// What the post it came in says of it (lib/work/work_from_card.dart).
  final WorkItem? copy;

  /// The post's own words over it: "Anonymous added in User Feedback".
  final String said;

  /// When it was posted, in a list of posts.
  final DateTime? at;

  /// The menu of the message it came in.
  final VoidCallback? onMenu;

  /// Who is asked, where not whoever [WorkHere.source] says: a circle's Notion.
  final WorkSource? from;

  /// The message it came in was gone to: a search's hit, a reply's original.
  final bool focused;

  /// Shown as it is, and nobody asked: the example in Settings.
  final bool still;

  String get key => link.key;
  WorkSource? source(AppState app) => still ? null : from ?? WorkHere.source(app, link);
}

/// What is known of a [WorkEntry].
@immutable
class WorkSeen {
  const WorkSeen({this.item, this.waiting = false, this.error});
  final WorkItem? item;

  /// Asked, and nothing to show yet.
  final bool waiting;
  final WorkError? error;
}

class WorkWatch extends StatefulWidget {
  const WorkWatch({super.key, required this.entry, required this.builder, this.onSeen});
  final WorkEntry entry;
  final Widget Function(BuildContext context, WorkSeen seen, VoidCallback again) builder;

  /// Told once an answer has come, outside of any build.
  final void Function(WorkEntry entry, WorkSeen seen)? onSeen;

  @override
  State<WorkWatch> createState() => _WorkWatchState();
}

class _WorkWatchState extends State<WorkWatch> {
  WorkSource? _from;
  Timer? _again;
  WorkItem? _item;
  WorkError? _error;
  bool _waiting = false;

  /// Counted up with every question, so a late answer to an earlier one is not drawn over a newer.
  int _asked = 0;
  Object? _version;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _settle();
  }

  @override
  void didUpdateWidget(WorkWatch old) {
    super.didUpdateWidget(old);
    final other = old.entry.link.key != widget.entry.link.key;
    if (other) _error = null;
    // Drawn again: what is kept answers at once, and is asked for anew where it is old.
    _settle(other: true);
  }

  void _settle({bool other = false}) {
    if (Boned.within(context)) return;
    final from = widget.entry.source(AppState.of(context));
    if (from != _from) {
      _from?.changes.removeListener(_told);
      _from = from;
      _error = null;
      from?.changes.addListener(_told);
      other = true;
    }
    if (other || _version != from?.version) _ask(first: true);
  }

  /// The accounts changed, or something was done to it: asked again, which costs nothing where the answer is kept.
  void _told() {
    if (mounted) _ask();
  }

  void _ask({bool first = false, bool fresh = false}) {
    _again?.cancel();
    final link = widget.entry.link, from = _from, mine = ++_asked;
    core.WorkWatchReply finish({bool? prepared, WorkTrouble? trouble, bool moving = false}) =>
        core.workWatchFinish(request: mine, current: _asked, prepared: prepared, trouble: trouble?.name, moving: moving);
    _version = from?.version;
    void now(VoidCallback set) => first ? set() : setState(set);
    final ready = from?.ready ?? false;
    final reads = ready && from!.reads(link);
    final kept = ready && !reads ? null : from?.shown(link);
    final plan = core.workWatchPlan(source: from != null, ready: ready, reads: reads, kept: kept != null, error: _error != null);
    if (from == null || plan.next == 'stop') {
      now(() {
        _item = null;
        _error = null;
        _waiting = false;
      });
      return;
    }
    now(() {
      // What was read as someone else is never kept up while the next is asked.
      _item = kept;
      if (plan.clear) _error = null;
      // Why it couldn't be read stands until there is something else to say.
      _waiting = plan.waiting;
    });
    if (plan.next == 'prepare') {
      // Where there are accounts, reading the vault says so itself. Where there are none, or it can't be read, this does.
      from.prepare().then((_) {}, onError: (_) {}).whenComplete(() {
        if (!mounted) return;
        final reply = finish(prepared: from.ready);
        if (reply.action == core.WorkWatchAction.read) _ask();
        if (reply.action == core.WorkWatchAction.idle) setState(() => _waiting = false);
      });
      return;
    }
    from.read(link, fresh: fresh).then((item) {
      if (!mounted) return;
      final reply = finish(moving: item.moving);
      if (reply.action != core.WorkWatchAction.item) return;
      if (!identical(item, _item) || _waiting || _error != null) {
        setState(() {
          _item = item;
          _waiting = false;
          _error = null;
        });
      }
      _tell();
      if (reply.refresh case final delay?) _again = Timer(Duration(milliseconds: delay), () => mounted ? _ask() : null);
    }, onError: (Object e) {
      final error = e is WorkError ? e : const WorkError(WorkTrouble.odd);
      if (!mounted || finish(trouble: error.trouble).action != core.WorkWatchAction.error) return;
      setState(() {
        _item = null;
        _waiting = false;
        _error = error;
      });
      _tell();
    });
  }

  void _tell() => widget.onSeen?.call(widget.entry, _seen);

  /// The app's own word where there is one, else the post's.
  WorkSeen get _seen => WorkSeen(item: _item ?? widget.entry.copy, waiting: _waiting && widget.entry.copy == null, error: _error);

  @override
  void dispose() {
    _again?.cancel();
    _from?.changes.removeListener(_told);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _seen, () => _ask(fresh: true));
}
