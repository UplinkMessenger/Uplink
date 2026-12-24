// The command palette's filters, saved searches, tags and automations, each a panel inside the palette itself.
// Part of lib/ui/command_palette/command_palette.dart.
part of 'command_palette.dart';

enum _Panel { filters, picker, save, saved, rule, trigger, effect, preview, enable, delete, tags }

const _icons = {
  Facet.from: Lucide.userRound,
  Facet.place: Lucide.hash,
  Facet.tag: Lucide.tag,
  Facet.when: Lucide.calendarDays,
  Facet.has: Lucide.link,
  Facet.network: Lucide.globe,
  Facet.status: Lucide.mail,
};
String _triggerLabel(SearchTrigger trigger) => switch (trigger) {
  SearchTrigger.manual => 'On command'.t,
  SearchTrigger.arrival => 'When a new match arrives'.t,
  SearchTrigger.weekday => 'Weekdays at 9 AM'.t,
};
String _effectLabel(SearchEffect? effect) => switch (effect) {
  SearchEffect.review => 'Tag for review'.t,
  SearchEffect.remind => 'Remind me tomorrow at 9 AM'.t,
  SearchEffect.digest => 'Add to TL;DR'.t,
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
      _active.addAll(_parsed?.filters ?? const []);
      _parsed = null;
    }
    _panel = page;
    _error = '';
    _setText('');
    _redraw();
    _field.requestFocus();
  }

  void _resumeSearch() {
    _panel = null;
    _parsed = null;
    _setText(_base);
    _change();
    _field.requestFocus();
  }

  void _backPanel() {
    switch (_panel) {
      case null:
        _base = _plain;
        _active.addAll(_parsed?.filters ?? const []);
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
    _Panel.rule || _Panel.trigger || _Panel.effect || _Panel.enable || _Panel.delete || _Panel.preview => _editing!.name,
    _Panel.save => 'Save search'.t,
    _Panel.tags => 'Personal tags'.t,
    _Panel.filters => 'More filters'.t,
    _ => (_picker ?? _parsed?.pending)!.label.t,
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

  List<_Hit>? _results({required bool keep}) {
    final parsed = _panel == null && _advanced && ParsedSearch.hasOperator(_raw);
    if (parsed) _index.prepare(_scope);
    _parsed = parsed ? ParsedSearch.parse(_raw, _index.options) : null;
    if (_parsed?.pending case final field?) {
      _picker = field;
      return _values(field, _parsed!.fragment);
    }
    if (_panel == _Panel.picker) return _values(_picker!, fold(_text.text.trim()));
    if (_panel != null) {
      final needle = fold(_text.text.trim());
      if (_panel == _Panel.save || needle.isEmpty) return _panelRows().take(messageLimit).toList();
      return selectRows(_panelRows(), MatchMode.phrase, needle,
          (h) => MatchFields(h._search, group: h.id == 'quick:create-tag' ? 1 : 0), limit: messageLimit).items;
    }
    final extra = <_Hit>[];
    if ((_kind == _Kind.actions || _kind == _Kind.all) && _scope == null && _chosen.isEmpty && _collection == null) {
      for (final (i, s) in (_home ? _library.searches.take(4) : _library.searches).indexed) {
        extra.add(
          _action(
            'saved:$i',
            s.name,
            s.effect == null ? Lucide.bookmark : Lucide.workflow,
            () => s.effect == null ? _restore(s) : _manage(s),
            detail: _summary(s),
          ),
        );
      }
      if (_kind == _Kind.actions) {
        extra.add(_action('library', 'Saved searches and automations'.t, Lucide.bookmark, () => _showPanel(_Panel.saved)));
      }
    }
    final refs = switch (_collection) {
      SearchEffect.digest => _library.digest,
      SearchEffect.remind => _library.reminders.keys.toSet(),
      _ => null,
    };
    final messages = _kind == _Kind.messages || _kind == _Kind.all;
    return _index.find(
      _kind,
      _plain,
      _scope,
      filters: _chosen,
      refs: refs,
      extra: extra,
      rankMessages: messages && _canRankAside ? (subset) => _rankMessages(subset, keep: keep) : null,
    );
  }

  void _pick(Facet key) {
    _picker = key;
    _showPanel(_Panel.picker);
  }

  List<_Hit> _values(Facet key, String needle) {
    _index.prepare(_scope);
    final q = fold(_plain);
    final chosen = _chosen;
    final examples = <FilterValue, List<_Hit>>{};
    final counts = _index.facets.counts(
      key,
      chosen,
      (hit) =>
          (_kind == _Kind.all || hit.kind == _kind) &&
          (_collection == null ||
              (_index.available(hit) &&
                  (_collection == SearchEffect.digest ? _library.digest.contains(hit.ref) : _library.reminders.containsKey(hit.ref)))),
      search: (rows) => _index.matchingText(rows, q),
      examples: examples,
    );
    final values = selectRows(
      {..._index.options(key), ...chosen.where((v) => v.field == key)},
      MatchMode.options,
      needle,
      (v) => MatchFields(fold(v.label), other: v.id, title: v.label, group: chosen.contains(v) ? 0 : 1, date: counts[v] ?? 0),
      limit: messageLimit,
    );
    if (key == Facet.tag && values.total == 0 && needle.isEmpty) {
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
    for (final v in values.items) {
      _examples['quick:value:${v.field.name}:${v.id}'] = examples[v] ?? const [];
    }
    return [
      for (final v in values.items)
        _action(
          'value:${v.field.name}:${v.id}',
          v.label.t,
          chosen.contains(v) ? Lucide.check : _icons[key]!,
          () {
            if (_panel == null) {
              _base = _plain;
              _active.addAll(_parsed?.filters ?? const []);
            }
            if (!_active.remove(v)) _active.add(v);
            _resumeSearch();
          },
          badge: (counts[v] ?? 0).toString(),
          detail: _valueHint(v),
        ),
      if (key == Facet.from && _scope == null && _collection == null && values.total < 60) ..._checkSender(needle).take(60 - values.total),
    ];
  }

  // A read phone snippet has no sender information. Offer an explicit
  // thread search instead of counting an outgoing text as an incoming one.
  Iterable<_Hit> _checkSender(String needle) sync* {
    final eligible = _index.destinations.where((place) {
      final c = place.row.conversation;
      return c != null && !c.group && !c.unread && c.people.isNotEmpty && _index.visible(place);
    });
    final candidates = needle.isEmpty ? eligible : selectRows(eligible, MatchMode.phrase, needle, (place) {
      final person = place.row.conversation!.people.first;
      return MatchFields(fold(person.label), other: person.address);
    }).items;
    for (final place in candidates) {
      final person = place.row.conversation!.people.first;
      final from = _index.sender(place, person.address, person.label);
      if (_index.facets.matching([from]).isNotEmpty) continue;
      yield _action('check:${place.id}', person.label, Lucide.search, () {
        final search = SearchSpec(_plain, {..._chosen, from}, kind: _kind == _Kind.files ? 'files' : 'messages');
        unawaited(_searchIn(place, restore: search));
      }, detail: 'Search this chat to check the sender'.t);
    }
  }

  String _total(int n) => n == 1 ? '1 result'.t : '{n} results'.tf({'n': n});

  Widget _filterPreview(Tokens t, _Hit value) {
    final examples = _examples[value.id] ?? const [];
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
            _line(t, _total(int.parse(value.row.command.shortcut!))),
            const SizedBox(height: 16),
            const _Rule(),
            if (examples.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 20),
                child: _line(t, _index.scanning ? 'Searching…'.t : 'Try removing another filter.'.t),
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

  String _valueHint(FilterValue v) {
    if (v.field == Facet.tag) return v.id.startsWith('auto:') ? 'Chat category'.t : 'Personal tag'.t;
    if (v.field == Facet.place) {
      final item = _index.facets.matching([v]).firstOrNull?.parent;
      return item?.detail ?? '';
    }
    if (v.field == Facet.from) {
      final sample = _index.facets.matching([v]).firstOrNull;
      final source = sample?.parent;
      return source?.network?.name ?? (source?.title == v.label ? source?.detail : source?.title) ?? '';
    }
    return '${v.field.prefix}:${v.id}';
  }

  String _summary(SavedSearch s) => [
    if (s.effect != null) s.enabled ? 'Enabled'.t : 'Manual or paused'.t,
    if (s.spec.text.isNotEmpty) s.spec.text,
    if (s.spec.kind != 'all') _Kind.values.byName(s.spec.kind).label.t,
    if (s.spec.scope != null) 'This chat'.t,
    for (final f in s.spec.filters) '${f.field.label.t} ${f.label.t}',
    if (s.spec.deep) 'Older cached messages'.t,
  ].join(' · ');

  void _restore(SavedSearch s, {bool manage = false}) {
    final spec = s.spec;
    final place = spec.scope == null ? null : _index.destinations.where((h) => h.placeId == spec.scope).firstOrNull;
    if (spec.scope != null && place == null) {
      if (manage) {
        _editing = s;
        _showPanel(_Panel.delete);
      } else if (_panel == null) {
        _showPanel(_Panel.saved);
      }
      _error = 'This chat is unavailable'.t;
      _redraw();
      return;
    }
    _collection = null;
    _scope = null;
    _panel = null;
    _problem = null;
    _waiting = false;
    _parsed = null;
    _filter = _Kind.values.byName(spec.kind);
    _active
      ..clear()
      ..addAll(spec.filters);
    _index.resetContent(older: spec.deep);
    _setText(spec.text);
    if (place != null) {
      unawaited(_searchIn(place, restore: spec));
    } else {
      _change();
    }
    if (manage) {
      _editing = s;
      _showPanel(_Panel.rule);
    }
    _field.requestFocus();
  }

  void _manage(SavedSearch s) => _restore(s, manage: true);
  void _saveSearch(bool automate) {
    final name = _text.text.trim();
    if (name.isEmpty || name.length > 80 || _library.searches.any((s) => fold(s.name) == fold(name))) {
      _error = name.isEmpty
          ? 'Enter a name'.t
          : name.length > 80
          ? 'Use 80 characters or fewer'.t
          : 'Choose a different name'.t;
      _redraw();
      return;
    }
    final s = SavedSearch(name, _spec);
    _library.searches.insert(0, s);
    _library.commit();
    if (automate) {
      _manage(s);
    } else {
      _resumeSearch();
    }
  }

  void _editTags(_Hit hit) {
    _tagging = hit;
    _showPanel(_Panel.tags);
  }

  void _showCollection(SearchEffect effect) {
    _collection = effect;
    _panel = null;
    _active.clear();
    _scope = null;
    _filter = _Kind.all;
    _setText('');
    _index.resetContent(older: true);
    _change();
    _field.requestFocus();
  }

  Iterable<_Hit> _panelRows() sync* {
    if (!_library.readable && _panel != _Panel.filters) {
      yield _action('unavailable', 'Saved searches could not be read'.t, Lucide.circleAlert, _backPanel);
      return;
    }
    final s = _editing;
    switch (_panel) {
      case _Panel.filters:
        for (final key in Facet.values) {
          yield _action('filter:${key.name}', key.label.t, _icons[key]!, () => _pick(key), badge: '${key.prefix}:');
        }
      case _Panel.save:
        final description = _summary(SavedSearch('', _spec));
        yield _action('save-only', 'Save search'.t, Lucide.bookmark, () => _saveSearch(false), detail: description);
        yield _action('automate', 'Save and automate'.t, Lucide.workflow, () => _saveSearch(true), detail: description);
      case _Panel.saved:
        if (_library.canUndo) {
          yield _action('undo', 'Undo last run'.t, Lucide.undo2, _library.undo);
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
        if (_library.reminders.isNotEmpty) {
          yield _action(
            'reminders',
            'Reminders'.t,
            Lucide.bell,
            () => _showCollection(SearchEffect.remind),
            badge: _library.reminders.length.toString(),
          );
        }
        if (_library.digest.isNotEmpty) {
          yield _action(
            'digest',
            'TL;DR'.t,
            Lucide.bookOpen,
            () => _showCollection(SearchEffect.digest),
            badge: _library.digest.length.toString(),
          );
        }
        if (_library.searches.isEmpty && _library.digest.isEmpty && _library.reminders.isEmpty) {
          yield _action(
            'empty',
            'No saved searches yet'.t,
            Lucide.bookmark,
            _backPanel,
            detail: 'Choose filters or type a search, then select Save search.'.t,
          );
        }
      case _Panel.tags:
        final ref = _tagging!.ref;
        final tags = {'Review', ..._library.tagNames};
        final name = _text.text.trim();
        if (name.isNotEmpty && name.length <= 48 && !tags.any((v) => fold(v) == fold(name))) {
          yield _action('create-tag', "${'Create tag'.t} · $name", Lucide.plus, () {
            _library.toggleTag(ref, name, thread: _tagging!.thread);
            _resumeSearch();
          });
        }
        for (final (i, label) in tags.indexed) {
          final selected = _library.tags[ref]?.any((v) => fold(v) == fold(label)) ?? false;
          yield _action('tag:$i', label, selected ? Lucide.check : Lucide.tag, () {
            _library.toggleTag(ref, label, thread: _tagging!.thread);
            _resumeSearch();
          }, detail: selected ? 'Remove from this result'.t : 'Add to this result'.t);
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
          if (rule.trigger != SearchTrigger.manual) {
            yield _action(
              'switch',
              rule.enabled ? 'Pause automation'.t : 'Enable automation'.t,
              rule.enabled ? Lucide.pause : Lucide.check,
              () {
                if (rule.enabled) {
                  rule.enabledAt = null;
                  _library.commit();
                } else {
                  _showPanel(_Panel.enable);
                }
              },
              detail: 'Runs on this device while Uplink is open and unlocked.'.t,
            );
          }
        }
        if (_library.canUndo) yield _action('undo', 'Undo last run'.t, Lucide.undo2, _library.undo);
        yield _action('delete', 'Delete saved search'.t, Lucide.trash, () => _showPanel(_Panel.delete));
      case _Panel.trigger:
        for (final trigger in SearchTrigger.values) {
          final manualOnly = s!.spec.scope != null || s.spec.deep;
          yield _action(
            'when:${trigger.name}',
            _triggerLabel(trigger),
            s.trigger == trigger ? Lucide.check : Lucide.clock,
            () {
              s.configure(trigger, s.effect);
              _library.commit();
              _showPanel(_Panel.rule);
            },
            disabled: manualOnly && trigger != SearchTrigger.manual,
            detail: manualOnly ? 'Scoped or extended history runs on command.'.t : 'Changing the trigger pauses this automation.'.t,
          );
        }
      case _Panel.effect:
        for (final effect in SearchEffect.values) {
          yield _action(
            'then:${effect.name}',
            _effectLabel(effect),
            s!.effect == effect ? Lucide.check : Lucide.workflow,
            () {
              s.configure(s.trigger, effect);
              _library.commit();
              _showPanel(_Panel.rule);
            },
            detail: switch (effect) {
              SearchEffect.review => 'Skip results already tagged Review.'.t,
              SearchEffect.digest => 'Keep a private list in TL;DR without marking anything read.'.t,
              SearchEffect.remind => 'Show a reminder in Uplink on this device.'.t,
            },
          );
        }
      case _Panel.enable || _Panel.preview:
        final rule = s!;
        final enable = _panel == _Panel.enable;
        _index.prepare(_scope);
        if (rule.spec.filters.isNotEmpty) _index.ensureFacets();
        _restoreKept();
        if (_index.scanning || _index.resolving || _waiting || _driveLoading) {
          yield _action('loading', 'Checking matches…'.t, Lucide.clock, () {}, disabled: true);
          return;
        }
        final matches = _index.matches(rule.spec).toList();
        final targets = matches.where((h) => _library.eligible(h.ref, rule.effect!)).toList();
        final count = targets.length.toString();
        final applying = _text.text.trim().isEmpty;
        if (applying) {
          yield _action(
            'apply',
            enable ? 'Confirm automation'.t : 'Apply to {n} results'.tf({'n': count}),
            Lucide.check,
            () {
              if (enable) {
                rule.enabledAt = DateTime.now().millisecondsSinceEpoch;
                _library.commit();
              } else {
                final changed = _library.run(rule, targets.map((h) => h.target), DateTime.now());
                toast(context, 'Updated {n} results'.tf({'n': changed}));
              }
              _showPanel(_Panel.rule);
            },
            disabled: !enable && targets.isEmpty,
            detail: enable
                ? '${_triggerLabel(rule.trigger)} · ${_effectLabel(rule.effect)}'
                : "${_effectLabel(rule.effect)} · ${'{n} already applied'.tf({'n': matches.length - targets.length})}",
          );
        }
        for (final h in targets) {
          yield _action('sample:${h.id}', h.title, Lucide.eye, () => _run(h), detail: h.detail);
        }
      case _Panel.delete:
        yield _action('cancel', 'Cancel'.t, Lucide.arrowLeft, _backPanel);
        yield _action('confirm-delete', 'Delete search and automation'.t, Lucide.trash, () {
          _library.searches.remove(s);
          _library.commit();
          _showPanel(_Panel.saved);
        }, detail: 'Previous tags, reminders and TL;DR items will stay.'.t);
      default:
        break;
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
      final hint = (_picker != null && _panel == _Panel.picker) || _parsed?.pending != null
          ? 'Choose a value · counts reflect the other filters'.t
          : _panel == _Panel.preview
          ? 'Preview only · Enter on Apply to confirm'.t
          : '';
      return Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(20, 2, 18, 13),
        child: Row(
          children: [
            Flexible(child: _line(t, _panelTitle, 13, _CommandPreviewState._blue)),
            if (_index.scanning || _index.resolving || _driveLoading) ...[const SizedBox(width: 10), _line(t, 'Counting…'.t)],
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
                      _collection == SearchEffect.digest ? 'TL;DR'.t : 'Reminders'.t,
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
                          '${v.field.label.t} · ${v.label.t}',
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
                  for (final key in [Facet.from, if (_scope == null) Facet.place, Facet.tag, Facet.has, Facet.when])
                    if (!filters.any((f) => f.field == key))
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 6),
                        child: _small(t, key.label.t, _icons[key]!, () => _pick(key), id: 'pick-${key.name}', menu: true),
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
                _ranking || _index.scanning || _index.resolving
                    ? '…'
                    : narrow
                    ? _index.total.toString()
                    : _total(_index.total),
              ),
            ),
            if (_plain.isNotEmpty || filters.isNotEmpty || _scope != null || _kind != _Kind.all)
              _small(t, 'Save search'.t, Lucide.bookmarkCheck, () => _showPanel(_Panel.save), id: 'save', iconOnly: narrow),
          ],
        ],
      ),
    );
  }

  Widget _coverage(Tokens t, {bool extend = false}) => _small(
    t,
    extend
        ? 'Include older cached messages'.t
        : _index.scanning
        ? 'Searching…'.t
        : _index.deep
        ? 'Extended cache'.t
        : 'Recent only'.t,
    Lucide.clock,
    () {
      _index.resetContent(older: !_index.deep);
      _redraw();
      _field.requestFocus();
    },
    id: extend ? 'extend-empty' : 'coverage',
  );

  Widget _itemActions(Tokens t, _Hit hit) {
    final ref = hit.ref;
    final tags = _library.tags[ref] ?? const <String>{};
    final due = _library.reminders[ref];
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Wrap(
        spacing: 5,
        runSpacing: 6,
        children: [
          for (final (i, tag) in tags.indexed)
            _small(
              t,
              tag,
              Lucide.tag,
              () {
                _active.add(FilterValue.personal(tag));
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
              if (due != null) {
                _library.removeItem(ref, SearchEffect.remind);
              } else {
                final rule = SavedSearch('', _spec)..effect = SearchEffect.remind;
                _library.run(rule, [hit.target], DateTime.now());
                toast(context, 'Reminder set for tomorrow at 9 AM in Uplink'.t);
              }
            },
            id: 'remind',
          ),
          if (_library.digest.contains(ref))
            _small(t, 'Remove from TL;DR'.t, Lucide.x, () => _library.removeItem(ref, SearchEffect.digest), id: 'remove-digest'),
        ],
      ),
    );
  }
}
