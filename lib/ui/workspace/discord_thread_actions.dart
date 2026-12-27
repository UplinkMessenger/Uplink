part of 'workspace_pages.dart';

core.ThreadArchiveRow _archiveRow(Map<String, Object?> row) => (
  id: row['id'] as String,
  name: "${row['name']}",
  locked: row['locked'] == true,
  canReopen: row['can_reopen'] == true,
);

/// Wait for a confirmed child chat before navigating. A dialog that is
/// cancelled or loses its original workspace cannot redirect another page.
Future<String?> _askDiscordThread(
  BuildContext context,
  AccountHelper network,
  String parent, {
  InboxMessage? message,
  bool private = false,
  core.ThreadArchiveRow? archived,
}) async {
  final team = network.workspaceOf(parent);
  if (team == null) return null;
  final epoch = network.accessEpoch;
  final id = await push<String>(
    context,
    (_) => _DiscordThreadAction(
      network: network,
      parent: parent,
      team: team,
      epoch: epoch,
      message: message,
      archived: archived,
      private: private,
    ),
  );
  if (id == null || !context.mounted) return null;
  if (!core.linkedThreadResult(
    epoch: epoch, active: network.accessEpoch, actor: team.me,
    current: network.workspaceOf(id)?.me, member: network.channelOf(id)?.member,
  )) {
    return null;
  }
  openWorkspaceChat(context, network, id);
  return id;
}

class _DiscordThreadAction extends StatefulWidget {
  const _DiscordThreadAction({
    required this.network,
    required this.parent,
    required this.team,
    required this.epoch,
    required this.private,
    this.message,
    this.archived,
  });
  final AccountHelper network;
  final String parent;
  final InboxWorkspace team;
  final int epoch;
  final bool private;
  final InboxMessage? message;
  final core.ThreadArchiveRow? archived;

  @override
  State<_DiscordThreadAction> createState() => _DiscordThreadActionState();
}

class _DiscordThreadActionState extends State<_DiscordThreadAction> {
  final _name = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _canSubmit => core.screenForm(text: _name.text, busy: _busy, allowEmpty: widget.archived != null) != null;

