import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../app_state.dart';
import '../../inbox/account_helper.dart';
import '../../inbox/inbox.dart';
import '../../inbox/workspaces.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../plugins/pack/pack_plugin.dart';
import '../../plugins/workspace_collections.dart';
import '../../plugins/registry.dart';
import '../../plugins/workspace_access.dart';
import '../common/common.dart';
import '../inbox/inbox_ui.dart' show InboxChatScreen;
import 'workspace_pages.dart' show WorkspaceButton;

/// Both the sidebar and a message's Pin action land here. A pending pin
/// requires a separate destination choice and confirmation.
class SpacesPage extends StatefulWidget {
  const SpacesPage({
    super.key,
    required this.plugin,
    required this.authorized,
    this.pending,
  });
  final PackPlugin plugin;
  final bool Function() authorized;
  final (AccountHelper, WorkspaceRef, String)? pending;
  @override
  State<SpacesPage> createState() => _SpacesPageState();
}

typedef _Destination = ({
  InboxNetwork network,
  WorkspaceRef ref,
  String label,
  int unread,
});

class _SpacesPageState extends State<SpacesPage> {
  final input = TextEditingController();
  final search = TextEditingController();
  WorkspaceCollection? selected;
  String mode = '';
  bool pinned = false;
  PackPlugin get plugin => widget.plugin;
  bool has(String feature) => plugin.pack.spaces.contains(feature);
  bool get active => mounted && !plugin.paused && widget.authorized();
  late AppState app;
  late List<WorkspaceCollection> spaces;
  String? previous;
  String get key => WorkspaceCollection.key(plugin);
  static const colours = [
    0xff7265df,
    0xff168573,
    0xffc04c6d,
    0xff347cc9,
    0xffc87c22,
  ];
  static const icons = ['◆', '★', '☀', '♥', '✿', '⚑', '♫'];

  @override
  void dispose() {
    input.dispose();
    search.dispose();
    super.dispose();
  }

  void edit(String field) {
    input.text = field == 'Rename' ? selected!.name : '';
    search.clear();
    setState(() => mode = field);
  }

  bool save(core.WorkspaceEditKind action, {int row = 0, String value = ''}) {
    final index = selected == null ? 0 : spaces.indexOf(selected!);
    if (index < 0 || previous == null) return false;
    final next = core.workspaceEdit(
      previous: previous!, current: app.choice(key, '[]'), active: active,
      features: plugin.pack.spaces.toList(),
      change: (action: action, space: index, row: row, value: value),
    );
    if (next == null) return false;
    setState(() {
      previous = next;
      app.set(key, next);
      spaces = WorkspaceCollection.read(app, plugin);
      selected = switch (action) {
        core.WorkspaceEditKind.create => spaces.last,
        core.WorkspaceEditKind.remove => null,
        core.WorkspaceEditKind.earlier => spaces[index - 1],
        _ => spaces[index],
      };
      if (action == core.WorkspaceEditKind.remove) mode = '';
      if (action == core.WorkspaceEditKind.pin) pinned = true;
    });
    return true;
  }

  void submit() {
    final action = switch (mode) {
      'New space' => core.WorkspaceEditKind.create,
      'Rename' => core.WorkspaceEditKind.rename,
      'Note' => core.WorkspaceEditKind.note,
      'Task' => core.WorkspaceEditKind.task,
      _ => null,
    };
    if (action == null || !save(action, value: input.text)) {
      final max = mode == 'New space' || mode == 'Rename' ? 40 : 2000;
      toast(context, 'Enter 1–$max characters.');
      return;
    }
    mode = '';
    input.clear();
  }

  void pin(AccountHelper network, WorkspaceRef ref, String label) {
    final owner = WorkspaceCollection.key(plugin);
    final grant = WorkspaceGrant(
      plugin: owner,
      target: ref,
      effect: WorkspaceEffect.save,
      active: () => active && has('pins') && selected != null,
    );
    final result = grant.use(network, owner, WorkspaceEffect.save, ref, () {
      if (network.sources.save(owner, ref, label) !=
          WorkspaceResult.completed) {
        return false;
      }
      return save(core.WorkspaceEditKind.pin, value: ref.handle);
    });
    if (result != WorkspaceResult.completed) {
      toast(
        context,
        result == WorkspaceResult.cancelled
            ? 'Remove a saved message first. You can keep up to 50.'.t
            : 'The original message is unavailable.'.t,
      );
    }
  }

  void open(_Destination dest) {
    final grant = WorkspaceGrant(
      plugin: plugin.id,
      target: dest.ref,
      effect: WorkspaceEffect.openSource,
      active: () => active,
    );
    final result = grant.use(
      dest.network,
      plugin.id,
      WorkspaceEffect.openSource,
      dest.ref,
      () {
        push<void>(
          context,
          (_) => InboxChatScreen(
            network: dest.network,
            chatId: dest.ref.chat,
            source: dest.ref.message.isEmpty ? null : dest.ref,
          ),
        );
        return true;
      },
    );
    if (result != WorkspaceResult.completed) {
      toast(context, dest.ref.message.isEmpty ? 'This chat is unavailable'.t : 'The original message is unavailable.'.t);
    }
  }

