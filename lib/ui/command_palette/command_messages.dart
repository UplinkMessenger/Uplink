part of 'command_palette.dart';

/// The messages as they stood when something was asked of them, and what was found last.
class _MessageSession {
  _MessageSession(this.at, this.rows, {required this.filtered}) : search = _searching(rows.length, (place) => rows[place].message);

  static MessageSearch Function(int, core.SearchMessage Function(int)) get _searching => CommandPalette.debugMessageSearch ?? MessageSearch.new;

  final ({int epoch, int revision}) at;
  final List<_Hit> rows;
  final bool filtered;
  final MessageSearch search;
  String? asked;
  core.SearchFound? found;
}

extension _MessageRanking on _CommandPreviewState {
  /// Whether the messages are this account's: not while one account is left for another.
  bool get _ownMessages => _profile.isNotEmpty && _profile == widget.owner._tasks._bound && _library == widget.owner._tasks.library;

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
    _session?.search.close();
    _session = null;
  }

  void _submit() {
    if (_ranking) {
      _submitted = true;
    } else {
      _run(_entered);
    }
  }

  List<_Hit>? _rankMessages(List<_Hit>? subset, {required bool keep}) {
    _index.asked = true;
    final at = (epoch: widget.owner._tasks._epoch, revision: _index.revision);
    if (_session?.at != at || _session!.filtered != (subset != null) || (subset != null && !listEquals(_session!.rows, subset))) {
      _retireSession();
      _session = _MessageSession(at, subset ?? _index._messages.values.toList(growable: false), filtered: subset != null);
    }
    _retainSession = true;
    final session = _session!, typed = _plain.trim();
    if (session.asked != typed) {
      session
        ..asked = typed
        ..found = null;
      unawaited(_resolve(session, typed, keep: keep));
    }
    final found = session.found;
    if (found == null) return null;
    _index.total = found.total;
    return [for (final place in found.places) session.rows[place]];
  }

  Future<void> _resolve(_MessageSession session, String typed, {required bool keep}) async {
    final found = await session.search.find(typed);
    if (found == null ||
        !mounted ||
        session != _session ||
        session.asked != typed ||
        !_ownMessages ||
        widget.owner._tasks._epoch != session.at.epoch ||
        _index.revision != session.at.revision) {
      return;
    }
    final submit = _submitted;
    session.found = found;
    _redraw(keep: keep);
    _submitted = submit && _ranking;
    if (submit && !_ranking) {
      final selected = _entered;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_ranking && _session == session && session.asked == typed && identical(selected, _entered) && _plain.trim() == typed) {
          _run(selected);
        }
      });
    }
  }
}
