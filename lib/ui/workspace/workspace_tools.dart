/// Uplink hosts these controls. A form is inert data and sees only its own inputs.
library;

import 'package:uplink_core/uplink_core.dart' as core;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../app_state.dart';
import '../../plugins/workspace_collections.dart';
import 'workspace_collections.dart';
import '../../l10n/words.dart';
import '../../kit/settings_type.dart';
import '../../kit/semantic_colors.dart';
import '../../art/app_icon.dart';
import '../../inbox/account_helper.dart';
import '../../inbox/inbox.dart';
import '../../inbox/workspaces.dart';
import '../../plugins/pack/pack.dart';
import '../../plugins/registry.dart';
import '../../plugins/workspace_access.dart';
import '../common/common.dart';
import '../inbox/inbox_ui.dart' show InboxChatScreen;
import 'workspace_pages.dart' show WorkspaceButton;

String _result(WorkspaceResult r) => switch (r) {
  WorkspaceResult.completed => 'Saved on this device'.t,
  WorkspaceResult.denied => 'Access changed. Choose the destination again.'.t,
  WorkspaceResult.stale => 'The original message is unavailable.'.t,
  WorkspaceResult.unavailable => 'Check the connection or channel delay and try again.'.t,
  WorkspaceResult.full => 'Remove a saved message first. You can keep up to 50.'.t,
  WorkspaceResult.cancelled => 'The composer changed. Your draft is untouched.'.t,
};

/// Supply only cards from this owner and account. A later use must still
/// hold the same live card and pass the one-shot workspace grant.
core.SourceMatch matchWorkspaceSource(List<SavedSource> cards, String handle, {String? selected}) => core.screenSavedSource(
  rows: [for (final card in cards) (handle: card.ref.handle, change: core.WorkspaceChange.values.byName(card.change.name))],
  handle: handle, selected: selected,
);

List<Choice> sourceChoices(BuildContext context, InboxNetwork n, String chat, InboxMessage m) {
  if (n is! AccountHelper) return const [];
  final ref = WorkspaceRef.capture(n, chat, message: m);
  if (ref == null) return const [];
  final vault = n.sources;
  const owner = WorkspaceVault.personal;
  final cards = vault.list(owner, n.id, ref.account, ref.team);
  final match = matchWorkspaceSource(cards, ref.handle);
  final index = match.previous;
  final previous = index == null ? null : cards[index];
  void save(bool follow) {
    if (!context.mounted) return;
    final op = follow ? WorkspaceEffect.follow : WorkspaceEffect.save;
    final grant = WorkspaceGrant(plugin: owner, target: ref, effect: op, active: () => context.mounted);
    final result = grant.use(n, owner, op, ref, () {
      final label = m.date.toLocal().toString().split('.').first;
      return vault.save(owner, ref, label, watch: follow) == WorkspaceResult.completed;
    });
    toast(context, _result(result == WorkspaceResult.cancelled ? WorkspaceResult.full : result));
  }

  final app = AppState.of(context);
  final packs = spacePacks(app).toList();
  final pinners = [for (final i in core.workspacePinners([for (final p in packs) p.pack.spaces.toList()])) packs[i]];
  return [
    for (final p in pinners)
        Choice('Pin to ${p.name}', p.icon, () {
          if (!context.mounted) return;
          final allowed = PluginRegistry.instance.authorize(p, AppStore(app));
          final pending = (n, ref, m.date.toLocal().toString().split('.').first);
          push<void>(context, (_) => SpacesPage(plugin: p, authorized: allowed, pending: pending));
        }),
    if (previous == null)
      Choice('Save message', Lucide.bookmark, () => save(false))
    else
      Choice('Remove from saved', Lucide.trash2, () => vault.remove(previous)),
    if (match.watching)
      Choice('Stop following', Lucide.bell, () => save(false))
    else if (ref.check(n, WorkspaceEffect.follow) == WorkspaceResult.completed)
      Choice('Follow replies and edits', Lucide.bell, () => save(true)),
  ];
}

String _status(SelectedChange change) => switch (change) {
  SelectedChange.saved => 'Saved'.t,
  SelectedChange.following => 'Following changes'.t,
  SelectedChange.reaction => 'Reaction changed'.t,
  SelectedChange.reply => 'New thread reply'.t,
  SelectedChange.edited => 'Edited'.t,
  SelectedChange.deleted => 'Deleted'.t,
  SelectedChange.gap => 'Updates may be missing'.t,
};

