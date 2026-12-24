part of 'command_palette.dart';

/// One immutable row order for the lifetime of the worker. Only strings and
/// dates cross the isolate boundary. Actions remain attached to the live hits.
class _MessageSession {
  _MessageSession(this.snapshot, this.rows, this.filtered, WorkerFactory factory) {
    worker = factory((snapshot: snapshot, length: rows.length, row: (int i) => rows[i].searchRow));
  }

  final Snapshot snapshot;
  final List<_Hit> rows;
  final bool filtered;
  late final MessageWorker worker;
  MessageQuery? query;
  MessageReply? reply;
  bool submit = false;
}

extension _MessageRanking on _CommandPreviewState {
  WorkerFactory? get _factory => CommandPalette.debugSearchWorker ?? platformSearch;

  bool get _canRankAside =>
      !_workerFailed &&
      _factory != null &&
      _profile.isNotEmpty &&
      _profile == widget.owner._tasks._bound &&
      _library == widget.owner._tasks.library;

  // Avoid constructing sixty previews, avatars and highlighted labels at
  // every keystroke. TravelScope still owns the one moving selection mark.
  Widget _messageList(Tokens t, DateTime today) {
    final hits = _hits;
    return ClipRect(
      child: TravelScope(
        ms: Pace.small,
        child: CustomScrollView(
          controller: _scroll,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(21, 15, 17, 5),
                child: _line(t, _kindLabel.toUpperCase(), 11),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(9, 0, 9, 10),
              sliver: SliverList.builder(
                itemCount: hits.length,
                findChildIndexCallback: (key) {
                  final i = hits.indexWhere((hit) => ValueKey(hit.id) == key);
                  return i < 0 ? null : i;
                },
                itemBuilder: (_, i) => DrawnFor(
                  key: ValueKey(hits[i].id),
                  of: [hits, i, i == _cursor, today, t],
                  builder: (_) => _result(t, i, hits[i]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Home, End and wraparound can select a row outside the built range.
  // Jump near it, then align the actual row after layout (including text scaling).
  void _revealMessage(int index) {
    if (!_scroll.hasClients) return;
    final hits = _hits;
    final fraction = index / (hits.length - 1);
    _scroll.jumpTo(fraction * _scroll.position.maxScrollExtent);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _hits != hits || _cursor != index || _ranking) return;
      final target = _keys[hits[index].id]?.currentContext;
      if (target != null) Scrollable.ensureVisible(target, alignment: fraction);
    });
  }

  void _retireSession() {
    _session?.worker.close();
    _session = null;
  }

  void _submit() {
    if (_ranking) {
      _session?.submit = true;
    } else {
      _run(_entered);
    }
  }

  List<_Hit>? _rankMessages(List<_Hit>? subset, {required bool keep}) {
    _index.asked = true;
    if (_reload?.isActive ?? false) return null;
    if (_next != null || _again) {
      // A block, sign-out or filter change must remove ineligible hits now,
      // while the replacement source is still being read. Recheck the
      // current index without starting a worker for a retiring snapshot.
      if (!keep) return null;
      return _index.rank(subset ?? _index._messages.values, fold(_plain.trim()));
    }
    final snapshot = (epoch: widget.owner._tasks._epoch, revision: _index.revision);
    try {
      if (_session?.snapshot != snapshot ||
          _session!.filtered != (subset != null) ||
          (subset != null && !listEquals(_session!.rows, subset))) {
        _retireSession();
        _session = _MessageSession(snapshot, subset ?? _index._messages.values.toList(growable: false), subset != null, _factory!);
      }
      _retainSession = true;
      final session = _session!;
      final text = _plain.trim();
      if (session.query?.text != fold(text)) {
        final q = MessageQuery(snapshot, ++_requestId, text);
        session.query = q;
        session.reply = null;
        session.submit = false;
        final result = session.worker.find(q);
        if (result is Future<MessageReply?>) {
          unawaited(_resolve(session, q, result, keep: keep));
        } else if (!_accept(session, q, result)) {
          return _recover(subset);
        }
      }
    } catch (_) {
      return _recover(subset);
    }
    final session = _session!;
    final reply = session.reply;
    if (reply == null) return null;
    _index.total = reply.total;
    return [for (final slot in reply.slots) session.rows[slot]];
  }

  // Retry via the stateless UTF-16 Rust operation, including malformed
  // strings that cannot round-trip through the compact UTF-8 index.
  List<_Hit> _recover(List<_Hit>? subset) {
    _workerFailed = true;
    _retireSession();
    return _index.rank(subset ?? _index._messages.values, fold(_plain.trim()));
  }

  bool _accept(_MessageSession session, MessageQuery q, MessageReply? reply) {
    if (reply == null || !reply.validFor(q, session.rows.length)) return false;
    for (final slot in reply.slots) {
      final hit = session.rows[slot];
      if (!identical(_index._messages[hit.id], hit)) return false;
    }
    session.reply = reply;
    return true;
  }

  Future<void> _resolve(_MessageSession session, MessageQuery q, Future<MessageReply?> pending, {required bool keep}) async {
    MessageReply? reply;
    try {
      reply = await pending.timeout(const Duration(seconds: 3));
    } catch (_) {
      // The isolate owns its handle until the call returns.
    }
    if (!mounted ||
        session != _session ||
        session.query != q ||
        _library != widget.owner._tasks.library ||
        _profile != widget.owner._tasks._bound ||
        widget.owner._tasks._epoch != q.snapshot.epoch ||
        _index.revision != q.snapshot.revision) {
      return;
    }
    final submit = session.submit;
    session.submit = false;
    if (!_accept(session, q, reply)) {
      _workerFailed = true;
      _retireSession();
    }
    _redraw(keep: keep);
    if (submit && !_ranking) {
      final id = _requestId, selected = _entered, current = _session;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            !_ranking &&
            _requestId == id &&
            _session == current &&
            identical(selected, _entered) &&
            fold(_plain.trim()) == q.text) {
          _run(selected);
        }
      });
    }
  }
}
