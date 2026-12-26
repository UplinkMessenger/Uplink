// The command palette's filters, saved searches, tags and automations, each a panel inside the palette itself.
// Part of lib/ui/command_palette/command_palette.dart.
part of 'command_palette.dart';

enum _Panel { filters, picker, save, saved, rule, trigger, effect, preview, enable, delete, tags }

extension on core.SearchField {
  String get label => switch (this) {
    core.SearchField.from => 'From'.t,
    core.SearchField.place => 'In'.t,
    core.SearchField.tag => 'Tag'.t,
    core.SearchField.has => 'Has'.t,
    core.SearchField.when => 'When'.t,
    core.SearchField.network => 'Network'.t,
    core.SearchField.status => 'Status'.t,
  };

  /// What is typed for it, before a colon.
  String get prefix => switch (this) {
    core.SearchField.place => 'in',
    core.SearchField.network => 'on',
    core.SearchField.status => 'is',
    _ => name,
  };
  LucideIcon get icon => switch (this) {
    core.SearchField.from => Lucide.userRound,
    core.SearchField.place => Lucide.hash,
    core.SearchField.tag => Lucide.tag,
    core.SearchField.when => Lucide.calendarDays,
    core.SearchField.has => Lucide.link,
    core.SearchField.network => Lucide.globe,
    core.SearchField.status => Lucide.mail,
  };
}

String _triggerLabel(core.SearchTrigger trigger) => switch (trigger) {
  core.SearchTrigger.manual => 'On command'.t,
  core.SearchTrigger.arrival => 'When a new match arrives'.t,
  core.SearchTrigger.weekday => 'Weekdays at 9 AM'.t,
};
String _effectLabel(core.SearchEffect? effect) => switch (effect) {
  core.SearchEffect.review => 'Tag for review'.t,
  core.SearchEffect.remind => 'Remind me tomorrow at 9 AM'.t,
  core.SearchEffect.digest => 'Add to TL;DR'.t,
  null => 'Choose an action'.t,
};

