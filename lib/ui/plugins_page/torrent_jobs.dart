part of 'torrents.dart';

String _stateWords(TorrentState state) => switch (state) {
  TorrentState.checking => 'Checking files'.t,
  TorrentState.downloading => 'Downloading'.t,
  TorrentState.seeding => 'Seeding'.t,
  TorrentState.complete => 'Complete'.t,
  TorrentState.paused => 'Paused'.t,
  TorrentState.failed => 'Failed'.t,
};

/// Files leaves the rest of its height for uploads and downloads, even
/// when there are hundreds of paused jobs. The full list is one press away.
class TorrentQueueSummary extends StatelessWidget {
  const TorrentQueueSummary({super.key, required this.jobs, required this.onOpen});

  final List<TorrentJob> jobs;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final active = jobs.where((j) => j.running);
    final count = '{active} of {total} active'.tf({'active': active.length, 'total': jobs.length});
    final bytes = active.fold<int>(0, (n, j) => n + j.bytes);
    final done = active.fold<int>(0, (n, j) => n + j.done);
    final progress = bytes == 0 ? '' : ' · ${(100 * done / bytes).floor()}%';
    return SettingRow(
      key: const ValueKey('torrent-summary'), label: 'Torrents', icon: AppIcon(Lucide.magnet, size: 18),
      hint: Text('$count$progress', maxLines: 1, overflow: TextOverflow.ellipsis),
      onPress: onOpen,
    );
  }
}

String _rate(int bytes) {
  for (final option in TorrentsPlugin.rates) {
    if (option.value == '$bytes') return option.label.t;
  }
  return '{rate} B/s'.tf({'rate': bytes});
}

String _remaining(int seconds) {
  if (seconds < 60) return '{n} s left'.tf({'n': seconds});
  final minutes = (seconds / 60).ceil();
  if (minutes < 60) return '{n} min left'.tf({'n': minutes});
  return '{hours} h {minutes} min left'.tf({'hours': minutes ~/ 60, 'minutes': minutes % 60});
}

Widget _progress(TorrentJob job) {
  final size = '{done} of {total}'.tf({'done': fileSize(job.done), 'total': fileSize(job.bytes)});
  final up = '{size} uploaded'.tf({'size': fileSize(job.uploaded)});
  final limits = [
    if (job.done < job.bytes) 'Download limit {rate}'.tf({'rate': _rate(job.downloadLimit)}),
    'Upload limit {rate}'.tf({'rate': _rate(job.uploadLimit)}),
  ];
  final activity = job.activity;
  final live = [
    if (activity != null && job.running) ...[
      if (job.state != TorrentState.seeding) '{rate}/s down'.tf({'rate': fileSize(activity.download)}),
      '{rate}/s up'.tf({'rate': fileSize(activity.upload)}),
      '{n} peers'.tf({'n': activity.peers}),
      if (job.state != TorrentState.seeding) '{n} seeds'.tf({'n': activity.seeders}),
      if (activity.remaining case final seconds?) _remaining(seconds),
    ],
  ];
  return SettingRow(
    key: ValueKey('torrent-progress-${job.id}'),
    icon: AppIcon(job.state == TorrentState.seeding ? Lucide.hardDriveUpload : Lucide.hardDriveDownload, size: 18),
    label: job.name,
    hint: Text([
      [_stateWords(job.state), size, up].join(' · '),
      if (live.isNotEmpty) live.join(' · '),
      if (job.state != TorrentState.complete) limits.join(' · '),
    ].join('\n')),
    layout: SettingRowLayout.stacked,
    control: GlacierProgressBar(
      value: job.bytes == 0 ? 0 : (100 * job.done / job.bytes).clamp(0.0, 100.0),
      ariaLabel: job.name,
    ),
  );
}

class _Jobs extends StatefulWidget {
  const _Jobs(this.session);

  final TorrentSession session;

  @override
  State<_Jobs> createState() => _JobsState();
}

class _JobsState extends State<_Jobs> {
  late final TorrentSession _session = widget.session;
  TorrentTransfers get _transfers => _session.transfers;

  @override
  void initState() {
    super.initState();
    unawaited(_transfers.refresh());
  }

