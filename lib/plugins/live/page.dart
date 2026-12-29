import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../ui/common/common.dart';
import 'provider.dart';
import 'runtime.dart';
import 'space.dart';

/// One native settings and status surface. No remote markup or action targets.
class LivePage extends StatefulWidget {
  const LivePage({super.key, required this.runtime, required this.offline, required this.active, this.icon});
  final LiveRuntime runtime;
  final Widget offline;
  final bool Function() active;
  final Uint8List? icon;
  @override
  State<LivePage> createState() => _LivePageState();
}

class _LivePageState extends State<LivePage> {
  LiveRuntime get job => widget.runtime;
  LiveProvider get provider => job.provider;
  late final fields = {for (final f in provider.fields) f.key: TextEditingController(text: f.initial)};
  final client = TextEditingController();
  final moderators = <String>{};
  LiveDestination? target;
  bool useKey = false;

  @override
  void dispose() {
    for (final field in fields.values) {
      field.dispose();
    }
    client.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (!widget.active()) return;
    FocusScope.of(context).unfocus();
    await job.connect({for (final entry in fields.entries) entry.key: entry.value.text}, clientId: client.text, target: target, moderators: Set.of(moderators));
    if (!mounted) return;
    if (job.connected || !job.active) {
      for (final f in provider.fields) {
        if (f.secret) fields[f.key]!.clear();
      }
    }
  }

  void _choose(List<LiveDestination> options) {
    void select(LiveDestination? next) {
      if (mounted && widget.active()) {
        setState(() {
          target = next;
          moderators.clear();
        });
      }
    }

    showChoices(
      context,
      title: 'Choose a Space'.t,
      choices: [
        if (provider.access == LiveAccess.moderate) Choice('This device only'.t, target == null ? Lucide.check : Lucide.lock, () => select(null)),
        for (final option in options) Choice(option.label, option == target ? Lucide.check : Lucide.hash, () => select(option)),
      ],
    );
  }