extension _QuickControls on _CommandPreviewState {
  void _setText(String text) {
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _showPanel(_Panel page) {
    if (_panel == null) {
      _base = _plain;
      _active.addAll(_read?.filters ?? const []);
      _read = null;
    }
    _panel = page;
    _error = '';
    _setText('');
    _redraw();
    _field.requestFocus();
  }

  void _resumeSearch() {
    _panel = null;
    _read = null;
    _setText(_base);
    _change();
    _field.requestFocus();
  }

  void _backPanel() {
    switch (_panel) {
      case null:
        _base = _plain;
        _active.addAll(_read?.filters ?? const []);
        _resumeSearch();
      case _Panel.rule:
        _showPanel(_Panel.saved);
      case _Panel.trigger || _Panel.effect || _Panel.preview || _Panel.enable || _Panel.delete:
        _showPanel(_Panel.rule);
      default:
        _resumeSearch();
    }
  }

  String get _prompt => switch (_panel) {
    _Panel.picker => 'Find a filter value…'.t,
    _Panel.save => 'Name this search…'.t,
    _Panel.saved => 'Find a saved search or automation…'.t,
    _Panel.tags => 'Find or create a personal tag…'.t,
    _Panel.preview => 'Filter the preview…'.t,
    _ => 'Find an option…'.t,
  };
  String get _panelTitle => switch (_panel) {
    _Panel.saved => 'Saved searches and automations'.t,
    _Panel.rule || _Panel.trigger || _Panel.effect || _Panel.enable || _Panel.delete || _Panel.preview => _editing!,
    _Panel.save => 'Save search'.t,
    _Panel.tags => 'Personal tags'.t,
    _Panel.filters => 'More filters'.t,
    _ => (_picker ?? _read?.pending)!.label,
  };
  _Hit _action(String id, String name, LucideIcon icon, VoidCallback run, {String detail = '', String? badge, bool disabled = false}) {
    return _Hit(
      PaletteRow(
        CommandDescriptor(id: 'quick:$id', label: name, detail: detail, shortcut: badge, disabled: disabled),
        run,
        icon: icon,
      ),
      _Kind.actions,
      detail,
    );
  }

  /// What to ask of the core for what is typed, under a number of its own. Null where the app's own rows are all there is.
  _Question? _question({required bool again}) {
    final tries = _panel == _Panel.preview || _panel == _Panel.enable;
    final narrowed = _panel != null || _scope != null || _active.isNotEmpty || _collection != null;
    final isAsked = _panel == null
        ? _advanced && (narrowed || _kind != _Kind.all || _original.isNotEmpty)
        : _scope?.results == null && (tries || _panel == _Panel.picker);
    if (!isAsked) return null;
    final rows = narrowed || _kind != _Kind.all ? const <_Hit>[] : _index.rows(_kind, _extra());
    final text = _panel == null ? _original : _base;
    return (
      number: ++_CommandPreviewState._numbers,
      ask: (
        spec: (text: text, filters: _active.toList(), kind: _kind, deep: _deep, scope: _scope?.id),
        only: _collection,
        picking: _panel == _Panel.picker ? _picker : null,
        needle: _panel == null ? '' : _text.text,
        trying: tries ? _editing : null,
        again: again,
        rows: [for (final row in rows) row.fields],
      ),
      rows: rows,
    );
  }

  /// The core's answer as rows.
  List<_Hit> _results(core.SearchAnswer answer, List<_Hit> rows) {
    if (_panel == _Panel.preview || _panel == _Panel.enable) return _trial(answer).toList();
    if (answer.picking case final field?) return _values(field, answer);
    return [for (final at in answer.places) ?at < rows.length ? rows[at] : _index.found(answer.hits[at - rows.length], _scope)];
  }

  /// The app's own rows, which the core has nothing to add to.
  List<_Hit> _local() {
    if (_panel != null) {
      final needle = fold(_text.text.trim());
      if (_panel == _Panel.save || needle.isEmpty) return _panelRows().take(CommandPalette.peopleMost).toList();
      return select(_panelRows(), Matching.phrase, needle,
          (h) => foundBy(h._search, group: h.id == 'quick:create-tag' ? 1 : 0), limit: CommandPalette.peopleMost).items;
    }
    if (_home) return _index.home(_extra());
    final rows = _scope?.local ?? _index.rows(_kind, _extra());
    final found = select(rows.where((h) => _kind == _Kind.all || _kind == h.kind), Matching.ranked, fold(_plain.trim()), (h) => h.fields, limit: CommandPalette.peopleMost);
    _total = found.total;
    return found.items;
  }

  /// The saved searches, among what can be done.
  List<_Hit> _extra() => [
    if ((_kind == _Kind.actions || _kind == _Kind.all) && _scope == null && _chosen.isEmpty && _collection == null) ...[
      for (final (i, s) in _library.searches.take(_home ? 4 : _library.searches.length).indexed)
        _action('saved:$i', s.name, s.effect == null ? Lucide.bookmark : Lucide.workflow, () => s.effect == null ? _restore(s) : _manage(s), detail: _summary(s)),
      if (_kind == _Kind.actions) _action('library', 'Saved searches and automations'.t, Lucide.bookmark, () => _showPanel(_Panel.saved)),
    ],
  ];

  void _pick(core.SearchField key) {
    _picker = key;
    _showPanel(_Panel.picker);
  }

  /// The values of a field, each with how much it would find, and those who may have written what the core can't tell.
  List<_Hit> _values(core.SearchField field, core.SearchAnswer answer) {
    _picker = field;
    if (field == core.SearchField.tag && answer.values.isEmpty && _needle.isEmpty) {
      return [
        _action(
          'no-tags',
          'No tags yet'.t,
          Lucide.tag,
          _backPanel,
          detail: 'Select a message and choose Edit tags. Automatic chat categories also appear here.'.t,
        ),
      ];
    }
    final chosen = _chosen;
    return [
      for (final (:filter, :count, place: _, newest: _) in answer.values)
        _action(
          'value:${filter.field.name}:${filter.id}',
          filter.label.t,
          chosen.any((it) => _isSame(it, filter)) ? Lucide.check : field.icon,
          () {
            if (_panel == null) {
              _base = _plain;
              _active.addAll(_read?.filters ?? const []);
            }
            final had = _active.length;
            _active.removeWhere((it) => _isSame(it, filter));
            if (_active.length == had) _active.add(filter);
            _resumeSearch();
          },
          badge: count.toString(),
          detail: _valueHint(filter),
        ),
      // A read phone snippet has no sender information. Offer an explicit
      // thread search instead of counting an outgoing text as an incoming one.
      for (final (:place, :filter) in answer.unsure)
        if (_index.at(place) case final chat?)
          _action('check:$place', filter.label, Lucide.search, () {
            _searchIn(chat, restore: (
              text: _plain,
              filters: [..._chosen, filter],
              kind: _kind == _Kind.files ? _Kind.files : _Kind.messages,
              deep: false,
              scope: place,
            ));
          }, detail: 'Search this chat to check the sender'.t),
    ];
  }

  static bool _isSame(core.SearchFilter a, core.SearchFilter b) => a.field == b.field && a.id == b.id;

  /// What is typed to find a value by.
  String get _needle => _panel == null ? _original.split(':').last : _text.text.trim();

  core.SearchValue? _valueOf(_Hit row) =>
      _answer?.values.where((it) => row.id == 'quick:value:${it.filter.field.name}:${it.filter.id}').firstOrNull;

  String _resultsOf(int n) => n == 1 ? '1 result'.t : '{n} results'.tf({'n': n});

  Widget _filterPreview(Tokens t, _Hit value) {
    final examples = [for (final it in _valueOf(value)?.newest ?? const <core.SearchHit>[]) ?_index.found(it, _scope)];
    return ColoredBox(
      color: const Color(0xff18181b),
      child: SingleChildScrollView(
        key: ValueKey(value.id),
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _line(t, value.title, 17, _CommandPreviewState._ink),
            const SizedBox(height: 5),
            _line(t, _resultsOf(int.parse(value.row.command.shortcut!))),
            const SizedBox(height: 16),
            const _Rule(),
            if (examples.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 20),
                child: _line(t, _searching ? 'Searching…'.t : 'Try removing another filter.'.t),
              ),
            for (final item in examples)
              Padding(
                padding: const EdgeInsets.only(top: 19),
                child: Row(
                  children: [
                    _face(t, item, 32),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _line(t, item.detail, 13.5, _CommandPreviewState._ink),
                          const SizedBox(height: 3),
                          _line(t, item.title, 13),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _valueHint(core.SearchFilter v) {
    if (v.field == core.SearchField.tag) return v.id.startsWith('auto:') ? 'Chat category'.t : 'Personal tag'.t;
    if (v.field != core.SearchField.place && v.field != core.SearchField.from) return '${v.field.prefix}:${v.id}';
    final source = _index.at(_answer!.values.where((it) => it.filter == v).firstOrNull?.place);
    if (v.field == core.SearchField.place) return source?.detail ?? '';
    return source?.network?.name ?? (source?.title == v.label ? source?.detail : source?.title) ?? '';
  }

  String _summary(core.SavedSearch s) => [
    if (s.effect != null) s.isOn ? 'Enabled'.t : 'Manual or paused'.t,
    _said(s.spec),
  ].where((it) => it.isNotEmpty).join(' · ');

  String _said(core.SearchSpec spec) => [
    if (spec.text.isNotEmpty) spec.text,
    if (spec.kind != _Kind.all) spec.kind.label,
    if (spec.scope != null) 'This chat'.t,
    for (final f in spec.filters) '${f.field.label} ${f.label.t}',
    if (spec.deep) 'Older cached messages'.t,
  ].join(' · ');

  void _restore(core.SavedSearch s, {bool manage = false}) {
    final spec = s.spec, place = _index.at(spec.scope);
    if (manage) _editing = s.name;
    if (spec.scope != null && place == null) {
      if (manage) {
        _showPanel(_Panel.delete);
      } else if (_panel == null) {
        _showPanel(_Panel.saved);
      }
      _error = 'This chat is unavailable'.t;
      _redraw();
      return;
    }
    _deep = spec.deep;
    if (place != null) {
      _searchIn(place, restore: spec);
    } else {
      _collection = null;
      _scope = null;
      _panel = null;
      _read = null;
      _filter = spec.kind;
      _active
        ..clear()
        ..addAll(spec.filters);
      _setText(spec.text);
      _change();
    }
    if (manage) _showPanel(_Panel.rule);
    _field.requestFocus();
  }

  void _manage(core.SavedSearch s) => _restore(s, manage: true);
  Future<void> _saveSearch(bool automate) async {
    final name = _text.text.trim(), said = await _searches.core.searchSave(name, _spec);
    if (!mounted) return;
    _error = switch (said) {
      core.SearchNamed.saved => '',
      core.SearchNamed.empty => 'Enter a name'.t,
      core.SearchNamed.long => 'Use 80 characters or fewer'.t,
      core.SearchNamed.taken => 'Choose a different name'.t,
    };
    if (said != core.SearchNamed.saved) return _redraw();
    final saved = automate ? _searches.named(name) : null;
    saved == null ? _resumeSearch() : _manage(saved);
  }

  void _editTags(_Hit hit) {
    _tagging = hit;
    _showPanel(_Panel.tags);
  }

  void _showCollection(core.SearchEffect effect) {
    _collection = effect;
    _panel = null;
    _active.clear();
    _scope = null;
    _filter = _Kind.all;
    _setText('');
    _deep = true;
    _change();
    _field.requestFocus();
  }

  Iterable<_Hit> _panelRows() sync* {
    if (!_library.readable && _panel != _Panel.filters) {
      yield _action('unavailable', 'Saved searches could not be read'.t, Lucide.circleAlert, _backPanel);
      return;
    }
    final s = _searches.named(_editing), running = _searches.core;
    switch (_panel) {
      case _Panel.filters:
        for (final key in core.SearchField.values) {
          yield _action('filter:${key.name}', key.label, key.icon, () => _pick(key), badge: '${key.prefix}:');
        }
      case _Panel.save:
        final description = _said(_spec);
        yield _action('save-only', 'Save search'.t, Lucide.bookmark, () => _saveSearch(false), detail: description);
        yield _action('automate', 'Save and automate'.t, Lucide.workflow, () => _saveSearch(true), detail: description);
      case _Panel.saved:
        if (_library.canUndo) {
          yield _action('undo', 'Undo last run'.t, Lucide.undo2, () => running.searchUndo().ignore());
        }
        for (final (i, search) in _library.searches.indexed) {
          yield _action('load:$i', search.name, Lucide.bookmark, () => _restore(search), detail: _summary(search));
          yield _action(
            'manage:$i',
            "${'Manage'.t} · ${search.name}",
            Lucide.workflow,
            () => _manage(search),
            detail: search.effect == null ? 'Automate or delete'.t : _effectLabel(search.effect),
          );
        }
        if (_library.reminders > 0) {
          yield _action(
            'reminders',
            'Reminders'.t,
            Lucide.bell,
            () => _showCollection(core.SearchEffect.remind),
            badge: _library.reminders.toString(),
          );
        }
        if (_library.digest > 0) {
          yield _action(
            'digest',
            'TL;DR'.t,
            Lucide.bookOpen,
            () => _showCollection(core.SearchEffect.digest),
            badge: _library.digest.toString(),
          );
        }
        if (_library.searches.isEmpty && _library.digest == 0 && _library.reminders == 0) {
          yield _action(
            'empty',
            'No saved searches yet'.t,
            Lucide.bookmark,
            _backPanel,
            detail: 'Choose filters or type a search, then select Save search.'.t,
          );
        }
      case _Panel.tags:
        final it = _tagging!.found!;
        void toggle(String tag) {
          running.searchTag(place: it.place, key: it.key, tag: tag).ignore();
          _resumeSearch();
        }

        final tags = {'Review', ..._library.tags};
        final name = _text.text.trim();
        if (name.isNotEmpty && name.length <= 48 && !tags.any((v) => fold(v) == fold(name))) {
          yield _action('create-tag', "${'Create tag'.t} · $name", Lucide.plus, () => toggle(name));
        }
        for (final (i, label) in tags.indexed) {
          final selected = it.tags.any((v) => fold(v) == fold(label));
          yield _action('tag:$i', label, selected ? Lucide.check : Lucide.tag, () => toggle(label),
              detail: selected ? 'Remove from this result'.t : 'Add to this result'.t);
        }
      case _Panel.rule:
        final rule = s!;
        yield _action('open', 'Open search'.t, Lucide.search, () => _restore(rule), detail: _summary(rule));
        yield _action('trigger', 'When'.t, Lucide.clock, () => _showPanel(_Panel.trigger), detail: _triggerLabel(rule.trigger));
        yield _action('effect', 'Then'.t, Lucide.workflow, () => _showPanel(_Panel.effect), detail: _effectLabel(rule.effect));
        if (rule.effect != null) {
          yield _action(
            'test',
            'Test run'.t,
            Lucide.play,
            () => _showPanel(_Panel.preview),
            detail: 'Review all eligible matches before applying changes.'.t,
          );
          if (rule.trigger != core.SearchTrigger.manual) {
            yield _action(
              'switch',
              rule.isOn ? 'Pause automation'.t : 'Enable automation'.t,
              rule.isOn ? Lucide.pause : Lucide.check,
              () => rule.isOn ? running.searchStart(rule.name, false).ignore() : _showPanel(_Panel.enable),
              detail: 'Runs on this device while Uplink is open and unlocked.'.t,
            );
          }
        }
        if (_library.canUndo) yield _action('undo', 'Undo last run'.t, Lucide.undo2, () => running.searchUndo().ignore());
        yield _action('delete', 'Delete saved search'.t, Lucide.trash, () => _showPanel(_Panel.delete));
      case _Panel.trigger:
        for (final trigger in core.SearchTrigger.values) {
          final manualOnly = s!.spec.scope != null || s.spec.deep;
          yield _action(
            'when:${trigger.name}',
            _triggerLabel(trigger),
            s.trigger == trigger ? Lucide.check : Lucide.clock,
            () {
              running.searchSet(name: s.name, trigger: trigger, effect: s.effect).ignore();
              _showPanel(_Panel.rule);
            },
            disabled: manualOnly && trigger != core.SearchTrigger.manual,
            detail: manualOnly ? 'Scoped or extended history runs on command.'.t : 'Changing the trigger pauses this automation.'.t,
          );
        }
      case _Panel.effect:
        for (final effect in core.SearchEffect.values) {
          yield _action(
            'then:${effect.name}',
            _effectLabel(effect),
            s!.effect == effect ? Lucide.check : Lucide.workflow,
            () {
              running.searchSet(name: s.name, trigger: s.trigger, effect: effect).ignore();
              _showPanel(_Panel.rule);
            },
            detail: switch (effect) {
              core.SearchEffect.review => 'Skip results already tagged Review.'.t,
              core.SearchEffect.digest => 'Keep a private list in TL;DR without marking anything read.'.t,
              core.SearchEffect.remind => 'Show a reminder in Uplink on this device.'.t,
            },
          );
        }
      case _Panel.delete:
        yield _action('cancel', 'Cancel'.t, Lucide.arrowLeft, _backPanel);
        yield _action('confirm-delete', 'Delete search and automation'.t, Lucide.trash, () {
          running.searchDelete(s!.name).ignore();
          _showPanel(_Panel.saved);
        }, detail: 'Previous tags, reminders and TL;DR items will stay.'.t);
      default:
        break;
    }
  }

  /// What a saved search would do, to see it before it does.
  Iterable<_Hit> _trial(core.SearchAnswer answer) sync* {
    final rule = _searches.named(_editing), enable = _panel == _Panel.enable;
    if (rule == null) return;
    if (!answer.whole) {
      yield _action('loading', 'Checking matches…'.t, Lucide.clock, () {}, disabled: true);
      return;
    }
    if (_text.text.trim().isEmpty) {
      yield _action(
        'apply',
        enable ? 'Confirm automation'.t : 'Apply to {n} results'.tf({'n': answer.total}),
        Lucide.check,
        () async {
          if (enable) {
            await _searches.core.searchStart(rule.name, true);
          } else {
            final changed = await _searches.core.searchApply();
            if (mounted) toast(context, 'Updated {n} results'.tf({'n': changed}));
          }
          if (mounted) _showPanel(_Panel.rule);
        },
        disabled: !enable && answer.total == 0,
        detail: enable
            ? '${_triggerLabel(rule.trigger)} · ${_effectLabel(rule.effect)}'
            : "${_effectLabel(rule.effect)} · ${'{n} already applied'.tf({'n': answer.others})}",
      );
    }
    for (final it in answer.hits) {
      if (_index.found(it, _scope) case final hit?) yield _action('sample:${hit.id}', hit.title, Lucide.eye, () => _run(hit), detail: hit.detail);
    }
  }

  Widget _small(
    Tokens t,
    String label,
    LucideIcon icon,
    VoidCallback run, {
    required String id,
    bool iconOnly = false,
    bool active = false,
    bool menu = false,
  }) {
    final color = active ? _CommandPreviewState._blue : _CommandPreviewState._quiet;
    return _press(
      label,
      run,
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          border: menu || active ? Border.all(color: const Color(0x29ffffff)) : null,
          color: active ? const Color(0x264b79ba) : null,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(icon, size: 15, color: color),
            if (!iconOnly) ...[
              const SizedBox(width: 6),
              Flexible(child: _line(t, label, 12.5, color)),
              if (menu) ...[const SizedBox(width: 4), AppIcon(Lucide.chevronDown, size: 12, color: color)],
            ],
          ],
        ),
      ),
      key: ValueKey('command-$id'),
    );
  }

  Widget _quickBar(Tokens t, bool narrow) {
    if (_choosing) {
      final hint = _panel == _Panel.preview ? 'Preview only · Enter on Apply to confirm'.t : '';
      return Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(20, 2, 18, 13),
        child: Row(
          children: [
            Flexible(child: _line(t, _panelTitle, 13, _CommandPreviewState._blue)),
            if (_searching) ...[const SizedBox(width: 10), _line(t, 'Counting…'.t)],
            if (_error.isNotEmpty || hint.isNotEmpty) ...[
              const SizedBox(width: 14),
              Flexible(
                child: _line(
                  t,
                  _error.isNotEmpty ? _error : hint,
                  12,
                  _error.isNotEmpty ? const Color(0xffffb7b2) : _CommandPreviewState._quiet,
                ),
              ),
            ],
          ],
        ),
      );
    }
    final filters = _chosen;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(15, 0, 15, 11),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  if (_collection != null)
                    _small(
                      t,
                      _collection == core.SearchEffect.digest ? 'TL;DR'.t : 'Reminders'.t,
                      Lucide.x,
                      () => _reset(),
                      id: 'collection',
                      active: true,
                    ),
                  for (final (i, v) in filters.indexed)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 6),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 210),
                        child: _small(
                          t,
                          '${v.field.label} · ${v.label.t}',
                          Lucide.x,
                          () {
                            _active
                              ..addAll(filters)
                              ..remove(v);
                            _setText(_plain);
                            _change();
                            _field.requestFocus();
                          },
                          id: 'remove-$i',
                          active: true,
                        ),
                      ),
                    ),
                  for (final key in [core.SearchField.from, if (_scope == null) core.SearchField.place, core.SearchField.tag, core.SearchField.has, core.SearchField.when])
                    if (!filters.any((f) => f.field == key))
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 6),
                        child: _small(t, key.label, key.icon, () => _pick(key), id: 'pick-${key.name}', menu: true),
                      ),
                  _small(t, 'More filters'.t, Lucide.plus, () => _showPanel(_Panel.filters), id: 'more', iconOnly: true, menu: true),
                ],
              ),
            ),
          ),
          if (!_home && _collection == null) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: _line(
                t,
                _ranking || _searching
                    ? '…'
                    : narrow
                    ? _total.toString()
                    : _resultsOf(_total),
              ),
            ),
            if (_plain.isNotEmpty || filters.isNotEmpty || _scope != null || _kind != _Kind.all)
              _small(t, 'Save search'.t, Lucide.bookmarkCheck, () => _showPanel(_Panel.save), id: 'save', iconOnly: narrow),
          ],
        ],
      ),
    );
  }

  /// Lit while it is on, but for the one offered where nothing was found ([extend]).
  Widget _coverage(Tokens t, {bool extend = false}) => Semantics(
    toggled: extend ? null : _deep,
    child: _small(
      t,
      !extend && _searching ? 'Searching…'.t : 'Search older messages'.t,
      Lucide.clock,
      () {
        _deep = !_deep;
        _redraw();
        _field.requestFocus();
      },
      id: extend ? 'extend-empty' : 'coverage',
      active: !extend && _deep,
    ),
  );

  Widget _itemActions(Tokens t, _Hit hit) {
    final it = hit.found!, due = it.reminder;
    void mark(core.SearchEffect effect, bool on) => _searches.core.searchMark(place: it.place, key: it.key, effect: effect, on: on).ignore();
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Wrap(
        spacing: 5,
        runSpacing: 6,
        children: [
          for (final (i, tag) in it.tags.indexed)
            _small(
              t,
              tag,
              Lucide.tag,
              () {
                _active.add((field: core.SearchField.tag, id: 'own:${fold(tag.trim())}', label: tag.trim()));
                _change();
              },
              id: 'item-tag-$i',
              active: true,
            ),
          _small(t, 'Edit tags'.t, Lucide.tag, () => _editTags(hit), id: 'tags', menu: false),
          _small(
            t,
            due == null
                ? 'Remind me'.t
                : due < 0
                ? 'Dismiss reminder'.t
                : 'Cancel reminder'.t,
            Lucide.bell,
            () {
              mark(core.SearchEffect.remind, due == null);
              if (due == null) toast(context, 'Reminder set for tomorrow at 9 AM in Uplink'.t);
            },
            id: 'remind',
          ),
          if (it.inDigest)
            _small(t, 'Remove from TL;DR'.t, Lucide.x, () => mark(core.SearchEffect.digest, false), id: 'remove-digest'),
        ],
      ),
    );
  }
}