  Future<void> _run(TorrentJob job, Future<void> Function() work) async {
    if (!_session.busy.add(job.id)) return;
    setState(() {});
    try {
      await work();
    } catch (e) {
      if (mounted) toast(context, _failure(e is TorrentFailure ? e.code : 'storage'), tone: GlacierToastTone.danger);
    } finally {
      _session.busy.remove(job.id);
      if (mounted) setState(() {});
    }
  }

  Future<void> _remove(TorrentJob job) async {
    var confirmed = false;
    await showChoices(context, title: 'Remove “{name}”?'.tf({'name': job.name}), choices: [
      Choice('Remove transfer', Lucide.trash2, () => confirmed = true, danger: true,
        hint: job.staged
            ? 'Deletes the private staged copy. Files already queued or uploaded stay in Uplink.'
            : 'Stops the transfer. Completed files in your folder stay in place.'),
    ]);
    if (!mounted || !confirmed) return;
    await _transfers.control(job.id, TorrentAction.remove);
    _session.destinations.remove(job.id);
    _session.sent.remove(job.id);
  }

  Future<void> _choose(TorrentJob job) async {
    final chosen = await _chooseDestination(context, _files(job));
    if (!mounted || chosen == null || !_transfers.active) return;
    if (chosen.conflicts(job.relativePaths).isNotEmpty) throw const TorrentFailure('conflict');
    await _session.select(job.id, chosen);
  }

  Future<void> _relocate(TorrentJob job) async {
    final directory = await _session.pickFolder('Choose a different download folder'.t);
    if (!mounted || directory == null || !_transfers.active) return;
    await _transfers.relocate(job.id, directory);
  }

  List<IncomingFile> _files(TorrentJob job) {
    final files = IncomingFile.ofPaths(job.paths);
    if (files.length != job.relativePaths.length) throw const TorrentFailure('missing');
    return [
      for (final (index, file) in files.indexed)
        IncomingFile(source: file.source, name: job.relativePaths[index], size: file.size, mime: file.mime),
    ];
  }