class SavedSources extends StatelessWidget {
  const SavedSources({super.key, required this.network, required this.team});
  final AccountHelper network;
  final InboxWorkspace team;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: network,
    builder: (context, _) {
      final t = context.tokens;
      final entries = network.sources.forOwner(network.id, team.me, team.id);
      return GhostPage(
        title: 'Saved messages'.t,
        subtitle: team.name,
        body: ListView(
          padding: EdgeInsets.all(t.space(4)),
          children: [
            Text(
              'Private to this device. References expire after 90 days. Changes reflect messages received while connected.'.t,
              style: pageText(t, 14, color: t.color('app-ink-2')),
            ),
            if (entries.isEmpty) const Tr('No saved messages'),
            for (final entry in entries)
              Padding(
                padding: EdgeInsets.symmetric(vertical: t.space(2)),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('#${network.channelOf(entry.ref.chat)?.name ?? 'Unavailable'} · ${entry.label}', style: pageText(t, 15)),
                          if (entry.plugin != WorkspaceVault.personal) Text(entry.plugin, style: pageText(t, 13)),
                          Text(_status(entry.change), style: pageText(t, 13, color: t.color('app-ink-2'))),
                        ],
                      ),
                    ),
                    if (entry.change != SelectedChange.deleted)
                      WorkspaceButton(
                        child: const Tr('Open'),
                        onPressed: () {
                          final target = entry.ref;
                          final grant = WorkspaceGrant(
                            plugin: entry.plugin,
                            target: target,
                            effect: WorkspaceEffect.openSource,
                            active: () => network.sources.list(entry.plugin, network.id, team.me, team.id).contains(entry),
                          );
                          final result = grant.use(network, entry.plugin, WorkspaceEffect.openSource, target, () {
                            push<void>(context, (_) => InboxChatScreen(network: network, chatId: target.chat, source: target));
                            return true;
                          });
                          if (result != WorkspaceResult.completed) toast(context, _result(result));
                        },
                      ),
                    WorkspaceButton(child: const Tr('Remove'), onPressed: () => network.sources.remove(entry)),
                  ],
                ),
              ),
          ],
        ),
      );
    },
  );
}

/// A separate preview from the SMS sample runner. Nothing here can send.
class WorkspaceFormPage extends StatefulWidget {
  const WorkspaceFormPage({super.key, required this.pack, required this.destination, this.insert, this.existing = ''});
  final PluginPack pack;
  final String destination, existing;
  final WorkspaceResult Function(String)? insert;
  @override
  State<WorkspaceFormPage> createState() => _FormState();
}

class _FormState extends State<WorkspaceFormPage> {
  final _fields = <String, TextEditingController>{};
  String? _preview, _error;
  PackForm get form => widget.pack.form!;

