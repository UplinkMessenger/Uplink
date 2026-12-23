part of 'command_palette.dart';

/// One store per app and signed-in identity, shared with the TL;DR panel.
/// Use a separate local profile for SMS-only installs.
final _libraries = Expando<({String key, SearchLibrary value})>();
String get _profile => AppLock.instance.locked ? '' : "${Net.instance.id ?? ''}|${Account.instance.address ?? ''}";
SearchLibrary _libraryFor(AppState app) {
  final profile = _profile;
  final cached = _libraries[app];
  if (cached != null && cached.key == profile) return cached.value;
  final key = 'local_search_v1_${paletteId([profile])}';
  final value = SearchLibrary((s) {
    if (profile.isNotEmpty && profile == _profile) app.keep(key, s);
  }, raw: profile.isEmpty ? '' : app.choice(key, ''));
  _libraries[app] = (key: profile, value: value);
  return value;
}

/// What the search is made from, telling as it changes. Of the networks that is who is signed in, what they say has
/// changed ([InboxNetwork.changeCount]) and what Uplink keeps out of them, with the day, which the date filters go by:
/// not someone typing, which they tell of as well and no row shows.
class _Sources extends ChangeNotifier {
  _Sources() {
    _rest.addListener(notifyListeners);
    _networks = Look(Inbox.instance.changes, _there, notifyListeners);
  }

  late final Look _networks;
  final _rest = Listenable.merge([
    ConversationsScreen.searchChanges,
    Inbox.instance.switches,
    Voice.instance.messageChanges,
    Voice.instance.shape,
    // Not how far a file has got on its way: the list of files is all that is searched.
    FilesStore.instance.changes,
    Circles.instance,
  ]);

  static List<Object?> _there() => [
    for (final n in Inbox.instance.ready) ...[
      n,
      n.account,
      n.changeCount,
      n.heldIds,
      for (final kept in const ['archived', 'deleted', 'blocked']) n.localList(kept),
    ],
    DateTime.now().day,
  ];

  @override
  void dispose() {
    _networks.dispose();
    _rest.removeListener(notifyListeners);
    super.dispose();
  }
}

/// The first local weekday alarm strictly after [now]. Constructing each
/// morning by calendar date keeps it at 9 a.m. across daylight saving changes.
DateTime nextWeekdaySearch(DateTime now) {
  var day = DateTime(now.year, now.month, now.day, 9);
  while (!day.isAfter(now) || day.weekday > DateTime.friday) {
    day = DateTime(day.year, day.month, day.day + 1, 9);
  }
  return day;
}

/// No polling for an empty library. Arrival rules follow local data changes
/// even with the palette shut. Weekday runs and reminders catch up on resume.
class _PaletteTasks with WidgetsBindingObserver {
  _PaletteTasks(this.owner);
  final CommandPaletteState owner;
  late SearchLibrary library;
  AppState? _app;
  String? _bound;
  static int _nextEpoch = 0;
  int _epoch = 0;
  final _accounts = FollowedTopics.accounts;
  _Sources? _sourcesHeld;
  Timer? _later, _alarm;
  int _generation = 0;
  bool _running = false, _paused = false, _again = false;
  void bind(AppState app) {
    if (_app == app && _bound == _profile) return;
    if (_app == null) {
      _accounts.addListener(_identity);
      WidgetsBinding.instance.addObserver(this);
    } else {
      library.removeListener(_plan);
    }
    _app = app;
    _epoch = ++_nextEpoch;
    _bound = _profile;
    library = _libraryFor(app)..addListener(_plan);
    _plan();
  }

  void _identity() {
    if (_app == null || _bound == _profile) return;
    bind(_app!);
    if (owner.widget.open) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (owner.mounted && owner.widget.open) owner.widget.onOpenChange(false);
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _paused = state == AppLifecycleState.paused || state == AppLifecycleState.detached || state == AppLifecycleState.hidden;
    _plan();
  }

  void dispose() {
    _generation++;
    _accounts.removeListener(_identity);
    WidgetsBinding.instance.removeObserver(this);
    // Let go of as well: rules being run at this moment plan once more as they end.
    _sourcesHeld?.dispose();
    _sourcesHeld = null;
    _later?.cancel();
    _alarm?.cancel();
    if (_app != null) library.removeListener(_plan);
    _app = null;
  }

  void _changed() {
    if (_running) {
      _again = true;
      return;
    }
    if (_later?.isActive ?? false) return;
    _later = Timer(const Duration(milliseconds: 450), () => unawaited(_check()));
  }

