import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../account/account.dart';
import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../me/me.dart';
import '../../plugins/plugin_sync.dart';
import '../../plugins/portable_sync.dart';
import '../common/common.dart' show Choice, push, showChoices;
import '../settings/settings.dart' show SettingsSectionScreen;

/// "Sync plugins across my devices" (GMFB-9, @kevin: "It would be convenient to sync plugins across devices at least
/// for the messaging apps and stuff"): in Settings › Plugins and under the Marketplace's Added. On unless switched off;
/// without an Uplink account it says so and nothing is synced (lib/plugins/plugin_sync.dart).
Widget pluginSyncSection(BuildContext context, AppState app) => ListenableBuilder(
      listenable: Listenable.merge([app, Account.instance, Me.instance.curlLost, PortableSync.instance]),
      builder: (context, _) {
        final account = Account.instance.signedIn;
        final portable = PortableSync.instance;
        final on = core.pluginSyncEnabled(account ? app.choice(PluginSync.onKey, '') : null);
        return PaneSection(
          key: const ValueKey('plugin-sync'),
          title: 'Your devices',
          children: [
            SettingRow(
              icon: const AppIcon(Lucide.refreshCw, size: 18),
              label: 'Sync plugins across my devices',
              hint: Text(account
                  ? 'Plugins you add or remove here are added or removed on your other devices signed in to your Uplink account. Network setup and the connection list have their own controls.'
                  : 'Sign in to an Uplink account to sync which plugins are on across your devices.'),
              disabled: !account,
              control: GlacierSwitch(
                checked: on,
                ariaLabel: 'Sync plugins across my devices',
                onCheckedChange: account
                    ? (yes) {
                        app.set(PluginSync.onKey, yes ? 'on' : 'off');
                        PluginSync.instance.setEnabled(yes);
                      }
                    : null,
              ),
            ),
            if (account) ...[
              for (final topic in PortableTopic.values) _topic(portable, topic),
              if (portable.pending || portable.problem != null)
                SettingRow(icon: const AppIcon(Lucide.refreshCw, size: 18),
                    label: portable.problem ?? 'Changes waiting to sync'),
              SettingRow(
                label: portable.recovering ? 'Checking relay copies…' : 'Recover synced data',
                icon: const AppIcon(Lucide.refreshCw, size: 18),
                hint: Text(portable.recoveryStatus ?? 'Use the relay where changes went missing. Merge surviving copies with the home relay.'),
                onPress: portable.recovering ? null : () => showChoices(context,
                  title: 'Merge saved copies with the home relay?',
                  choices: [Choice('Merge my data', Lucide.refreshCw, portable.reconcile,
                    hint: 'Combine inbox lists, newer profile text, enabled plugin choices and sync groups from this device and relay. This can restore missing data across devices. Provider sign-ins stay unchanged.')]),
              ),
              if (portable.enabled(PortableTopic.connections))
                _ConnectionList(key: ValueKey(Account.instance.address), sync: portable),
            ],
            // The relay says nothing is kept where this device has seen it kept (Me.curlLost): nothing is written
            // over it, so nothing of this device's syncs, and the writers fail quietly. Said here.
            if (account && Me.instance.curlLost.value)
              SettingRow(
                key: const ValueKey('plugin-sync-lost'),
                icon: const AppIcon(Lucide.triangleAlert, size: 18),
                label: 'Your relay no longer has what your account synced',
                hint: Text('It answers that nothing is kept for your account, though this device has seen it kept there. Until it is back, plugins and sign-ins on this device are not synced to your other devices.'.t),
              ),
          ],
        );
      },
    );

