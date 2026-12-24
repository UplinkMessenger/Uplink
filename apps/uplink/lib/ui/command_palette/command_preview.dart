part of 'command_palette.dart';

/// Plain build (`--dart-define=GHOST_PLAIN=true`): no blur behind the palette scrim.
const bool _commandGlacierPlainEnv = bool.fromEnvironment('GHOST_PLAIN');

@visibleForTesting
bool? debugCommandPlainBackdrop;

bool get _commandGlacierPlain => debugCommandPlainBackdrop ?? _commandGlacierPlainEnv;

/// Graphite's desktop search. All results and scoped history belong to a
/// single opening of this overlay.
class _CommandPreview extends StatefulWidget {
  const _CommandPreview({super.key, required this.owner});
  final CommandPaletteState owner;

  @override
  State<_CommandPreview> createState() => _CommandPreviewState();
}

class _CommandPreviewState extends State<_CommandPreview> {
  final _portal = OverlayPortalController();
  final _field = FocusNode(debugLabel: 'Search Uplink');
  final _focus = FocusScopeNode(debugLabel: 'Command palette', traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop);
  final _text = TextEditingController();
  final _scroll = ScrollController();
  final _keys = <String, GlobalKey>{};
  final _history = <int, Future<List<Message>>>{};
  late _PaletteIndex _index;

  /// The index made anew from the latest news, read beside the one on the screen, which stays until this has read
  /// everything; that one's [_PaletteIndex.generation] as it was begun; and whether there has been more news since.
  _PaletteIndex? _next;
  _MessageSession? _session;
  bool _windowed = false, _workerFailed = false, _retainSession = false;

  /// The rows on the screen are not the answer to what is typed: a worker has that still to give, so none of them can be
  /// opened. Rows that are the answer stay ones to open while they are ranked again for news.
  bool _ranking = false;

  /// Enter was pressed for what is typed before its answer came. It opens the answer's first row.
  bool _submitted = false;
  int _requestId = 0;
  int _nextAt = 0;
  bool _again = false;

  /// What is on the screen comes from messages and files, which take a while to read.
  bool _reads = false;
  late final _library = widget.owner._tasks.library;
  late final _updates = _Sources();
  Timer? _batch, _reload;
  final _active = <FilterValue>{};
  final _examples = <String, List<_Hit>>{};
  ParsedSearch? _parsed;
  _Panel? _panel;
  Facet? _picker;
  String _base = '';
  String _error = '';
  SavedSearch? _editing;
  _Hit? _tagging;
  SearchEffect? _collection;
  String get _plain => _parsed?.text ?? _raw;
  Set<FilterValue> get _chosen => {..._active, ...?_parsed?.filters};
  bool get _advanced => _scope?.results == null && (_kind == _Kind.all || _kind == _Kind.messages || _kind == _Kind.files);
  bool get _choosing => _panel != null || _parsed?.pending != null;
  SearchSpec get _spec => SearchSpec(_plain, _chosen, kind: _kind.name, scope: _scope?.placeId, deep: _index.deep);
  String get _raw {
    if (_panel != null) return _base;
    return _original;
  }

  final _opener = FocusManager.instance.primaryFocus;
  _Kind _filter = _Kind.all;
  _Hit? _scope;
  _Hit? _filesScope;
  List<_Hit> _hits = const [];
  int _cursor = -1;
  bool _provisional = false;
  bool _waiting = false, _driveLoading = false;
  Future<VoiceChannel?>? _drive;
  (_PaletteIndex, int)? _driveFor;
  String? _problem;
  bool _unavailable = false;
  _Hit? get _selected => _cursor < 0 ? null : _hits[_cursor];

  /// The row that was chosen and is not among those found while its place is still being read.
  String? _wanted;

  /// The row shown as chosen, while the rows have been made again by themselves and are not on the screen yet.
  ({_Hit? hit})? _shown;

  /// What Enter opens: the row shown as chosen, never one that has just come in its place.
  _Hit? get _entered => switch (_shown) {
    (:final hit) when hit?.id != _selected?.id || hit?.title != _selected?.title => null,
    _ => _selected,
  };
  String get _query => _choosing ? '' : _plain;
  String get _original {
    final text = _text.text.trim();
    if (_scope?.results == null) return text.replaceFirst(RegExp(r'^[@#>]\s*'), '');
    return _kind == _Kind.people ? text.replaceFirst(RegExp(r'^@\s*'), '') : text;
  }

  String get _kindLabel => _scope?.results != null && _kind == _Kind.people ? 'Members'.t : _kind.label.t;
  _Kind? get _prefix => _panel != null || _scope?.results != null
      ? null
      : switch (_text.text.trimLeft().characters.firstOrNull) {
          '@' => _Kind.people,
          '#' => _Kind.spaces,
          '>' => _Kind.actions,
          _ => null,
        };
  _Kind get _kind => _prefix ?? _filter;
  bool get _home => !_choosing && _collection == null && _chosen.isEmpty && _kind == _Kind.all && _scope == null && _query.isEmpty;

