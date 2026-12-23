part of 'command_palette.dart';

const _searchMode = String.fromEnvironment('UPLINK_SEARCH', defaultValue: 'inline');
const _minRows = int.fromEnvironment('UPLINK_SEARCH_MIN_ROWS', defaultValue: 20000);

/// One immutable row order for the lifetime of the worker. Only strings and
/// dates cross the isolate boundary. Actions remain attached to the live hits.
class _MessageSession {
  _MessageSession(this.snapshot, this.rows, WorkerFactory factory, {required this.native}) {
    worker = factory((snapshot: snapshot, length: rows.length, row: (int i) => rows[i].searchRow), native: native);
  }

  final Snapshot snapshot;
  final List<_Hit> rows;
  final bool native;
  late final MessageWorker worker;
  MessageQuery? query;
  MessageReply? reply;
  bool submit = false;
}

extension _MessageRanking on _CommandPreviewState {
  WorkerFactory? get _factory => CommandPalette.debugSearchWorker ?? platformSearch;

  bool get _canRankAside {
    final injected = CommandPalette.debugSearchWorker != null;
    if (!injected && !const {'rust', 'dart', 'shadow'}.contains(_searchMode)) return false;
    return !_useInline &&
        _factory != null &&
        _index._scanned &&
        !_index.scanning &&
        !_index.resolving &&
        _index._scope == null &&
        _index._messages.isNotEmpty &&
        (_index._messages.length >= _minRows || injected) &&
        _profile.isNotEmpty &&
        _profile == widget.owner._tasks._bound &&
        _library == widget.owner._tasks.library;
  }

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

  List<_Hit>? _rankMessages({required bool keep}) {
    _index.asked = true;
    if ((_reload?.isActive ?? false) || _next != null || _again) return null;
    final snapshot = (epoch: widget.owner._tasks._epoch, revision: _index.revision);
    if (_session?.snapshot != snapshot) {
      _retireSession();
      _session = _MessageSession(
        snapshot,
        _index._messages.values.toList(growable: false),
        _factory!,
        native: !_useDart && _searchMode != 'dart',
      );
    }
    _retainSession = true;
    final session = _session!;
    final text = _plain.trim();
    if (session.query?.text != fold(text)) {
      final q = MessageQuery(snapshot, ++_requestId, text);
      session.query = q;
      session.reply = null;
      session.submit = false;
      unawaited(_resolve(session, q, keep: keep));
    }
    final reply = session.reply;
    if (reply == null) return null;
    _index.total = reply.total;
    return [for (final slot in reply.slots) session.rows[slot]];
  }

  Future<void> _resolve(_MessageSession session, MessageQuery q, {required bool keep}) async {
    MessageReply? reply;
    try {
      reply = await session.worker.find(q).timeout(const Duration(seconds: 3));
    } catch (_) {
      // A hung native call can only be retired. Its own isolate will release
      // the handle once it returns. The retry uses a separate Dart isolate.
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
    if (reply == null ||
        !reply.validFor(q, session.rows.length) ||
        !reply.slots.every((slot) {
          final hit = session.rows[slot];
          return identical(_index._messages[hit.id], hit);
        })) {
      if (session.native) {
        _useDart = true;
      } else {
        _useInline = true;
      }
      _retireSession();
    } else {
      session.reply = reply;
      session.submit = false;
    }
    _redraw(keep: keep);
    if (!submit) return;
    if (_ranking) {
      _session?.submit = true;
    } else {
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