Widget _topic(PortableSync sync, PortableTopic topic) {
  final (label, hint) = switch (topic) {
    PortableTopic.drafts => ('Sync unsent drafts', 'Share encrypted text up to 8 KiB per draft for seven days in Uplink chats and spaces. Attachments and SMS stay here.'),
    PortableTopic.packs => ('Sync reviewed plugin settings', 'Share switches and menu choices for matching reviewed versions. Free text and plugins with incoming rules stay here.'),
    PortableTopic.connections => ('Sync my connection list', 'Share network and workspace names and workspace visibility with your devices. This list contains no sign-in details.'),
    PortableTopic.preferences => ('Sync plugin preferences', 'Share translation languages, automatic translation, reply suggestions and quiet hours.'),
    PortableTopic.filters => ('Sync filters and spam preferences', 'Share category visibility, spam sensitivity and muting. Learned senders and exceptions stay here.'),
    PortableTopic.reminders => ('Sync space reminders', 'Share snoozes and reminders for spaces. Only the device that set a reminder sends an alert. Message text stays here.'),
  };
  return SettingRow(
    key: ValueKey('portable-${topic.name}'),
    label: label,
    hint: Text(hint.t),
    control: GlacierSwitch(checked: sync.enabled(topic), ariaLabel: label,
      onCheckedChange: (on) => sync.setEnabled(topic, on)),
  );
}

class _ConnectionList extends StatefulWidget {
  const _ConnectionList({super.key, required this.sync});
  final PortableSync sync;
  @override
  State<_ConnectionList> createState() => _ConnectionListState();
}

class _ConnectionListState extends State<_ConnectionList> {
  bool expanded = false, hidden = false;

  void _actions(ConnectionListing item) {
    final sync = widget.sync;
    final network = item.network;
    showChoices(context, title: item.label, choices: [
      if (network != null)
        Choice(item.status == 'Ready here' ? 'Manage or sign out here' : 'Set up here',
            Lucide.link, () => push<void>(context, (_) => SettingsSectionScreen('inbox-${network.id}'))),
      Choice(item.hidden ? 'Show on this device' : 'Hide on this device', Lucide.eye,
          () => sync.hide(item.id, !item.hidden)),
      if (!item.forgotten)
        Choice('Move to top', Lucide.arrowUp, () => sync.moveFirst(item.id)),
      if (!item.forgotten)
        Choice('Rename in my list', Lucide.pencil, () {
          if (!mounted) return;
          var name = '';
          showChoices(context, title: 'Rename in my list', header: GlacierInput(
            placeholder: item.label, ariaLabel: 'Connection label', onChange: (value) => name = value,
          ), choices: [
            Choice('Save label', Lucide.check, () {
              if (!mounted) return;
              if (core.pluginConnectionLabel(name) case final label?) sync.rename(item.id, label);
            }),
            Choice('Use original name', Lucide.refreshCw, () { if (mounted) sync.rename(item.id, ''); }),
          ]);
        }),
      if (item.forgotten)
        Choice('Add to my connection list', Lucide.link, () => sync.list(item.id, true))
      else
        Choice('Forget from my account', Lucide.trash2, () => sync.list(item.id, false),
            danger: true, hint: 'It leaves the list on all your devices. You stay signed in.'),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.sync.listings;
    final plan = core.panelConnections([for (final r in rows) (hidden: r.hidden, forgotten: r.forgotten)], hidden);
    final visible = plan.visible;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(
        expanded: rows.isEmpty ? null : expanded,
        child: SettingRow(label: 'My connections', icon: const AppIcon(Lucide.link, size: 18),
          hint: rows.isEmpty ? Text('Connections appear here after setup.'.t) : null,
          onPress: rows.isEmpty ? null : () => setState(() => expanded = !expanded)),
      ),
      if (expanded) ...[
        for (final item in [for (final i in plan.shown) rows[i]])
            SettingRow(key: ValueKey(item.id), label: item.label,
              hint: Text(item.forgotten ? 'Removed from list'.t : item.hidden ? 'Hidden here'.t : item.status.t),
              onPress: () => _actions(item)),
        if (visible < rows.length)
          SettingRow(label: hidden ? 'Hide removed and hidden listings' : 'Show removed and hidden listings',
              onPress: () => setState(() => hidden = !hidden)),
      ],
    ]);
  }
}