  @override
  void initState() {
    super.initState();
    for (final f in form.fields) {
      _fields[f.id] = TextEditingController();
    }
  }

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _show() {
    setState(() {
      _error = null;
      try {
        // The pack cannot see the existing draft. Only the host combines them.
        final text = form.render({for (final e in _fields.entries) e.key: e.value.text});
        _preview = core.screenWorkspacePreview(widget.existing, text);
      } on FormatException catch (e) {
        _error = e.message;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GhostPage(
      title: widget.pack.name,
      body: ListView(
        padding: EdgeInsets.all(t.space(4)),
        children: [
          Text(widget.destination, style: pageText(t, 16, weight: 'semibold')),
          Text(
            widget.insert == null
                ? 'Preview only. No account is connected to this example.'.t
                : 'Allow this form once here. Only the fields below are used. Review your draft before sending.'.t,
            style: pageText(t, 14, color: t.color('app-ink-2')),
          ),
          if (_preview == null) ...[
            for (final f in form.fields) ...[
              SizedBox(height: t.space(4)),
              Text(f.required ? f.label : '${f.label} (optional)', style: pageText(t, 14)),
              if (f.kind == FormFieldKind.choice)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: WorkspaceButton(
                    child: Text(_fields[f.id]!.text.isEmpty ? 'Choose' : _fields[f.id]!.text),
                    onPressed: () => showChoices(
                      context,
                      title: f.label,
                      choices: [
                        for (final value in f.choices)
                          Choice(value, Lucide.check, () {
                            if (mounted) setState(() => _fields[f.id]!.text = value);
                          }),
                        if (!f.required)
                          Choice('Clear', Lucide.x, () {
                            if (mounted) setState(() => _fields[f.id]!.clear());
                          }),
                      ],
                    ),
                  ),
                )
              else
                GlacierInput(
                  key: ValueKey('workspace-field-${f.id}'),
                  controller: _fields[f.id]!,
                  ariaLabel: f.label,
                  placeholder: f.kind == FormFieldKind.number ? 'Digits only' : 'Enter text',
                  size: GlacierFieldSize.md,
                ),
            ],
            SizedBox(height: t.space(4)),
            WorkspaceButton(filled: true, onPressed: _show, child: const Tr('Preview draft')),
          ] else ...[
            Padding(
              padding: EdgeInsets.symmetric(vertical: t.space(5)),
              child: Text(_preview!, style: pageText(t, 16)),
            ),
            Wrap(
              spacing: 10,
              children: [
                WorkspaceButton(
                  child: const Tr('Edit'),
                  onPressed: () => setState(() {
                    _preview = null;
                    _error = null;
                  }),
                ),
                if (widget.insert != null)
                  WorkspaceButton(
                    filled: true,
                    onPressed: () {
                      final status = widget.insert!(_preview!);
                      if (status == WorkspaceResult.completed) {
                        Navigator.of(context).pop();
                      } else {
                        setState(() => _error = _result(status));
                      }
                    },
                    child: const Tr('Insert draft'),
                  ),
              ],
            ),
          ],
          if (_error != null) Text(_error!, style: pageText(t, 14, color: t.danger)),
        ],
      ),
    );
  }
}

/// Appears in the active channel or thread only if a form has been installed
/// and enabled. A signed replacement is a different instance and cancels use.
class WorkspaceForms extends StatelessWidget {
  const WorkspaceForms({
    super.key,
    required this.network,
    required this.chat,
    required this.root,
    required this.current,
    required this.existing,
    required this.insert,
  });
  final InboxNetwork network;
  final String chat;
  final String? root;
  final WorkspaceRef? Function() current;
  final String Function() existing;
  final bool Function(String) insert;

  @override
  Widget build(BuildContext context) {
    final registry = PluginRegistry.instance;
    final store = AppStore(AppState.of(context));
    return ListenableBuilder(
      listenable: registry,
      builder: (context, _) {
        core.WorkspacePlugin pluginStatus(PackPlugin p) => (form: p.pack.form != null, paused: p.paused, enabled: registry.isOn(p, store));
        final packs = registry.plugins.whereType<PackPlugin>().toList();
        final forms = [for (final i in core.workspaceForms(packs.map(pluginStatus).toList())) packs[i]];
        if (forms.isEmpty) return const SizedBox.shrink();
        final ref = WorkspaceRef.capture(network, chat, root: root);
        if (ref == null) return const SizedBox.shrink();
        final w = workspacesOf(network)!;
        final team = w.workspaceOf(chat)!;
        final label = [
          network.name,
          team.name,
          team.myName.isEmpty ? team.me : team.myName,
          '#${w.channelOf(chat)!.name}',
          if (root != null) 'Thread $root',
        ].join(' · ');
        void start(PackPlugin p) {
          final status = ref.check(network, WorkspaceEffect.draft);
          if (status != WorkspaceResult.completed) return toast(context, _result(status));
          final before = existing();
          final helper = network is AccountHelper ? network as AccountHelper : null;
          final epoch = helper?.accessEpoch;
          final authorized = registry.authorize(p, store);
          final grant = WorkspaceGrant(
            plugin: p.id,
            target: ref,
            effect: WorkspaceEffect.draft,
            active: () {
              if (!context.mounted) return false;
              final current = identical(registry, PluginRegistry.instance);
              final fresh = helper?.accessEpoch == epoch;
              final enabled = core.workspaceTools(
                mounted: context.mounted, current: current, fresh: fresh,
                authorized: fresh && current && authorized(),
              );
              return enabled && core.workspaceForms([pluginStatus(p)]).isNotEmpty;
            },
          );
          push<void>(
            context,
            (_) => WorkspaceFormPage(
              pack: p.pack,
              destination: label,
              existing: before,
              insert: (text) {
                if (!context.mounted) return WorkspaceResult.denied;
                final destination = current();
                if (destination == null) return WorkspaceResult.denied;
                return grant.use(network, p.id, WorkspaceEffect.draft, destination, () => core.screenWorkspaceInsert(before == existing(), context.mounted) && insert(text));
              },
            ),
          ).whenComplete(grant.revoke);
        }

        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: WorkspaceButton(
            child: const Tr('Forms'),
            onPressed: () => showChoices(
              context,
              title: label,
              choices: [
                for (final p in forms)
                  Choice(p.name, Lucide.pencil, () {
                    if (context.mounted) start(p);
                  }),
              ],
            ),
          ),
        );
      },
    );
  }
}