  Widget _action(String label, VoidCallback? press, {bool primary = false}) {
    final t = context.tokens;
    return Opacity(
      opacity: press == null ? .52 : 1,
      child: GlacierPressable(
        onPressed: press,
        builder: (context, state) => Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(3)),
          decoration: BoxDecoration(
            color: t.color(
              primary
                  ? 'app-ink'
                  : state.pressed || state.hovered
                  ? 'app-paper-3'
                  : 'app-paper-2',
            ),
            borderRadius: BorderRadius.circular(t.radius('md')),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color(primary ? 'app-paper' : 'app-ink')),
          ),
        ),
      ),
    );
  }

  Widget _actions(List<LiveAction> actions) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsets.only(top: t.space(3)),
      child: Wrap(spacing: t.space(2), runSpacing: t.space(2), children: [for (final action in actions) _action(action.label.t, () => job.act(action.id))]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final detail = pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.4);
    final heading = pageText(t, t.fontSize('sm'), weight: 'semibold');
    final title = pageText(t, t.fontSize('lg'), weight: 'semibold');
    Widget gap(int v) => SizedBox(height: t.space(v));
    Widget field(TextEditingController control, String label, {bool secret = false}) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        gap(4),
        Text(label, style: heading),
        gap(2),
        GlacierInput(
          controller: control,
          ariaLabel: label,
          autoCorrect: false,
          spellCheck: false,
          type: secret ? GlacierInputType.password : GlacierInputType.text,
          maxLength: 1024,
        ),
      ],
    );
    return ListenableBuilder(
      listenable: job,
      builder: (context, _) {
        if (!widget.active() || !job.active) {
          return GhostPage(
            title: provider.name,
            body: const Center(child: Tr('This plugin is no longer active.')),
          );
        }
        final canEdit = job.ready && !job.connecting && !job.connected && !job.forgetting;
        final view = job.view;
        final grant = job.grant;
        final options = provider.access == LiveAccess.local ? const <LiveDestination>[] : job.delivery.options;
        final destination = grant == null ? target : options.where((s) => s.space == grant.space && s.circle == grant.circle).firstOrNull;
        final shared = provider.access == LiveAccess.moderate;
        final oauth = job.auth;
        final signingIn = job.canSignIn && !useKey;
        final signInLabel = oauth?.signInLabel?.t;
        final people = canEdit && destination != null && shared ? job.delivery.people(destination) : const <Participant>[];
        final status = job.connecting
            ? 'Finish signing in'.t
            : job.connected
            ? (view?.status.t ?? (job.error == null ? 'Connecting…'.t : 'Check connection'.t))
            : 'Set up connection'.t;
        return GhostPage(
          title: provider.name,
          loadingLabel: job.ready ? null : 'Loading connection'.t,
          body: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: ListView(
                padding: EdgeInsets.all(t.space(4)),
                children: [
                  Row(
                    children: [
                      if (widget.icon case final icon?) ...[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(t.radius('md')),
                          child: Image.memory(icon, width: 44, height: 44, excludeFromSemantics: true),
                        ),
                        SizedBox(width: t.space(3)),
                      ],
                      Expanded(child: Text(status, style: title)),
                    ],
                  ),
                  gap(3),
                  if (canEdit) ...[
                    Text(provider.instructions.t, style: detail),
                    for (final f in provider.fields)
                      if (!signingIn || f.key != oauth?.keyField) field(fields[f.key]!, f.label.t, secret: f.secret),
                    if (signingIn && oauth != null && job.configuredClient.isEmpty) ...[
                      field(client, 'Public client ID'.t),
                      gap(2),
                      Text(
                        oauth.port == 0
                            ? 'Use a desktop OAuth client for browser sign-in.'.t
                            : 'Register the callback {url} for a public client.'.tf({'url': 'http://${oauth.loopback}:${oauth.port}/'}),
                        style: detail,
                      ),
                    ],
                    if (job.canSignIn && oauth?.keyField != null)
                      SettingRow(
                        label: useKey ? signInLabel ?? 'Sign in with browser'.t : 'Use an API key instead'.t,
                        copies: false,
                        onPress: () => setState(() {
                          useKey = !useKey;
                          fields[oauth!.keyField]!.clear();
                          client.clear();
                        }),
                      ),
                    if (provider.access != LiveAccess.local) ...[
                      gap(4),
                      PaneSection(
                        title: shared ? 'Moderator Space'.t : 'Announce in'.t,
                        children: [
                          SettingRow(
                            key: const ValueKey('live-space'),
                            icon: const AppIcon(Lucide.hash, size: 18),
                            label: destination?.label ?? (shared ? 'This device only'.t : 'Choose a Space'.t),
                            pressIsMenu: true,
                            copies: false,
                            onPress: options.isNotEmpty || destination != null ? () => _choose(options) : null,
                          ),
                        ],
                      ),
                      gap(2),
                      Text(
                        shared
                            ? (destination == null
                                  ? 'Optional. Choose a private Mixed text Space to let moderators manage the queue.'.t
                                  : 'You and the people you select can use commands. Everyone in this Space can read the replies.'.t)
                            : 'Choose a Mixed or Agents only text Space where you can post and delegate.'.t,
                        style: detail,
                      ),
                      if (people.isNotEmpty)
                        PaneSection(
                          children: [
                            for (final person in people)
                              SettingRow(
                                label: person.name,
                                copies: false,
                                control: GlacierSwitch(
                                  checked: moderators.contains(person.id),
                                  ariaLabel: person.name,
                                  onCheckedChange: (v) => setState(() {
                                    if (v) {
                                      moderators.add(person.id);
                                    } else {
                                      moderators.remove(person.id);
                                    }
                                  }),
                                ),
                              ),
                          ],
                        ),
                    ],
                    gap(4),
                    Text(
                      job.desktop
                          ? 'Uplink saves this connection on this device and checks it while running.'.t
                          : 'Uplink saves this connection on this device. Updates pause in the background.'.t,
                      style: detail,
                    ),
                  ],
                  if (grant != null) ...[
                    Text(destination?.label ?? 'Space unavailable'.t, style: heading),
                    if (provider.commandHelp.isNotEmpty) ...[gap(2), Text(provider.commandHelp.t, style: detail)],
                  ],
                  if (job.error case final message?) ...[gap(3), Semantics(liveRegion: true, child: Text(message.t, style: heading))],
                  if (canEdit) ...[
                    gap(4),
                    _action(
                      signingIn ? signInLabel ?? 'Connect in browser'.t : 'Connect'.t,
                      provider.access == LiveAccess.post && target == null ? null : _connect,
                      primary: true,
                    ),
                  ],
                  if (job.connecting) ...[gap(2), _action('Cancel'.t, job.disconnect)],
                  if (view != null && view.actions.isNotEmpty) _actions(view.actions),
                  if (job.connected) ...[
                    gap(3),
                    SettingRow(label: 'Disconnect'.t, copies: false, onPress: job.disconnect, icon: const AppIcon(Lucide.link, size: 18)),
                  ],
                  if (view != null)
                    for (final row in view.rows) ...[
                      gap(3),
                      DecoratedBox(
                        decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(t.radius('md'))),
                        child: Padding(
                          padding: EdgeInsets.all(t.space(4)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(row.userText ? row.title : row.title.t, style: pageText(t, t.fontSize('md'), weight: 'semibold')),
                              if (row.detail.isNotEmpty) ...[gap(1), Text(row.detail.t, style: detail)],
                              if (row.actions.isNotEmpty) _actions(row.actions),
                            ],
                          ),
                        ),
                      ),
                    ],
                  gap(4),
                  SettingRow(
                    label: 'Open offline tool'.t,
                    icon: const AppIcon(Lucide.calculator, size: 18),
                    copies: false,
                    onPress: () => push<void>(context, (_) => widget.offline),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