  Widget button(String text, VoidCallback action, {bool primary = false}) =>
      WorkspaceButton(
        small: true,
        filled: primary,
        onPressed: action,
        child: Text(text),
      );
  Widget line(
    String text, {
    VoidCallback? tap,
    VoidCallback? remove,
    Widget? mark,
  }) {
    final label = Text(
      text,
      style: pageText(
        context.tokens,
        15,
        color: context.tokens.color('app-ink'),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          if (mark != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 10),
              child: mark,
            ),
          Expanded(
            child: tap == null
                ? label
                : GlacierPressable(
                    onPressed: tap,
                    builder: (_, _) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      child: label,
                    ),
                  ),
          ),
          if (remove != null) button('Remove', remove),
        ],
      ),
    );
  }

  /// A space's icon, on a round ground of the colour chosen for it.
  Widget mark(WorkspaceCollection space) => Container(
    width: 32,
    height: 32,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: Color(colours[space.colour % colours.length]).withValues(alpha: .24),
    ),
    child: Text(space.icon, style: pageText(context.tokens, 15)),
  );

  Widget heading(String title) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Text(title, style: pageText(context.tokens, 17, weight: 'semibold')),
  );
  Widget group(List<Widget> children) =>
      Wrap(spacing: 8, runSpacing: 8, children: children);

  @override
  Widget build(BuildContext context) {
    app = AppState.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        PluginRegistry.instance,
        Inbox.instance.changes,
      ]),
      builder: (context, _) {
        if (!active) {
          return GhostPage(
            title: plugin.name,
            body: const Center(
              child: Text('Enable this plugin and reopen it.'),
            ),
          );
        }
        final raw = app.choice(key, '[]');
        if (previous != raw) {
          previous = raw;
          spaces = WorkspaceCollection.read(app, plugin);
          selected = null;
          mode = '';
        }
        final s = selected;
        final pending = widget.pending;
        return GhostPage(
          title: plugin.name,
          subtitle: 'Private to this device',
          body: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              if (pending != null && !pinned) ...[
                heading('Pin message · ${pending.$3}'),
                if (s == null)
                  line('Choose a space below or create one.')
                else
                  group([
                    button(
                      'Pin here',
                      () => pin(pending.$1, pending.$2, pending.$3),
                      primary: true,
                    ),
                  ]),
              ],
              if (s == null) ...[
                heading('Your spaces'),
                if (spaces.isEmpty)
                  line(
                    'Group channels from Slack and Discord without moving the originals.',
                  ),
                for (final item in spaces)
                  line(
                    item.name,
                    mark: mark(item),
                    tap: () => setState(() {
                      selected = item;
                      mode = '';
                    }),
                  ),
                if (mode.isEmpty)
                  group([
                    button('New space', () => edit('New space'), primary: true),
                  ]),
              ] else ...[
                group([
                  button(
                    'All spaces',
                    () => setState(() {
                      selected = null;
                      mode = '';
                    }),
                  ),
                  button('Customise', () => edit('Settings')),
                ]),
                line(s.name, mark: mark(s)),
                if (mode == 'Settings') ...[
                  group([
                    for (final icon in icons)
                      button(
                        icon,
                        () => save(core.WorkspaceEditKind.icon, value: icon),
                        primary: s.icon == icon,
                      ),
                  ]),
                  const SizedBox(height: 10),
                  group([
                    for (final (i, c) in colours.indexed)
                      WorkspaceButton(
                        small: true,
                        onPressed: () => save(core.WorkspaceEditKind.colour, row: i),
                        child: Text(
                          '●',
                          style: TextStyle(color: Color(c), fontSize: 22),
                        ),
                      ),
                  ]),
                  const SizedBox(height: 10),
                  group([
                    button('Rename', () => edit('Rename')),
                    if (spaces.first != s)
                      button(
                        'Move up',
                        () => save(core.WorkspaceEditKind.earlier),
                      ),
                    if (has('quiet'))
                      button(
                        s.quiet ? 'Resume alerts' : 'Silence alerts',
                        () => save(core.WorkspaceEditKind.quiet),
                      ),
                    button('Delete space', () => edit('Delete')),
                    button('Done', () => edit('')),
                  ]),
                  if (has('quiet'))
                    line(
                      'Silencing a space stops Uplink inbox alerts for its channels, even in other spaces. It never changes Slack or Discord.',
                    ),
                ] else if (mode == 'Delete') ...[
                  line(
                    'Delete this space, its notes and tasks? Original channels and saved messages are kept.'.t,
                  ),
                  group([
                    button(
                      'Confirm delete',
                      () => save(core.WorkspaceEditKind.remove),
                    ),
                    button('Cancel', () => edit('')),
                  ]),
                ],
              ],
              if (['New space', 'Rename', 'Task', 'Note'].contains(mode)) ...[
                GlacierInput(
                  controller: input,
                  ariaLabel: mode,
                  placeholder: mode,
                  size: GlacierFieldSize.md,
                ),
                const SizedBox(height: 8),
                group([
                  button('Save', submit, primary: true),
                  button('Cancel', () => edit('')),
                ]),
              ],
              if (s != null && (mode == '' || mode == 'Channels'))
                ...contents(s),
            ],
          ),
        );
      },
    );
  }

  List<Widget> contents(WorkspaceCollection s) {
    final channels = <String, _Destination>{};
    final pins = <String, _Destination>{};
    for (final (n, ws) in railWorkspaces()) {
      if (n is! AccountHelper ||
          !{'discord', 'slack'}.contains(n.id) ||
          !ws.connected) {
        continue;
      }
      final prefix = '${n.name} · ${ws.name}';
      for (final c in n.shownChats) {
        if (n.workspaceOf(c.id)?.id != ws.id) continue;
        final ref = WorkspaceRef.capture(n, c.id);
        if (ref == null) continue;
        final handle = ref.handle;
        if (mode != 'Channels' && !s.channels.contains(handle)) continue;
        channels[handle] = (
          network: n,
          ref: ref,
          label: '$prefix · #${n.channelOf(c.id)!.name}',
          unread: ws.mutedNow || c.muted ? 0 : c.unread,
        );
      }
      if (has('pins')) {
        for (final source in n.sources.list(key, n.id, ws.me, ws.id)) {
          if (source.change == SelectedChange.deleted ||
              source.ref.check(n, WorkspaceEffect.openSource) !=
                  WorkspaceResult.completed) {
            continue;
          }
          pins[source.ref.handle] = (
            network: n,
            ref: source.ref,
            label:
                '$prefix · #${n.channelOf(source.ref.chat)!.name} · ${source.label}',
            unread: 0,
          );
        }
      }
    }
    if (mode == 'Channels') {
      return [
        group([button('Done', () => edit(''))]),
        heading('Choose joined channels'),
        GlacierInput(
          controller: search,
          ariaLabel: 'Filter channels',
          placeholder: 'Filter channels',
          size: GlacierFieldSize.md,
          onChange: (_) => setState(() {}),
        ),
        if (channels.isEmpty)
          line('Connect a workspace and sync its channels first.'),
        for (final e in channels.entries)
          if (e.value.label.toLowerCase().contains(search.text.toLowerCase()))
            line(
              '${s.channels.contains(e.key) ? '✓' : '＋'}  ${e.value.label}',
              tap: () => save(core.WorkspaceEditKind.channel, value: e.key),
            ),
      ];
    }
    return [
      if (s.quiet && has('quiet')) line('Alerts silenced'),
      group([
        button('Add channels', () => edit('Channels'), primary: true),
        if (has('notes')) button('New note', () => edit('Note')),
        if (has('tasks')) button('New task', () => edit('Task')),
      ]),
      heading('Channels'),
      if (s.channels.isEmpty)
        line('Add channels from any connected workspace.'),
      for (final id in s.channels)
        if (channels[id] case final dest?)
          line(
            '${dest.label}${dest.unread > 0 ? ' · ${dest.unread} unread' : ''}',
            tap: () => open(dest),
            remove: () => save(core.WorkspaceEditKind.channel, value: id),
          )
        else
          line(
            'Unavailable channel',
            remove: () => save(core.WorkspaceEditKind.channel, value: id),
          ),
      if (has('pins')) ...[
        heading('Pinned messages'),
        if (s.pins.isEmpty)
          line(
            'Use “Pin to ${plugin.name}” in a message menu. Pins expire after 90 days.',
          ),
        for (final id in s.pins)
          line(
            pins[id]?.label ?? 'Unavailable or expired',
            tap: pins[id] == null ? null : () => open(pins[id]!),
            remove: () => save(core.WorkspaceEditKind.unpin, value: id),
          ),
      ],
      if (has('tasks') && s.tasks.isNotEmpty) ...[
        heading('Tasks'),
        for (final (i, t) in s.tasks.indexed)
          line(
            '${t.$2 ? '✓' : '○'}  ${t.$1}',
            tap: () => save(core.WorkspaceEditKind.toggleTask, row: i),
            remove: () => save(core.WorkspaceEditKind.removeTask, row: i),
          ),
      ],
      if (has('notes') && s.notes.isNotEmpty) ...[
        heading('Notes'),
        for (final (i, n) in s.notes.indexed)
          line(n, remove: () => save(core.WorkspaceEditKind.removeNote, row: i)),
      ],
    ];
  }
}