  @override
  void initState() {
    super.initState();
    _index = _PaletteIndex(widget.owner)..load(_searchIn);
    _updates.addListener(_sourceChanged);
    _library.addListener(_libraryChanged);
    var source = widget.owner.widget.search?._source;
    if (source?.id == 'quick:digest') {
      _collection = SearchEffect.digest;
      _index.deep = true;
      source = null;
    }
    if (source != null && source.results != null) {
      _scope = source;
      _filter = source.kind;
    }
    _refresh();
    _portal.show();
    FocusManager.instance.addEarlyKeyEventHandler(_key);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _field.requestFocus();
      if (source != null && source.results == null) unawaited(_searchIn(source));
    });
  }

  @override
  void didUpdateWidget(_CommandPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    _refresh(keep: true);
  }

  @override
  void dispose() {
    _retireSession();
    _updates.dispose();
    _library.removeListener(_libraryChanged);
    _batch?.cancel();
    _reload?.cancel();
    FocusManager.instance.removeEarlyKeyEventHandler(_key);
    _focus.dispose();
    _field.dispose();
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _redraw({bool keep = false, Set<(String, String)> left = const {}}) => setState(() => _refresh(keep: keep, left: left));

  void _sourceChanged() {
    // A source change invalidates a pending reply immediately, before the
    // 300 ms rebuild timer fires. One that has come is on the screen, and
    // stays there to be opened until the news has been read.
    if (_session != null && _session!.reply == null) _retireSession();
    if (_reload?.isActive ?? false) return;
    _reload = Timer(const Duration(milliseconds: 300), () {
      if (!mounted || _scope?.results != null) return;
      final scope = _scope;
      final next = _PaletteIndex(widget.owner)
        ..load(_searchIn)
        ..deep = _index.deep;
      if (scope == null) {
        _history.clear();
        if (_reads) return _readBeside(next);
        _index = next;
        _next = null;
      } else {
        final source = next.destinations.where((h) => h.id == scope.id && h.placeId == scope.placeId).firstOrNull;
        if (source == null) {
          // An explicitly opened archived thread is absent from the global list.
          if (!(_scope?.row.conversation?.archived ?? false)) {
            _close();
            return;
          }
        } else if (scope.row.conversation == null) {
          _scope = source..jump = scope.jump;
          _index = next;
        } else if (!_waiting && (source.date != scope.date || source.row.conversation!.unread != scope.row.conversation!.unread)) {
          _scope = source..jump = scope.jump;
          // The rows on the screen stay until the thread has been read again, and with them the one chosen.
          _index = next
            ..prepare(source)
            ..total = _index.total;
          _history.remove(source.row.conversation!.id);
          unawaited(_loadThread(source, localOnly: true));
          return;
        } else {
          _index.invalidate();
        }
      }
      _redraw(keep: true);
    });
  }

  /// Reads [next] beside the index on the screen, so that no row found, and not the one chosen, goes and comes back
  /// for each piece of news. What is from a place that is gone does go, at once.
  void _readBeside(_PaletteIndex next) {
    final filtered = _choosing || _collection != null || _chosen.isNotEmpty;
    final left = _index.leave(next, filtered: filtered);
    if (_next == null && !_index.scanning) {
      _next = next;
      _nextAt = _index.generation;
    } else {
      // One is being read still. It is not begun again: this news is looked at once more after it.
      _next?.leave(next, filtered: filtered);
      _again = true;
    }
    if (left.isNotEmpty || filtered) _redraw(keep: true, left: left);
    if (_next == next) _readNext();
    // Someone waits for an answer: from what has been read already, not after the news, which may never stop coming.
    if (_ranking && _next != null && _session == null) _redraw(keep: true);
  }

  /// Reads on in [_next], and puts it in the place of the one on the screen once it has all that is asked of that: the
  /// messages and files, what the filters go by, the threads kept and My files.
  void _readNext() {
    final next = _next!..prepare(null);
    if (!next.scanning && _index._facets != null) next.ensureFacets();
    if (!next.scanning) _restoreKept(next);
    if (next.resolving) return;
    if (next.scanning) return _continueScan();
    if (_driveFor == (_index, _index.generation) && !_driveLoading) {
      if (_index.drive case final drive?) next.addDrive(drive);
      _driveFor = (next, next.generation);
    }
    _index = next;
    _next = null;
    _redraw(keep: true);
  }

  void _libraryChanged() {
    for (final index in [_index, ?_next]) {
      index.invalidate();
      index.resolved = false;
    }
    if (mounted) _redraw(keep: true);
  }

  // Personal tags and collections can outlive the latest phone snippet.
  // Query only explicitly saved threads, and only from the on-device cache.
  void _restoreKept([_PaletteIndex? of]) {
    final index = of ?? _index;
    if (_scope != null || index.scanning || index.resolving || index.resolved || _library.threads.isEmpty) return;
    if (_collection == null &&
        _parsed?.pending != Facet.tag &&
        !(_panel == _Panel.picker && _picker == Facet.tag) &&
        !_chosen.any((v) => v.field == Facet.tag && v.id.startsWith('own:'))) {
      return;
    }
    final missing = index.missingThreads(_library.threads.keys.toSet()).toList();
    index.resolved = true;
    if (missing.isEmpty) return;
    index.resolving = true;
    final version = index.generation;
    bool current() =>
        mounted && (_index == index || _next == index) && version == index.generation && _library == widget.owner._tasks.library;
    unawaited(() async {
      for (final h in missing) {
        if (!current()) return;
        try {
          final messages = await Sms.instance.messages(h.row.conversation!.id, localOnly: true);
          if (!current()) return;
          if (index.destinations.contains(h)) index.restoreKept(h, messages);
        } catch (_) {
          // A removed or unavailable thread contributes no visible content.
        }
      }
      if (current()) {
        index.resolving = false;
        _index == index ? _redraw(keep: true) : _continueScan();
      }
    }());
  }

  void _continueScan() {
    if (_batch?.isActive ?? false) return;
    if (!_index.scanning && _next == null) {
      if (_again) _sourceChanged();
      _again = false;
      return;
    }
    _batch = Timer(const Duration(milliseconds: 4), () {
      if (!mounted) return;
      if (!_index.scanning) return _next == null ? _continueScan() : _readNext();
      _index.prepare(_scope);
      if (_index.scanning) {
        _continueScan();
      } else {
        _redraw(keep: true);
      }
    });
  }

  void _close() {
    _retireSession();
    widget.owner.widget.onOpenChange(false);
    final prev = _opener;
    if (prev != null && prev.context != null && prev.canRequestFocus) prev.requestFocus();
  }

  void _run(_Hit? hit) {
    if (_ranking || hit == null || !hit.enabled) return;
    // Blocked, hidden or signed out of a moment ago, before the news of that has been read.
    if (hit.content && !_index.visible(hit)) return;
    if (_library != widget.owner._tasks.library || _profile != widget.owner._tasks._bound) return;
    if (hit.id.startsWith('quick:')) {
      hit.row.run();
      return;
    }
    if (hit.id == 'key:search') {
      _reset();
      return;
    }
    if (hit.id != 'do:search-current') _close();
    hit.row.run();
  }

  /// [keep]: made again by itself, not for something the person did, so the row chosen stays that. [left]: the places
  /// that are gone from the index since.
  void _refresh({bool keep = false, Set<(String, String)> left = const {}}) {
    // The person has gone on to something else with the one on the screen (one chat, older messages): the one made from
    // the latest news is begun again for that.
    if (_next case final next? when _scope != null || _index.generation != _nextAt) {
      _index = next..resetContent(older: _index.deep);
      _next = null;
      if (_scope != null) _sourceChanged();
    }
    final preserve = keep && !_provisional;
    final was = _selected, wanted = preserve ? _wanted ?? was?.id : null;
    _examples.clear();
    _index.asked = false;
    // A tab or filter change may reuse the same in-flight query. An Enter
    // intended for the old view must not open a row from the new one.
    if (!keep) _submitted = false;
    _retainSession = false;
    List<_Hit>? results;
    _unavailable = false;
    try {
      results = _results(keep: keep);
    } on SearchUnavailable {
      _unavailable = true;
      _index.total = 0;
      _retainSession = false;
      results = const [];
    }
    if (!_retainSession) _retireSession();
    if (results == null) {
      if (!keep) _ranking = true;
      _reads = true;
      // What is gone, or may not be shown any more, does not wait for the worker.
      final hits = [
        for (final h in _hits)
          if (!left.contains(((h.parent ?? h).id, (h.parent ?? h).account)) && (_collection == null || _index.available(h))) h,
      ];
      if (keep && hits.length < _hits.length) _place(hits, was, wanted, keep: true, preserve: preserve);
      _continueScan();
      return;
    }
    _ranking = false;
    _windowed = _kind == _Kind.messages && _session?.reply != null && results.length > 16;
    _reads = _index.asked || results.any((h) => h.content);
    _place(results, was, wanted, keep: keep, preserve: preserve);
    final token = (_index, _index.generation);
    if (_driveFor != token) _driveLoading = false;
    if (_driveFor != token &&
        _scope == null &&
        (_kind == _Kind.files ||
            (_kind == _Kind.all &&
                (_plain.length >= 2 ||
                    _chosen.isNotEmpty ||
                    _collection != null ||
                    _panel == _Panel.picker ||
                    _parsed?.pending != null))) &&
        myFilesHere()) {
      _driveFor = token;
      _driveLoading = true;
      unawaited(_loadDrive(token));
    }
  }

  /// Puts [hits] on the screen. To [preserve] is to leave the row chosen before ([was], or [wanted] while that is being
  /// read) the one chosen.
  void _place(List<_Hit> hits, _Hit? was, String? wanted, {required bool keep, required bool preserve}) {
    _hits = hits;
    _restoreKept();
    _continueScan();
    final visible = _hits.map((hit) => hit.id).toSet();
    _keys.removeWhere((id, _) => !visible.contains(id));
    widget.owner._rows = {for (final hit in _hits) hit.id: hit.row};
    int at(String? id) => _hits.indexWhere((h) => h.id == id && h.enabled);
    _cursor = at(wanted);
    _wanted = _cursor < 0 && (_index.scanning || _index.resolving || _waiting || _next != null) ? wanted : null;
    if (_cursor < 0 && preserve) _cursor = at(was?.id);
    // Local files can appear before the first message ranking. The automatic
    // first choice should follow the top result until the scan finishes.
    _provisional = _cursor < 0 && _wanted == null && _index.scanning;
    if (_cursor < 0) _cursor = _hits.indexWhere((h) => h.enabled);
    if (!keep) {
      _shown = null;
    } else if (_shown == null) {
      _shown = (hit: was);
      WidgetsBinding.instance.addPostFrameCallback((_) => _shown = null);
    }
    if (!keep && _scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _loadDrive((_PaletteIndex, int) token) async {
    bool current() => mounted && token == (_index, _index.generation) && _scope == null && _library == widget.owner._tasks.library;
    try {
      final drive = await (_drive ??= Drive.mine());
      if (current() && drive != null) _index.addDrive(drive);
    } catch (_) {
      // The personal drive may be unavailable while disconnected.
    } finally {
      if (current()) {
        _driveLoading = false;
        _redraw(keep: true);
      }
    }
  }

  void _change() {
    if (_panel != null) {
      _error = '';
      _redraw();
      return;
    }
    if (_prefix != null) {
      _active.clear();
      _collection = null;
      _scope = null;
      _waiting = false;
      _problem = null;
      _filter = _Kind.all;
    }
    _redraw();
    widget.owner._typed(
      _query,
      contacts: !_choosing && _chosen.isEmpty && _collection == null && _scope == null && (_kind == _Kind.all || _kind == _Kind.people),
    );
  }

  void _filterBy(_Kind kind) {
    if (_prefix != null) {
      _text.value = TextEditingValue(
        text: _query,
        selection: TextSelection.collapsed(offset: _query.length),
      );
    }
    _filter = kind;
    if (!_advanced) {
      _active.clear();
      _collection = null;
    }
    _change();
    _field.requestFocus();
  }

  void _reset({bool clear = true}) {
    final query = _plain;
    _panel = null;
    _parsed = null;
    _active.clear();
    _collection = null;
    _index.resetContent();
    _scope = null;
    _filesScope = null;
    _problem = null;
    _waiting = false;
    final text = clear ? '' : query;
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _filterBy(_Kind.all);
  }

  Future<void> _searchIn(_Hit hit, {SearchSpec? restore}) async {
    final circle = hit.row.circle;
    if (circle != null && hit.row.channel == null) {
      hit = ChatSearch.members(widget.owner.context, circle)._source;
    }
    final c = hit.row.conversation;
    _panel = null;
    _parsed = null;
    _collection = null;
    _active
      ..clear()
      ..addAll(restore?.filters ?? const []);
    _setText(restore?.text ?? '');
    _scope = hit;
    _problem = null;
    _waiting = c != null;
    _filterBy(
      restore != null
          ? _Kind.values.byName(restore.kind)
          : hit.results != null
          ? hit.kind
          : hit.row.channel?.kind == SpaceKind.files
          ? _Kind.files
          : _Kind.messages,
    );
    if (c != null) await _loadThread(hit);
  }

  Future<void> _loadThread(_Hit hit, {bool localOnly = false}) async {
    final c = hit.row.conversation!;
    _waiting = true;
    try {
      final messages = localOnly
          ? await Sms.instance.messages(c.id, localOnly: true)
          : await _history.putIfAbsent(c.id, () => Sms.instance.messages(c.id));
      if (!mounted || _scope != hit) return;
      _index.addThread(hit, messages);
      _problem = null;
    } catch (_) {
      if (!mounted || _scope != hit) return;
      _history.remove(c.id);
      _problem = 'Couldn’t load recent messages'.t;
    }
    setState(() {
      _waiting = false;
      _refresh(keep: localOnly);
    });
  }

  /// The person chooses row [i]: one drawn before the rows were made again may be there no more.
  void _choose(int i) {
    if (_ranking || i >= _hits.length) return;
    setState(() {
      _cursor = i;
      _provisional = false;
      _wanted = null;
    });
  }

  void _move(int delta, {bool edge = false}) {
    if (_ranking) return;
    int next = edge ? (delta > 0 ? -1 : 0) : _cursor;
    for (var count = 0; count < _hits.length; count++) {
      next = (next + delta) % _hits.length;
      if (!_hits[next].enabled) continue;
      final wrapped = delta > 0 ? next < _cursor : next > _cursor;
      _choose(next);
      final target = _keys[_hits[next].id]?.currentContext;
      if (target == null && _windowed) {
        _revealMessage(next);
      } else if (target != null) {
        if (edge || wrapped) {
          Scrollable.ensureVisible(target, alignment: next == 0 ? 0 : 1);
        } else {
          Scrollable.ensureVisible(target, alignmentPolicy: delta > 0
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd : ScrollPositionAlignmentPolicy.keepVisibleAtStart);
        }
      }
      return;
    }
  }

  KeyEventResult _key(KeyEvent e) {
    if (!mounted || !_focus.hasFocus || e is KeyUpEvent || !_text.value.composing.isCollapsed) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (!_ranking && menuKey(e) && _selected != null && _selected!.kind != _Kind.actions && _selected!.enabled) {
      final row = _keys[_selected!.id]?.currentContext?.findRenderObject();
      if (row is RenderBox) RightClick.openAt(row.localToGlobal(row.size.bottomLeft(Offset.zero)), () => _menu(_selected!), keyboard: true);
    } else if (k == LogicalKeyboardKey.escape && _choosing) {
      _backPanel();
    } else if (k == LogicalKeyboardKey.escape || Keys.instance.commandFor(e, typing: true) == KeyCommand.quickSwitch) {
      _close();
    } else if (!_field.hasFocus) {
      return KeyEventResult.ignored;
    } else if (k == LogicalKeyboardKey.backspace && _text.text.isEmpty && _choosing) {
      _backPanel();
    } else if (k == LogicalKeyboardKey.backspace && _text.text.isEmpty && _active.isNotEmpty) {
      _active.remove(_active.last);
      _change();
    } else if (k == LogicalKeyboardKey.backspace && _text.text.isEmpty && _scope != null) {
      _reset();
    } else if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.arrowUp) {
      _move(k == LogicalKeyboardKey.arrowDown ? 1 : -1);
    } else if (k == LogicalKeyboardKey.home || k == LogicalKeyboardKey.end) {
      _move(k == LogicalKeyboardKey.home ? 1 : -1, edge: true);
    } else if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      if (e is KeyDownEvent) _submit();
    } else if (k == LogicalKeyboardKey.backspace && _text.text.isEmpty && !_home) {
      _reset();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    canPop: false,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) _choosing ? _backPanel() : _close();
    },
    child: OverlayPortal(
      controller: _portal,
      overlayLocation: OverlayChildLocation.rootOverlay,
      // Made with the rest of this and only handed over there: Flutter runs a portal's builder again at every change of
      // the window, and so at each frame of a phone's keyboard.
      overlayChildBuilder: _handing(GlacierRootScope(child: Builder(builder: _overlay))),
      child: const SizedBox.shrink(),
    ),
  );

  static WidgetBuilder _handing(Widget over) => (_) => over;

  Widget _overlay(BuildContext context) {
    final t = context.tokens;
    // What the card holds as last made, and the room it was made for: a phone's keyboard coming up gives the card
    // another height at every frame, and one that holds the same is laid out again and not made again. Both start
    // empty here, where every other change of what it is drawn from comes through.
    Widget? made;
    Object? madeFor;
    return BlockSemantics(
      child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            onTap: _close,
            behavior: HitTestBehavior.opaque,
            child: _Entering(
              rise: 0,
              child: BackdropFilter(
                enabled: !_commandGlacierPlain,
                filter: ImageFilter.blur(sigmaX: 2.2, sigmaY: 2.2),
                child: const ColoredBox(color: Color(0x93050507)),
              ),
            ),
          ),
          SafeArea(
            child: _OverKeyboard(
              child: Align(
                alignment: const Alignment(0, -.24),
                child: Semantics(
                  scopesRoute: true,
                  namesRoute: true,
                  explicitChildNodes: true,
                  label: 'Command palette'.t,
                  child: FocusScope(
                    node: _focus,
                    autofocus: true,
                    child: _Entering(child: Container(
                      key: const ValueKey('command-preview'),
                      width: 928,
                      height: 598,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: const Color(0xff1b1b1e),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: const Color(0xff434348)),
                        boxShadow: const [BoxShadow(color: Color(0x99000000), blurRadius: 60, offset: Offset(0, 18))],
                      ),
                      child: LayoutBuilder(
                        builder: (context, box) {
                          final narrow = box.maxWidth < 660;
                          final footer = box.maxHeight > 190, filters = box.maxHeight > 216, quickBar = box.maxHeight > 272, preview = !narrow || box.maxHeight >= 440;
                          final room = (box.maxWidth, footer, filters, quickBar, preview);
                          if (room == madeFor) return made!;
                          madeFor = room;
                          final selected = _selected;
                          return made = Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _input(t, narrow),
                              if (filters && !_choosing) _filters(t),
                              if (quickBar && (_advanced || _choosing)) _quickBar(t, narrow),
                              const _Rule(),
                              Expanded(
                                child: IgnorePointer(
                                  ignoring: _ranking,
                                  child: Flex(
                                    direction: narrow ? Axis.vertical : Axis.horizontal,
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      Expanded(flex: 57, child: _list(t)),
                                      if (selected != null && !narrow && selected.id.startsWith('quick:value:')) ...[
                                        const _Rule(vertical: true),
                                        Expanded(flex: 43, child: _filterPreview(t, selected)),
                                      ],
                                      if (selected != null && !_choosing && preview) ...[
                                        _Rule(vertical: !narrow),
                                        if (narrow)
                                          SizedBox(height: 110, child: _preview(t, selected, true))
                                        else
                                          Expanded(flex: 43, child: _preview(t, selected, false)),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                              if (footer) ...[const _Rule(), _footer(t, box.maxWidth)],
                            ],
                          );
                        },
                      ),
                    )),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _press(String label, VoidCallback run, Widget child, {Key? key, bool selected = false, bool active = false}) =>
    GlacierPressable(
      key: key, semanticLabel: label, onPressed: run, selected: selected,
      builder: (context, state) => GlacierFocusRing(
        visible: state.focused, radius: 7,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            color: selected ? const Color(0xff343439) : active ? const Color(0x10ffffff) : const Color(0x00000000),
          ),
          child: child,
        ),
      ),
    );

  static const _quiet = Color(0xffaaaab2);
  static const _ink = Color(0xfff4f4f6);
  static const _blue = Color(0xffbdd0ff);
  TextStyle _style(Tokens t, double size, {Color color = _ink, bool bold = false}) =>
    pageText(t, size, color: color, weight: bold ? 'semibold' : 'regular', height: 1.35);
  Widget _line(Tokens t, String text, [double size = 12, Color color = _quiet]) =>
    Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(t, size, color: color));

  Widget _kbd(Tokens t, String label) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
    decoration: BoxDecoration(color: const Color(0x09ffffff), border: Border.all(color: const Color(0x1cffffff)), borderRadius: BorderRadius.circular(5)),
    child: label == '↵'
      ? const AppIcon(LucideIcon('return', ['M20 5v7a3 3 0 0 1-3 3H4', 'M9 10l-5 5 5 5'], []), size: 15, color: Color(0xffccccd4))
      : _line(t, label, 11.5, const Color(0xffccccd4)),
  );

  Widget _input(Tokens t, bool narrow) {
    final scope = _scope;
    return SizedBox(
      height: narrow ? 56 : 65,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: narrow ? 12 : 21),
        child: Row(
          children: [
            if (_choosing)
              _press(
                'Back'.t,
                _backPanel,
                const Padding(
                  padding: EdgeInsets.all(5),
                  child: AppIcon(Lucide.arrowLeft, size: 19, color: _blue),
                ),
                key: const ValueKey('command-back'),
              )
            else
              const AppIcon(Lucide.search, size: 21, color: Color(0xffc3c4cb)),
            const SizedBox(width: 12),
            if (!_choosing && scope != null && scope.results == null) ...[
              Flexible(
                flex: 2,
                child: _press(
                  'Search everywhere'.t,
                  () => _reset(clear: false),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(child: _line(t, scope.title, 12, _blue)),
                        const SizedBox(width: 5),
                        const AppIcon(Lucide.x, size: 13, color: _blue),
                      ],
                    ),
                  ),
                  active: true,
                  key: const ValueKey('command-scope'),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              flex: 5,
              child: CupertinoTextField(
                key: const ValueKey('command-query'),
                controller: _text,
                focusNode: _field,
                autofocus: true,
                padding: EdgeInsets.zero,
                decoration: null,
                style: _style(t, narrow ? 16 : 18),
                placeholder: _panel != null
                    ? _prompt
                    : _kind == _Kind.plugins
                    ? 'Search plugins'.t
                    : scope == null
                    ? 'Search Uplink or run a command…'.t
                    : scope.results == null
                    ? 'Search here…'.t
                    : _kind == _Kind.people
                    ? 'Search members or roles'.t
                    : 'Search files'.t,
                placeholderStyle: _style(t, narrow ? 16 : 18, color: _quiet),
                cursorColor: _blue,
                autocorrect: false,
                enableSuggestions: false,
                onChanged: (_) => _change(),
                onSubmitted: (_) => _submit(),
                onEditingComplete: () {},
              ),
            ),
            if (_text.text.isNotEmpty)
              _press(
                'Clear search'.t,
                () {
                  _text.clear();
                  _change();
                  _field.requestFocus();
                },
                const Padding(
                  padding: EdgeInsets.all(7),
                  child: AppIcon(Lucide.x, size: 16, color: _quiet),
                ),
              ),
            const SizedBox(width: 7),
            if (!_choosing && _scope?.results == null)
              _small(t, 'Saved searches'.t, Lucide.bookmark, () => _showPanel(_Panel.saved), id: 'saved', iconOnly: narrow),
            _press(_choosing ? 'Back'.t : 'Close'.t, _choosing ? _backPanel : _close, _kbd(t, 'esc')),
          ],
        ),
      ),
    );
  }

  Widget _filters(Tokens t) {
    final scope = _scope;
    if (scope != null && scope.results != null) return _scopeTags(t, scope);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsetsDirectional.fromSTEB(15, 0, 15, 12),
      child: Row(children: [
        for (final k in _Kind.values)
          if (scope == null ? k != _Kind.plugins || Keys.offered(KeyCommand.plugins) : k == _Kind.messages || k == _Kind.files || k == _Kind.all)
            Padding(padding: const EdgeInsetsDirectional.only(end: 4), child: _press(
              k.label.t, () => _filterBy(k),
              Padding(padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 11),
                child: _line(t, k.label.t, 12.5, _kind == k ? _ink : _quiet)),
              selected: _kind == k, key: ValueKey('command-filter-${k.name}'),
            )),
      ]),
    );
  }

  Widget _scopeTags(Tokens t, _Hit scope) {
    final circle = scope.row.circle;
    final label = scope.path.join('  ›  ');
    final members = _kind == _Kind.people;
    final canSwitch = circle != null && (_filesScope != null || !members ||
        circle.channels.any((channel) => channel.kind == SpaceKind.files));
    void switchKind() {
      if (circle == null) return;
      if (members) {
        _scope = _filesScope ?? ChatSearch._circleFiles(widget.owner.context, circle)._source;
      } else {
        _filesScope = scope;
        _scope = ChatSearch.members(widget.owner.context, circle)._source;
      }
      _filterBy(_scope!.kind);
    }

    Widget tag(bool people, {required bool selected}) {
      final name = people ? 'Members'.t : 'Files'.t;
      final ink = selected ? _blue : _quiet;
      return _press(name, selected ? _field.requestFocus : switchKind,
        Padding(padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 9), child: Row(mainAxisSize: MainAxisSize.min, children: [
          AppIcon(people ? Lucide.users : Lucide.folder, size: 14, color: ink),
          const SizedBox(width: 6), _line(t, name, 12.5, ink),
        ])),
        selected: selected, key: ValueKey(people ? 'command-filter-members' : 'command-filter-files'));
    }

    return Padding(padding: const EdgeInsetsDirectional.fromSTEB(18, 0, 15, 12), child: LayoutBuilder(
      builder: (context, box) => Row(children: [
        Flexible(child: _press('Search everywhere'.t, () => _reset(clear: false), Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 9),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(t, 12.5, color: _blue))),
            const SizedBox(width: 7), const AppIcon(Lucide.x, size: 13, color: _blue),
          ]),
        ), active: true, key: const ValueKey('command-scope'))),
        const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: AppIcon(Lucide.chevronRight, size: 14, color: _quiet)),
        if (canSwitch && box.maxWidth > 400) ...[
          tag(true, selected: members),
          const SizedBox(width: 4),
          tag(false, selected: !members),
        ] else tag(members, selected: true),
      ]),
    ));
  }

  Widget _list(Tokens t) {
    if (_hits.isEmpty) {
      final waiting =
          _ranking ||
          _index.scanning ||
          _index.resolving ||
          _waiting ||
          (_driveLoading && _scope == null && (_kind == _Kind.files || _kind == _Kind.all)) ||
          (_query.length >= CommandPalette.messagesFrom && widget.owner._lookingForPeople && widget.owner._contactsFor != _query);
      if (waiting) {
        return BonedList(
          label: 'Searching…',
          fill: true,
          count: 9,
          padding: const EdgeInsets.fromLTRB(9, 10, 9, 10),
          row: (context, i) => _result(
            t,
            i,
            _Hit(
              PaletteRow._label(
                CommandDescriptor(id: 'loading-$i', label: boneWords(18, i), group: ''),
                icon: Lucide.search,
              ),
              _kind == _Kind.all ? _Kind.people : _kind,
              boneWords(28, i + 2),
            ),
          ),
        );
      }
      return Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const AppIcon(Lucide.search, size: 23, color: _quiet),
              const SizedBox(height: 12),
              _line(
                t,
                _unavailable ? 'That did not work. Try again.'.t : _problem ??
                    (_choosing
                        ? 'No matching options'.t
                        : _advanced && !_index.deep && _scope == null
                        ? 'No recent matches'.t
                        : 'Nothing found'.t),
                14,
              ),
              if (_advanced && !_choosing && _scope == null && !_index.deep && !_index.scanning) _coverage(t, extend: true),
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: _press(
                  'Clear search'.t,
                  _reset,
                  Padding(padding: const EdgeInsets.all(9), child: _line(t, 'Clear search'.t, 13, _blue)),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final now = DateTime.now(), today = DateTime(now.year, now.month, now.day);
    if (_windowed) return _messageList(t, today);
    return SingleChildScrollView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(9, 1, 9, 10),
      child: TravelScope(ms: Pace.small, child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, hit) in _hits.indexed) ...[
            if (!_choosing && (i == 0 || (_home && i == _index.recent.length)))
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(12, 14, 8, 5),
                child: _line(
                  t,
                  (_home
                          ? (i < _index.recent.length ? 'Recent'.t : 'Quick actions'.t)
                          : (_kind == _Kind.all ? 'Top matches'.t : _kindLabel))
                      .toUpperCase(),
                  11,
                ),
              ),
            // The cursor moving draws two rows again, the one it leaves and the one it comes to. All else a row draws
            // comes with [_hits], a new list at every change of what is typed, chosen or searched, but for the day its
            // time is told by and a member's face.
            DrawnFor(
              of: [_hits, i, i == _cursor, today, t, if (hit.member case final who?) ...CircleMemberFace.drawnFrom(who)],
              builder: (_) => _result(t, i, hit),
            ),
          ],
        ],
      )),
    );
  }

  Widget _face(Tokens t, _Hit hit, double size) {
    if (hit.member case final member?) return CircleMemberFace(person: member, size: size);
    final row = (hit.parent?.results != null ? hit : hit.parent ?? hit).row;
    final people = row.conversation?.people ?? [if (row.person != null) row.person!];
    final file = hit.file;
    final focused = row.channel != null;
    if (file == null && people.isNotEmpty) return Avatar(people: people, size: size);
    if (file == null && row.circle != null && !focused) return CircleFace.of(row.circle!, size: size, ringed: false);
    return Container(
      width: size, height: size, clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * .28),
        color: focused ? const Color(0xff35405b) : hit.kind == _Kind.actions && size < 40 ? const Color(0x00000000) : const Color(0xff303035),
      ),
      alignment: Alignment.center,
      child: file?.thumb != null
          ? Image.memory(file!.thumb!, frameBuilder: SkeletonPicture.localFrame, width: size, height: size, fit: BoxFit.cover, errorBuilder: (_, _, _) => const AppIcon(Lucide.file, size: 18))
          : AppIcon(file != null ? Lucide.file : row.icon ?? Lucide.search, size: size * .54, color: focused ? _blue : const Color(0xffd6d6de)),
    );
  }

  void _menu(_Hit hit) {
    final source = hit.parent ?? hit;
    showChoices(
      context,
      choices: [
        Choice(hit.verb, hit.row.icon ?? Lucide.arrowRight, () => _run(hit)),
        if (hit.canKeep) Choice('Edit tags'.t, Lucide.tag, () => _editTags(hit)),
        if (hit.kind == _Kind.messages) copyChoice('Copy text', hit.title),
        if (hit.file != null) copyChoice('Copy file name', hit.file!.name),
        if (hit.id.startsWith('folder:')) copyChoice('Copy folder name', hit.title),
        if (hit.kind == _Kind.people) copyChoice('Copy name', hit.title),
        if (hit.kind == _Kind.people && hit.chat == null && hit.row.person != null && hit.row.person!.address.isNotEmpty)
          copyChoice(hit.row.person!.address.startsWith('@') ? 'Copy username' : 'Copy address', hit.row.person!.address),
        if (source.searchable && source != _scope) Choice('Search here', Lucide.search, () => _searchIn(source)),
      ],
    );
  }

  Widget _result(Tokens t, int i, _Hit hit) {
    final selected = i == _cursor;
    final cmd = hit.row.command;
    final end = cmd.shortcut ?? (hit.kind == _Kind.messages && hit.date != null ? listWhen(hit.date!) : hit.label);
    final label = hit.kind == _Kind.messages ? CommandPaletteState.around(hit.title, _query) : hit.title;
    final start = _query.isEmpty ? -1 : label.toLowerCase().indexOf(_query.toLowerCase());
    final stop = start + _query.length;
    return MenuTarget(
      open: hit.enabled && hit.kind != _Kind.actions ? () => _menu(hit) : null,
      child: MouseRegion(
        key: _keys.putIfAbsent(hit.id, GlobalKey.new),
        onHover: (_) {
          if (i != _cursor && hit.enabled) _choose(i);
        },
        child: GlacierPressable(
          key: ValueKey('command-hit-${hit.id}'),
          semanticLabel: [label, hit.detail, end].where((part) => part.isNotEmpty).join(', '),
          selected: selected,
          onPressed: hit.enabled ? () => _run(hit) : null,
          builder: (context, state) => GlacierFocusRing(
            visible: state.focused,
            radius: 9,
            child: Opacity(
              opacity: hit.enabled ? 1 : .46,
              // The pointer chooses here, and the choice is what is seen.
              child: HoverShape.none(child: TravelMark(on: selected, color: const Color(0xff303136), radius: 9, child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                constraints: const BoxConstraints(minHeight: 53),
                child: Row(
                  children: [
                    _face(t, hit, 32),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text.rich(
                            TextSpan(
                              children: [
                                if (start < 0 || stop > label.length)
                                  TextSpan(text: label)
                                else ...[
                                  TextSpan(text: label.substring(0, start)),
                                  TextSpan(
                                    text: label.substring(start, stop),
                                    style: const TextStyle(color: _blue),
                                  ),
                                  TextSpan(text: label.substring(stop)),
                                ],
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: _style(t, 14, bold: true),
                          ),
                          if (hit.detail.isNotEmpty) _line(t, hit.detail),
                        ],
                      ),
                    ),
                    if (end.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      ConstrainedBox(constraints: const BoxConstraints(maxWidth: 84), child: _line(t, end, 11.5)),
                    ],
                    if (selected) ...[const SizedBox(width: 7), _kbd(t, '↵')] else if (_choosing) const SizedBox(width: 34),
                  ],
                ),
              ))),
            ),
          ),
        ),
      ),
    );
  }

  Widget _preview(Tokens t, _Hit hit, bool narrow) {
    final source = hit.parent ?? hit;
    final circle = source.row.circle;
    final space = source.row.channel;
    final isMessage = hit.kind == _Kind.messages;
    final last = space == null || isMessage || hit.kind == _Kind.files ? null : Voice.instance.lastMessage(space);
    final note = isMessage ? hit.title : last?.summary ?? hit.note;
    final title = isMessage ? source.title : hit.title;
    final author = last?.name ?? hit.by;
    final date = last != null ? DateTime.fromMillisecondsSinceEpoch(last.at) : hit.date;
    final stamp = [
      if (author.isNotEmpty && author != title) author,
      if (date != null && date.millisecondsSinceEpoch > 0) messageWhen(date),
    ].join(' · ');
    final thumb = hit.file?.thumb;
    final banner = source.results == null && circle != null && (circle.banner != null || circle.manifest.bannerFile != null);
    final action = _scope != null
        ? 'Search everywhere'.t
        : space != null
        ? 'Search this space'.t
        : circle != null
        ? 'Search members'.t
        : 'Search this chat'.t;
    final related = _scope != null || source.searchable;
    void search() => _scope != null ? _reset(clear: false) : unawaited(_searchIn(source));
    final heading = Row(
      children: [
        if (narrow || (!banner && thumb == null)) ...[_face(t, hit, narrow ? 36 : 45), const SizedBox(width: 12)],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, style: _style(t, narrow ? 15 : 18, bold: true), maxLines: narrow ? 1 : 2, overflow: TextOverflow.ellipsis),
              if (hit.detail.isNotEmpty) _line(t, isMessage ? stamp : hit.detail),
            ],
          ),
        ),
        if (narrow && related)
          _press(
            action,
            search,
            const Padding(padding: EdgeInsets.all(9), child: AppIcon(Lucide.search, size: 17)),
            key: const ValueKey('command-related'),
          ),
      ],
    );
    return MenuTarget(
      open: hit.enabled && hit.kind != _Kind.actions ? () => _menu(hit) : null,
      child: ColoredBox(
        key: const ValueKey('command-detail'),
        color: const Color(0xff18181b),
        child: SingleChildScrollView(
          key: ValueKey(hit.id),
          primary: false,
          padding: EdgeInsets.all(narrow ? 12 : 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!narrow && (thumb != null || banner)) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    height: 118,
                    child: thumb != null
                        ? Image.memory(
                            thumb,
                            frameBuilder: SkeletonPicture.localFrame,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const Center(child: AppIcon(Lucide.file)),
                          )
                        // A banner is three times as wide as high, and this is never drawn wider.
                        : CircleBanner(circle: circle!, decodeWidth: 118 * 3),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              heading,
              if (note.isNotEmpty || (!isMessage && stamp.isNotEmpty)) ...[
                if (!narrow) ...[const SizedBox(height: 15), const _Rule(), const SizedBox(height: 14)] else const SizedBox(height: 7),
                if (!isMessage && stamp.isNotEmpty && !narrow) Padding(padding: const EdgeInsets.only(bottom: 6), child: _line(t, stamp)),
                if (note.isNotEmpty)
                  Text(
                    note,
                    maxLines: narrow ? 2 : 6,
                    overflow: TextOverflow.ellipsis,
                    style: _style(t, 13, color: const Color(0xffd4d4d9)),
                  ),
              ],
              if (hit.canKeep) _itemActions(t, hit),
              if (related && !narrow)
                Padding(
                  padding: const EdgeInsets.only(top: 19),
                  child: _press(
                    action,
                    search,
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const AppIcon(Lucide.search, size: 15, color: _ink),
                          const SizedBox(width: 8),
                          Flexible(child: _line(t, action, 13, _ink)),
                        ],
                      ),
                    ),
                    active: true,
                    key: const ValueKey('command-related'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _footer(Tokens t, double width) {
    final hit = _selected;
    return SizedBox(
      height: 45,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            if (width >= 400) ...[_kbd(t, '↑'), const SizedBox(width: 4), _kbd(t, '↓'), const SizedBox(width: 7), _line(t, 'Navigate'.t)],
            if (width >= 770 && _scope == null && !_choosing)
              for (final (mark, kind) in const [('@', _Kind.people), ('#', _Kind.spaces), ('>', _Kind.actions)])
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 8),
                  child: _press(
                    kind.label.t,
                    () => _filterBy(kind),
                    Padding(
                      padding: const EdgeInsets.all(5),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [_kbd(t, mark), const SizedBox(width: 6), _line(t, kind.label.t)],
                      ),
                    ),
                  ),
                ),
            if (_advanced && !_choosing && _scope == null && width >= 300)
              Expanded(
                child: Align(alignment: AlignmentDirectional.centerStart, child: _coverage(t)),
              )
            else
              const Spacer(),
            if (hit != null)
              _press(
                hit.verb,
                () => _run(hit),
                Padding(
                  padding: const EdgeInsets.all(6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [_line(t, hit.verb, 12, _ink), const SizedBox(width: 7), _kbd(t, '↵')],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The room the palette's card stands in ([child]), over a phone's keyboard: this alone reads how high that stands, so
/// the frames of its coming up move the card and build nothing of it.
class _OverKeyboard extends StatelessWidget {
  const _OverKeyboard({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Padding(padding: EdgeInsets.fromLTRB(10, 12, 10, 12 + MediaQuery.viewInsetsOf(context).bottom), child: child);
}

class _Rule extends StatelessWidget {
  const _Rule({this.vertical = false});
  final bool vertical;
  @override
  Widget build(BuildContext context) => Container(width: vertical ? 1 : null, height: vertical ? null : 1, color: const Color(0x17ffffff));
}

/// The palette comes up into its place and is ready to type in from its first frame. It goes at once: whoever has
/// chosen something wants that, not the palette leaving.
class _Entering extends StatelessWidget {
  const _Entering({required this.child, this.rise = 14});
  final Widget child;
  final double rise;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: Pace.time(context),
    curve: Pace.arrive,
    child: child,
    builder: (_, p, child) => Opacity(
      opacity: p,
      child: Transform.translate(offset: Offset(0, rise * (1 - p)), child: rise == 0 ? child : Transform.scale(scale: .985 + .015 * p, child: child)),
    ),
  );
}
