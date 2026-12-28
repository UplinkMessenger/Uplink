part of 'torrents.dart';

class _Review extends StatefulWidget {
  const _Review({required this.page});

  final TorrentsPage page;

  @override
  State<_Review> createState() => _ReviewState();
}

class _ReviewState extends State<_Review> {
  late final TorrentSession _session = widget.page.session;
  TorrentTransfers get _transfers => _session.transfers;
  final _finder = SettingsFinder();
  final _magnet = TextEditingController();
  final _filename = TextEditingController();
  final _scroll = ScrollController();
  final _selected = <int>{};
  TorrentPreview? _preview;
  TorrentPlan? _plan;
  String? _directory, _error;
  TorrentDestination? _destination;
  bool _reading = false, _busy = false, _seed = false, _seeding = false;
  int? _reviewId;
  late SettingOption _upload, _download, _period;
  static const _pageSize = 24;
  int _offset = 0;

  @override
  void initState() {
    super.initState();
    final page = widget.page;
    _destination = page.destination;
    _magnet.text = page.magnet ?? '';
    _defaults();
    if (page.torrentPath != null || page.sourcePath != null || page.sourceFiles != null) {
      _reading = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _run(() => _read(page.torrentPath ?? page.sourcePath, create: page.torrentPath == null,
              name: page.sourceName, sourceFiles: page.sourceFiles));
        }
      });
    }
  }

  void _defaults() {
    SettingOption choice(String key) {
      final setting = TorrentsPlugin.settings.firstWhere((s) => s.key == key);
      final saved = _session.prefs.get(key);
      return setting.options.firstWhere((o) => o.value == saved, orElse: () => setting.options.firstWhere((o) => o.value == setting.choice));
    }
    _upload = choice('upload');
    _download = choice('download');
    _period = choice('duration');
    _seed = false;
  }

  TorrentLimits get _limits => (
    upload: int.parse(_upload.value), download: int.parse(_download.value), seedSeconds: _seed ? int.parse(_period.value) : 0,
  );

  @override
  void dispose() {
    _cancelReview();
    _discardReview();
    _magnet.dispose();
    _filename.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _cancelReview() {
    final id = _reviewId;
    if (id == null) return;
    _reviewId = null;
    _transfers.cancelReview(id).ignore();
  }

  void _discardReview() {
    final preview = _preview;
    if (!_seeding && preview != null) _transfers.discard(preview).ignore();
  }

  void _top() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _run(Future<void> Function() task) async {
    if (_busy || !_transfers.active) return;
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      await task();
    } catch (e) {
      if (mounted) {
        _error = _failure(e is TorrentFailure ? e.code : 'storage');
        _top();
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _reading = false;
        });
      }
    }
  }

  Future<void> _pick({bool create = false, bool folder = false}) async {
    final path = await (folder ? _session.pickFolder('Choose a folder to share'.t) : _session.pickFile());
    if (path == null || !mounted) return;
    await _read(path, create: create);
  }

  Future<void> _read(String? source, {bool create = false, String? name, bool lookup = false, List<TorrentSource>? sourceFiles}) async {
    final id = _reviewId = _transfers.nextReview();
    setState(() => _reading = true);
    final TorrentPreview preview;
    try {
      preview = await (create
          ? _transfers.snapshot(source: source, name: name, sourceFiles: sourceFiles, reviewId: id)
          : lookup ? _transfers.lookup(source!, consent: true, reviewId: id) : _transfers.inspect(source!, reviewId: id));
      if (!mounted || _reviewId != id) {
        _transfers.discard(preview).ignore();
        return;
      }
    } catch (_) {
      if (_reviewId != id) return;
      rethrow;
    } finally {
      _reviewId = null;
    }
    _preview = preview;
    _selected
      ..clear()
      ..addAll(preview.files.map((f) => f.index));
    _filename.text = create ? '${preview.name}.torrent' : '';
    _magnet.clear();
    _top();
  }

  void _reset() {
    _discardReview();
    _directory = null;
    _destination = widget.page.destination;
    _preview = null;
    _plan = null;
    _error = null;
    _offset = 0;
    _filename.clear();
    _selected.clear();
    _defaults();
    _top();
  }

  void _edit(VoidCallback change) {
    if (_busy || !mounted) return;
    setState(() {
      _plan = null;
      _error = null;
      change();
    });
  }

  Iterable<TorrentEntry> get _picked => _preview!.files.where((f) => _selected.contains(f.index));

  Future<void> _local() async {
    final path = await _session.pickFolder('Choose a download folder'.t);
    if (path == null || !mounted) return;
    _directory = path;
    _destination = null;
    _plan = null;
  }

  Future<void> _files() async {
    final target = await _chooseDestination(context, [
      for (final f in _picked) IncomingFile(source: f.path, name: f.path, size: f.bytes),
    ]);
    if (target == null || !mounted) return;
    _destination = target;
    _directory = null;
    _plan = null;
  }

  String? get _leaf {
    final name = _filename.text.trim();
    if (name.isEmpty) return null;
    if (name == '.' || name == '..' || name != torrentLeaf(name) || name.contains(':')) {
      throw const TorrentFailure('unsafePath');
    }
    return name;
  }

  Future<void> _save() async {
    final name = _leaf;
    if (name == null) throw const TorrentFailure('unsafePath');
    final folder = await _session.pickFolder('Save the .torrent file in'.t);
    if (!mounted || folder == null) return;
    final file = name.toLowerCase().endsWith('.torrent') ? name : '$name.torrent';
    await _transfers.save(_preview!, '$folder/$file');
    if (mounted) toast(context, 'Saved {name}'.tf({'name': file}));
  }

  void _checkTarget() {
    final target = _destination;
    if (target == null) {
      if (_directory == null) throw const TorrentFailure('missing');
      return;
    }
    if (!target.allowed) throw const TorrentFailure('permission');
    final name = _selected.length == 1 ? _leaf : null;
    final conflicts = target.conflicts(name == null ? _picked.map((f) => f.path) : [name]);
    if (conflicts.isNotEmpty) throw const TorrentFailure('conflict');
  }

  Future<void> _check() async {
    _checkTarget();
    final plan = await _transfers.preflight(
      _preview!, _selected, directory: _directory,
      saveAs: _selected.length == 1 ? _leaf : null,
    );
    if (mounted) _plan = plan;
  }

  Future<void> _start() async {
    _checkTarget();
    final target = _destination;
    final session = _session;
    final job = await session.transfers.start(_plan!, _limits, consent: true);
    _preview = null; // The worker consumed the token.
    if (mounted) _reset();
    if (target != null && session.transfers.active) {
      try {
        await session.select(job.id, target);
      } catch (_) {
        if (mounted) toast(context, 'Download started. Choose the Files folder again after a restart.'.t);
      }
    }
  }

  Future<void> _startSeed() async {
    _seeding = true;
    try {
      await _transfers.seed(_preview!, _limits, consent: true);
      if (mounted) _reset();
    } catch (_) {
      _seeding = false;
      if (!mounted) _discardReview();
      rethrow;
    } finally {
      _seeding = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final preview = _preview;
    final creating = preview?.magnet != null;
    final sections = <Widget>[
      if (_error != null) SettingsCallout(key: const ValueKey('torrent-error'), child: Text(_error!)),
      if (_reading) ...[
        Boned(label: 'Reading files…'.t, child: const PaneSection(title: 'Files', children: [
          SettingRow(label: 'Workshop materials', value: Text('10 MB')),
          SettingRow(label: 'Notes', value: Text('2 MB')),
        ])),
        SettingRow(
          key: const ValueKey('torrent-cancel-review'), label: 'Cancel review', icon: AppIcon(Lucide.x, size: 18),
          disabled: _reviewId == null, onPress: () => setState(_cancelReview),
        ),
      ] else if (preview == null) ...[
        ..._open(),
        _Jobs(_session),
      ] else ...[
        _contents(preview, creating),
        if (!creating) _location(),
        if (creating) _export(preview),
        _network(creating),
        if (!creating) _confirmation(),
        SettingRow(label: 'Back to transfers', icon: AppIcon(Lucide.arrowLeft, size: 18), disabled: _busy, onPress: () => setState(_reset)),
      ],
    ];
    return GhostPage(
      title: preview == null ? 'Torrents'.t : creating ? 'Create torrent'.t : 'Add torrent'.t,
      body: SettingsPaneScope(
        finder: _finder,
        child: ListView.separated(
          controller: _scroll,
          padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(8) + MediaQuery.paddingOf(context).bottom),
          itemCount: sections.length,
          separatorBuilder: (_, _) => SizedBox(height: t.space(4)),
          itemBuilder: (_, i) => sections[i],
        ),
      ),
    );
  }

  List<Widget> _open() => [
    PaneSection(title: 'Add torrent', description: const Tr('Public BitTorrent v1 over DHT only. Private trackers are unsupported.'), children: [
      SettingRow(
        key: const ValueKey('torrent-open'), label: 'Open a .torrent file', icon: AppIcon(Lucide.file, size: 18),
        hint: const Tr('Review the files offline.'), disabled: _busy, onPress: () => _run(() => _pick()),
      ),
      SettingRowBox(child: GlacierInput(
        key: const ValueKey('torrent-magnet'), controller: _magnet,
        placeholder: 'Paste a magnet link'.t, ariaLabel: 'Magnet link'.t,
        autoCorrect: false, spellCheck: false, autoCapitalize: TextCapitalization.none, disabled: _busy,
      )),
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: _magnet,
        builder: (context, value, _) => SettingRow(
          key: const ValueKey('torrent-lookup'), label: 'Look up files with peers',
          icon: AppIcon(Lucide.magnet, size: 18),
          hint: const Tr('Peers can see your IP address and which torrent you request.'),
          disabled: _busy || value.text.trim().isEmpty,
          onPress: () => _run(() => _read(value.text.trim(), lookup: true)),
        ),
      ),
    ]),
    PaneSection(title: 'Create torrent', description: const Tr('Folder snapshots skip hidden names starting with a dot. Nothing is shared until you seed.'), children: [
      SettingRow(
        key: const ValueKey('torrent-create-file'), label: 'Choose a file', icon: AppIcon(Lucide.filePlus, size: 18),
        disabled: _busy, onPress: () => _run(() => _pick(create: true)),
      ),
      SettingRow(
        key: const ValueKey('torrent-create-folder'), label: 'Choose a folder', icon: AppIcon(Lucide.folderPlus, size: 18),
        disabled: _busy, onPress: () => _run(() => _pick(create: true, folder: true)),
      ),
    ]),
  ];

  Widget _contents(TorrentPreview preview, bool snapshot) {
    final files = preview.files;
    final all = _selected.length == files.length;
    final size = fileSize(_picked.fold<int>(0, (sum, f) => sum + f.bytes));
    final count = '{selected} of {total} files'.tf({'selected': _selected.length, 'total': files.length});
    return PaneSection(title: preview.name, children: [
      SettingRow(
        key: const ValueKey('torrent-count'),
        label: snapshot ? 'Files in this snapshot'.t : count, value: Text(size),
        hint: snapshot || files.length == 1 ? null : Text(all ? 'Clear selection'.t : 'Select all'.t),
        disabled: _busy,
        onPress: snapshot || files.length == 1 ? null : () => _edit(() {
          _filename.clear();
          if (all) {
            _selected.clear();
          } else {
            _selected.addAll(files.map((f) => f.index));
          }
        }),
      ),
      for (final file in files.skip(_offset).take(_pageSize))
        SettingRow(
          key: ValueKey('torrent-file-${file.index}'),
          label: file.path, hint: Text(fileSize(file.bytes)),
          disabled: _busy,
          control: snapshot ? null : GlacierSwitch(
            checked: _selected.contains(file.index), ariaLabel: file.path,
            onCheckedChange: (yes) => _edit(() {
              _filename.clear();
              if (yes) {
                _selected.add(file.index);
              } else {
                _selected.remove(file.index);
              }
            }),
          ),
        ),
      if (_offset > 0) SettingRow(label: 'Previous files', icon: AppIcon(Lucide.arrowLeft, size: 18),
        onPress: () => setState(() { _offset -= _pageSize; _top(); })),
      if (files.length > _offset + _pageSize) SettingRow(label: 'Next files', icon: AppIcon(Lucide.arrowRight, size: 18),
        onPress: () => setState(() { _offset += _pageSize; _top(); })),
    ]);
  }

  Widget _location() {
    final target = _destination;
    return PaneSection(title: 'Destination', children: [
      SettingRow(
        key: const ValueKey('torrent-local'), icon: AppIcon(Lucide.hardDrive, size: 18),
        label: 'Folder on this computer', hint: _directory == null ? null : Text(_directory!),
        disabled: _busy, onPress: () => _run(_local),
      ),
      SettingRow(
        key: const ValueKey('torrent-files'), icon: AppIcon(Lucide.folder, size: 18),
        label: target?.label ?? 'Choose a Files folder'.t,
        hint: target == null ? null : Text(_audience(target)),
        disabled: _busy || _selected.isEmpty, onPress: () => _run(_files),
      ),
      if ((_directory != null || target != null) && _selected.length == 1)
        SettingRowBox(child: GlacierInput(
          key: const ValueKey('torrent-save-as'), controller: _filename, ariaLabel: 'Save as'.t,
          placeholder: 'Save as {name}'.tf({'name': torrentLeaf(_picked.single.path)}),
          disabled: _busy, autoCorrect: false, autoCapitalize: TextCapitalization.none, onChange: (_) => _edit(() {}),
        )),
    ]);
  }

  Widget _export(TorrentPreview preview) => PaneSection(
    title: 'Share this snapshot',
    description: const Tr('Folder snapshots skip hidden names starting with a dot. Anyone with the .torrent can see file names and request the files from peers.'),
    children: [
      SettingRowBox(child: GlacierInput(
        key: const ValueKey('torrent-export-name'), controller: _filename, ariaLabel: 'Torrent file name'.t,
        disabled: _busy, autoCorrect: false, autoCapitalize: TextCapitalization.none,
      )),
      SettingRow(
        key: const ValueKey('torrent-save'), label: 'Save .torrent file', icon: AppIcon(Lucide.download, size: 18),
        disabled: _busy, onPress: () => _run(_save),
      ),
      SettingRow(
        key: const ValueKey('torrent-copy'), label: 'Copy magnet link', icon: AppIcon(Lucide.copy, size: 18),
        disabled: _busy, onPress: () => copyWithFeedback(context, preview.magnet!, 'Magnet link copied'.t),
      ),
    ],
  );

  Widget _option(String label, List<SettingOption> options, SettingOption current, ValueChanged<SettingOption> choose) => SettingRow(
    label: label, value: Text(current.label.t), disabled: _busy,
    onPress: () => showChoices(context, title: label, choices: [
      for (final option in options)
        Choice(option.label, option == current ? Lucide.check : Lucide.circle, () {
          if (mounted) setState(() => choose(option));
        }),
    ]),
  );

  Widget _network(bool creating) => PaneSection(
    title: 'Public BitTorrent',
    description: Text(creating
        ? 'Seeding shares this snapshot and your IP address with peers over DHT.'.t
        : 'Public v1 torrents over DHT only, without private trackers. Peers see your IP address. You upload pieces while downloading.'.t),
    children: [
      if (!creating) _option('Download limit', TorrentsPlugin.rates, _download, (value) => _download = value),
      _option('Upload limit', TorrentsPlugin.rates, _upload, (value) => _upload = value),
      SettingRow(
        key: const ValueKey('torrent-seeding'), label: creating ? 'Offer this snapshot to peers' : 'Keep seeding after download',
        disabled: _busy,
        control: GlacierSwitch(
          checked: _seed, onCheckedChange: (yes) { if (!_busy) setState(() => _seed = yes); }, ariaLabel: 'Seed torrent'.t,
        ),
      ),
      if (_seed) _option('Seed for', TorrentsPlugin.periods, _period, (value) => _period = value),
      if (creating && _seed)
        SettingRow(
          key: const ValueKey('torrent-seed'), label: 'Start seeding', icon: AppIcon(Lucide.hardDriveUpload, size: 18),
          disabled: _busy, onPress: () => _run(_startSeed),
        ),
    ],
  );

  Widget _confirmation() {
    final plan = _plan;
    final bytes = plan == null ? null : '{size} free'.tf({'size': fileSize(plan.free)});
    final conflicts = plan?.conflicts ?? const <String>[];
    return PaneSection(children: [
      if (plan != null) SettingRow(
        label: fileSize(plan.bytes), value: Text(bytes!),
        hint: conflicts.isNotEmpty ? Text('${_failure('conflict')} ${conflicts.take(3).join(', ')}')
            : !plan.fits ? Text(_failure('noSpace')) : Text(_destination?.label ?? _directory!),
      ),
      if (plan == null || !plan.fits) SettingRow(
        key: const ValueKey('torrent-check'), label: 'Check destination', icon: AppIcon(Lucide.folderOpen, size: 18),
        disabled: _busy || _selected.isEmpty || (_directory == null && _destination == null), onPress: () => _run(_check),
      ) else SettingRow(
        key: const ValueKey('torrent-start'), label: 'Start download', icon: AppIcon(Lucide.download, size: 18),
        disabled: _busy, onPress: () => _run(_start),
      ),
    ]);
  }
}