  void _plan() {
    _generation++;
    _alarm?.cancel();
    _later?.cancel();
    final work = !_paused && library.hasWork && _bound != '' && _app != null;
    if (work && library.scheduled) {
      // The same from one plan to the next: news it has heard and not yet told of is not lost between them.
      _sourcesHeld ??= _Sources()..addListener(_changed);
      if (!_running) _changed();
    } else {
      _sourcesHeld?.dispose();
      _sourcesHeld = null;
    }
    if (!work) return;
    final now = DateTime.now();
    DateTime? next;
    for (final stamp in library.reminders.values) {
      if (stamp <= 0) continue;
      final at = DateTime.fromMillisecondsSinceEpoch(stamp);
      if (next == null || at.isBefore(next)) next = at;
    }
    if (library.searches.any((s) => s.enabled && s.trigger == SearchTrigger.weekday)) {
      final day = nextWeekdaySearch(now);
      if (next == null || day.isBefore(next)) next = day;
    }
    if (next != null) _alarm = Timer(next.difference(now), () => unawaited(_check()));
  }

  Future<void> _check() async {
    if (_running) {
      _changed();
      return;
    }
    if (_paused || _app == null || !owner.mounted || _bound != _profile || _bound == '') return;
    final now = DateTime.now();
    // Wait for the list to be available before consuming a weekday run.
    final ready = ConversationsScreen.live?.searchReady ?? false;
    final due = library.searches.where((s) => s.due(now) && (ready || s.trigger == SearchTrigger.arrival)).toList();
    final wake = library.reminders.keys.where((ref) {
      final time = library.reminders[ref]!;
      return time > 0 && time <= now.millisecondsSinceEpoch;
    }).toList();
    if (due.isEmpty && wake.isEmpty) return;
    _running = true;
    try {
      if (wake.isNotEmpty) {
        for (final ref in wake) {
          library.reminders[ref] = -library.reminders[ref]!;
        }
        library.commit();
        toast(owner.context, '{n} reminders due in Saved searches'.tf({'n': wake.length}));
      }
      if (due.isEmpty) return;
      final version = _generation;
      final arrivalsOnly = due.every((s) => s.trigger == SearchTrigger.arrival);
      final after = arrivalsOnly ? due.map((s) => s.enabledAt!).reduce((a, b) => a < b ? a : b) : null;
      final index = _PaletteIndex(owner, after: after)..load();
      if (myFilesHere() && due.any((rule) => rule.spec.kind != 'messages')) {
        try {
          final drive = await Drive.mine();
          if (!owner.mounted || version != _generation || _bound != _profile) {
            _again = true;
            return;
          }
          if (drive != null) index.addDrive(drive);
        } catch (_) {
          // The drive can be unavailable offline.
        }
      }
      if (due.any((rule) => rule.spec.filters.isNotEmpty)) index.ensureFacets();
      do {
        index.prepare(null);
        if (index.scanning) await Future<void>.delayed(const Duration(milliseconds: 8));
        if (!owner.mounted || version != _generation || _bound != _profile) {
          _again = true;
          return;
        }
      } while (index.scanning);
      for (final rule in due) {
        final targets = index.matches(rule.spec).map((h) => h.target);
        library.run(rule, targets, now, automatic: true);
      }
    } on SearchUnavailable {
      // Leave a failed rule due. Never advance its cursor on incomplete results.
      return;
    } finally {
      _plan();
      _running = false;
      if (_again && _sourcesHeld != null) _changed();
      _again = false;
    }
  }
}

/// The digest is a list of current source references. Opening it uses the
/// same access checks and result navigation as a normal palette search.
class SearchDigestStrip extends StatelessWidget {
  const SearchDigestStrip({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppState.of(context);
    return ListenableBuilder(
      listenable: FollowedTopics.accounts,
      builder: (context, _) {
        final library = _libraryFor(app);
        return ListenableBuilder(
          listenable: library,
          builder: (context, _) {
            final shell = AppShell.maybeOf(context);
            if (library.digest.isEmpty || shell == null) return const SizedBox.shrink();
            final label = 'Saved searches · {n} items'.tf({'n': library.digest.length});
            return Padding(
              padding: const EdgeInsets.only(top: 12),
              child: GlacierPressable(
                semanticLabel: label,
                onPressed: () => shell.quickSwitch(search: ChatSearch.digest()),
                builder: (context, state) => Row(
                  children: [
                    const AppIcon(Lucide.bookmark, size: 16),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(label, style: pageText(context.tokens, 14, weight: 'medium')),
                    ),
                    const AppIcon(Lucide.chevronRight, size: 16),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