  Future<void> _submit() async {
    if (!_canSubmit) return;
    final entry = widget.archived;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final n = widget.network;
      final id = entry == null
          ? await n.startDiscordThread(widget.parent, _name.text, message: widget.message?.id, epoch: widget.epoch, private: widget.private)
          : await n.reopenDiscordThread(widget.parent, entry.id, epoch: widget.epoch);
      if (!mounted) return;
      if (ModalRoute.of(context)?.isCurrent == false) {
        setState(() => _busy = false);
        return;
      }
      Navigator.of(context).pop(id);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = plainError(e);
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final n = widget.network;
    final entry = widget.archived;
    final action = entry != null
        ? 'Reopen thread'
        : widget.private
        ? 'Start private thread'
        : 'Start thread';
    final parent = n.channelOf(widget.parent);
    final where = parent == null ? widget.team.name : '#${parent.name} · ${widget.team.name}';
    return GhostPage(
      title: action,
      subtitle: where,
      body: ListenableBuilder(
        listenable: n,
        builder: (context, _) {
          if (n.discordThreadWorkspace(widget.parent, widget.epoch)?.me != widget.team.me ||
              (entry == null && !n.canStartThread(widget.parent, private: widget.private))) {
            return const Center(child: Text('This conversation is no longer available.'));
          }
          return ListView(
            padding: EdgeInsets.all(t.space(4)),
            children: [
              if (entry == null) ...[
                if (widget.message case final source?) ...[
                  Text(
                    source.text.isEmpty ? 'Attachment' : source.text,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2')),
                  ),
                  SizedBox(height: t.space(3)),
                ],
                GlacierInput(
                  key: const ValueKey('discord-thread-name'),
                  controller: _name,
                  placeholder: 'Thread name',
                  ariaLabel: 'Thread name',
                  autoFocus: true,
                  maxLength: 100,
                  disabled: _busy,
                  onChange: (_) => setState(() => _error = null),
                  onSubmitted: (_) => _submit(),
                ),
                SizedBox(height: t.space(2)),
                Text(
                  widget.private
                      ? 'Only invited members and people with Manage Threads can see this thread.'
                      : 'Anyone who can see this channel can see the new thread.',
                ),
              ] else ...[
                Text(
                  entry.name,
                  style: pageText(t, t.fontSize('lg'), weight: 'semibold', color: t.color('app-ink')),
                ),
                SizedBox(height: t.space(2)),
                Text(
                  entry.locked
                      ? 'This thread will become active again and stay locked. No message will be sent.'
                      : 'This thread will become active again. No message will be sent.',
                ),
              ],
              if (_error != null) ...[SizedBox(height: t.space(3)), Text(_error!, key: const ValueKey('discord-thread-error'))],
              SizedBox(height: t.space(4)),
              Wrap(
                spacing: t.space(2),
                runSpacing: t.space(2),
                children: [
                  WorkspaceButton(
                    key: const ValueKey('discord-thread-submit'),
                    filled: true,
                    onPressed: _canSubmit ? _submit : null,
                    child: Text(_busy ? 'Working…' : action),
                  ),
                  WorkspaceButton(onPressed: _busy ? null : () => Navigator.of(context).maybePop(), child: const Text('Cancel')),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Discord's gateway lists active threads. Request a single archive page only
/// for a channel the user opens. Joined private threads have a separate cursor.
class DiscordArchivePage extends StatefulWidget {
  const DiscordArchivePage({super.key, required this.network, required this.parent, required this.title, required this.includePrivate});
  final AccountHelper network;
  final String parent, title;
  final bool includePrivate;

  @override
  State<DiscordArchivePage> createState() => _DiscordArchivePageState();
}

class _DiscordArchivePageState extends State<DiscordArchivePage> {
  late final _epoch = widget.network.accessEpoch;
  core.ThreadArchive? _held;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load(reset: true);
  }

  Future<void> _load({bool reset = false, bool? private}) async {
    final request = core.linkedArchiveStart(held: _held, reset: reset, private: private);
    if (request == null) return;
    setState(() {
      _held = request;
      _error = null;
    });
    void finish({String? cursor, List<core.ThreadArchiveRow> rows = const [], Object? error}) {
      if (!mounted) return;
      final updated = core.linkedArchiveFinish(held: _held!, request: request.request, next: cursor, rows: rows);
      if (updated == null) return;
      setState(() {
        _held = updated;
        _error = error == null ? null : plainError(error);
      });
    }

    try {
      final page = await widget.network.archivedThreads(widget.parent, epoch: _epoch, cursor: request.cursor, private: request.private);
      finish(cursor: page.next, rows: page.threads.map(_archiveRow).toList());
    } catch (e) {
      finish(error: e);
    }
  }

  Future<void> _reopen(core.ThreadArchiveRow row) async {
    final opened = await _askDiscordThread(context, widget.network, widget.parent, archived: row);
    if (opened != null && mounted) setState(() => _held = core.linkedArchiveReopened(_held!, row.id));
  }

  Widget _row(Tokens t, core.ThreadArchiveRow row) => Padding(
        padding: EdgeInsets.symmetric(vertical: t.space(2)),
        child: Row(
          children: [
            Expanded(child: Text(row.name, maxLines: 2, overflow: TextOverflow.ellipsis)),
            SizedBox(width: t.space(2)),
            if (row.canReopen)
              WorkspaceButton(
                key: ValueKey('reopen-${row.id}'),
                small: true,
                onPressed: () => _reopen(row),
                child: Text(row.locked ? 'Reopen locked thread' : 'Reopen'),
              )
            else
              Text(
                row.locked ? 'Locked' : 'Read only',
                style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3')),
              ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final n = widget.network;
    final t = context.tokens;
    return GhostPage(
      title: 'Archived threads',
      subtitle: '#${widget.title}',
      body: ListenableBuilder(
        listenable: n,
        builder: (context, _) {
          if (n.discordThreadWorkspace(widget.parent, _epoch) == null || n.channelOf(widget.parent)?.canBrowseThreads == false) {
            return const Center(child: Text('This archive is no longer available.'));
          }
          final held = _held!;
          return ListView(
            padding: EdgeInsets.all(t.space(4)),
            children: [
              Wrap(
                spacing: t.space(2),
                runSpacing: t.space(2),
                children: [
                  if (widget.includePrivate) ...[
                    WorkspaceButton(
                      small: true,
                      filled: !held.private,
                      onPressed: () => _load(reset: true, private: false),
                      child: const Text('Public'),
                    ),
                    WorkspaceButton(
                      small: true,
                      filled: held.private,
                      onPressed: () => _load(reset: true, private: true),
                      child: const Text('Joined private'),
                    ),
                  ],
                  WorkspaceButton(small: true, onPressed: held.loading ? null : () => _load(reset: true), child: const Text('Refresh')),
                ],
              ),
              SizedBox(height: t.space(3)),
              for (final row in held.rows) _row(t, row),
              if (held.loading && held.rows.isEmpty)
                BonedList(count: 6, row: (context, i) => _row(t, (id: 'bone-$i', name: boneWords(18, i), canReopen: true, locked: false)))
              else if (_error != null) ...[
                Text(_error!),
                Center(
                  child: WorkspaceButton(onPressed: _load, child: const Text('Retry')),
                ),
              ] else if (held.cursor.isNotEmpty)
                Center(
                  child: WorkspaceButton(onPressed: held.loading ? null : _load, child: const Text('Load more')),
                )
              else if (held.rows.isEmpty)
                const Text('No archived threads here.'),
            ],
          );
        },
      ),
    );
  }
}