  Future<void> _publish(TorrentJob job, TorrentDestination dest) async {
    if (_session.sent.contains(job.id)) return;
    var approved = false;
    await showChoices(context, title: 'Upload to {folder}?'.tf({'folder': dest.label}),
      header: IncomingFilesList(files: _files(job), most: 6),
      choices: [
        Choice('Upload files', Lucide.hardDriveUpload, () => approved = true,
          hint: dest.drive ? 'Available on devices signed in to your account.' : 'Everyone in this space can read and save the files.'),
      ],
    );
    if (!approved || !mounted) return;
    await dest.upload(_transfers, job, _session.workspace);
    _session.sent.add(job.id);
    if (mounted) toast(context, 'Added to the Files upload queue.'.t);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_transfers, _session]),
    builder: (context, _) {
      if (!_transfers.loaded) return PaneSection(title: 'Transfers', children: BonedRow.many(1, value: 8, hint: 12));
      final error = _transfers.error;
      if (error != null) {
        return PaneSection(title: 'Transfers', children: [
          SettingRow(icon: AppIcon(Lucide.refreshCw, size: 18), label: 'Retry', hint: Text(_failure(error)), onPress: _transfers.refresh),
        ]);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final job in _transfers.jobs)
          Padding(padding: EdgeInsets.only(bottom: context.tokens.space(4)), child: _job(job)),
      ]);
    },
  );

  Widget _job(TorrentJob job) {
    final dest = _session.destinations[job.id];
    final sent = _session.sent.contains(job.id);
    final busy = _session.busy.contains(job.id);
    final action = switch (job.state) {
      TorrentState.paused => TorrentAction.resume,
      TorrentState.failed => TorrentAction.retry,
      TorrentState.complete => null,
      _ => TorrentAction.pause,
    };
    return PaneSection(key: ValueKey('torrent-job-${job.id}'), children: [
      _progress(job),
      if (job.directory case final directory?)
        SettingRow(
          key: ValueKey('torrent-relocate-${job.id}'),
          icon: AppIcon(Lucide.folder, size: 18),
          label: job.canRelocate ? 'Change download folder' : 'Download folder',
          hint: Text(directory), disabled: busy,
          onPress: job.canRelocate ? () => _run(job, () => _relocate(job)) : null,
        ),
      if (action != null) SettingRow(
        key: ValueKey('torrent-control-${job.id}'),
        icon: AppIcon(job.running ? Lucide.pause : Lucide.play, size: 18),
        label: switch (action) {
          TorrentAction.resume => 'Resume'.t,
          TorrentAction.retry => 'Retry'.t,
          _ => job.state == TorrentState.seeding ? 'Pause seeding'.t : 'Pause'.t,
        },
        hint: job.state == TorrentState.failed ? Text(_failure(job.error)) :
            job.state == TorrentState.paused ? const Tr('Peers can see your IP address when you reconnect.') : null,
        disabled: busy,
        onPress: () => _run(job, () => _transfers.control(job.id, action)),
      ),
      if (job.staged && !sent && dest != null && !job.canPublish)
        SettingRow(label: dest.label, hint: const Tr('You can upload after verification.')),
      if (job.canPublish && !sent) ...[
        SettingRow(
          key: ValueKey('torrent-target-${job.id}'),
          label: dest?.label ?? 'Choose a Files folder'.t, icon: AppIcon(Lucide.folder, size: 18),
          hint: dest == null ? null : Text(_audience(dest)),
          disabled: busy, onPress: () => _run(job, () => _choose(job)),
        ),
        if (dest != null) SettingRow(
          key: ValueKey('torrent-upload-${job.id}'),
          label: 'Upload to Files', icon: AppIcon(Lucide.hardDriveUpload, size: 18),
          disabled: busy, onPress: () => _run(job, () => _publish(job, dest)),
        ),
      ],
      if (sent) const SettingRow(label: 'Sent to the Files queue'),
      SettingRow(
        key: ValueKey('torrent-remove-${job.id}'),
        label: job.running ? 'Cancel and remove' : 'Remove transfer',
        icon: AppIcon(Lucide.trash2, size: 18),
        disabled: busy, onPress: () => _run(job, () => _remove(job)),
      ),
    ]);
  }
}

String _audience(TorrentDestination dest) => dest.drive
    ? 'Only your account. Upload separately after verification. Nested folders are preserved.'.t
    : 'Everyone in this space. Upload separately after verification. Nested folders are preserved.'.t;

/// Reuse the Files picker, then its path labels for all nested folders. Each
/// menu has closed before the next one is presented.
Future<TorrentDestination?> _chooseDestination(BuildContext context, List<IncomingFile> files) async {
  final store = FilesStore.instance;
  final mine = myFilesHere() ? await Drive.mine() : null;
  if (!context.mounted) return null;
  final spaces = [
    if (mine != null && store.canUpload(mine)) mine,
    ...addableFilesSpaces().where((c) => c.seed != mine?.seed),
  ];
  if (spaces.isEmpty) throw const TorrentFailure('permission');
  final checks = {for (final c in spaces) c.seed: store.uploadPermission(c)};
  VoiceChannel? selected;
  await showAddToSheet(context, files: files, spaces: spaces, onChoose: (c) => selected = c);
  final c = selected;
  if (c == null || !context.mounted) return null;
  bool allowed() => identical(store, FilesStore.instance) && checks[c.seed]!();
  if (!allowed()) throw const TorrentFailure('permission');
  final list = store.of(c);
  await list.refresh();
  if (!context.mounted) return null;
  if (!allowed()) throw const TorrentFailure('permission');
  if (!list.ready && list.error != null) throw const TorrentFailure('network');
  final folders = list.folders.toList()..sort();
  TorrentDestination? result;
  await showChoices(context, title: c.name, choices: [
    Choice('The top of the space', Lucide.layoutGrid, () => result = TorrentDestination(c, null)),
    for (final path in folders)
      Choice(SpaceFile.folderName(path), Lucide.folder, () => result = TorrentDestination(c, path),
        hint: SpaceFile.folderParent(path) == null ? null : folderWhere(SpaceFile.folderParent(path)!)),
  ]);
  if (!allowed()) throw const TorrentFailure('permission');
  return result;
}
