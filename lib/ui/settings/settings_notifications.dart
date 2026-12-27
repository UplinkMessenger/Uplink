/// Notifications, Android alerts, and sounds settings sections.
library;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../app/keep_running.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../platform_info.dart';
import '../../plugins/settings.dart' show pluginPages;
import '../../sms.dart';
import '../../app/sounds.dart';
import '../../store_build.dart';
import '../common/boned.dart';
import '../common/common.dart';
import '../chat/message_banner.dart' show NoticeWords;
import '../motion/motion.dart' show Unfold;
import '../people/profile_card.dart' show ProfileFace;
import '../inbox/rcs_setup.dart';
import 'settings_model.dart';
import 'settings_sound_previews.dart';
import '../calls/voice_screen.dart' show VolumeSlider;

Widget _icon(LucideIcon icon) => AppIcon(icon, size: 18);

/// Feature-owned notifications and sounds sections composed by the settings catalog.
List<SettingsSection> notificationsSettings({required OpenSettingsSection openSection}) => [
  SettingsSection(
    id: 'android-alerts',
    label: 'Android alerts',
    icon: _icon(Lucide.smartphone),
    hue: 'graphite',
    group: 'preferences',
    where: SettingsWhere.phone,
    page: _androidAlerts,
  ),
  SettingsSection(
    id: 'sounds',
    label: 'Sounds',
    icon: _icon(Lucide.audioLines),
    hue: 'mint',
    group: 'look',
    summary: (m) => !Sounds.instance.on
        ? 'Off'
        : 'On · ${Sounds.instance.quiet}%',
    page: (context, m) => _sounds(context, m, openSection),
  ),
  SettingsSection(
    id: 'notifications',
    // Android's notifications: the phone's own.
    where: SettingsWhere.phone,
    label: 'Notifications',
    icon: _icon(Lucide.bell),
    hue: 'coral',
    group: 'messages',
    summary: (m) => m.status == null ? (m.waiting('status') ? settingsWaiting : '') : (m.status!.notifications ? (m.app.flag('notif_preview') ? 'Allowed · previews shown' : 'Allowed · previews hidden') : 'Off in Android'),
    page: (context, m) => _notifications(context, m, openSection),
  ),
];

/// Settings › Notifications › Bubbles' switch (android Bubbles.PREF): on unless switched off.
const bubblesKey = 'notif_bubbles';

/// Android's own bubble setting for the app ([SmsStatus.bubbles]), in a word or two.
String bubbleSettingWords(String? system) => switch (system) {
      'all' => 'All conversations',
      'selected' => 'Chosen conversations',
      'none' => 'Off',
      _ => '',
    };

/// What Android's bubble setting means for Uplink's bubbles, under its row.
String bubbleSettingHint(String? system, {required bool on}) {
  if (!on) return 'Uplink\'s bubbles are switched off above. This is Android\'s page for them, where it decides which conversations may bubble.';
  return switch (system) {
    'all' => 'Every conversation can bubble. Tap to change it on Android\'s page.',
    'none' => 'Android has bubbles off for Uplink, so none show. Tap to turn them on.',
    _ => 'Only the conversations you choose bubble: press a notification\'s bubble button. Tap to let every one bubble.',
  };
}

/// Settings › Notifications › While the app is closed (GMFB-28; lib/app/keep_running.dart): the switch that keeps the app
/// connected after its screen is closed, so a friend's call rings, and beside it, once it is on, whether Android lets
/// the app run while the phone sleeps ([battery]; null where that can't be told), with a press that asks.
PaneSection reachSection(AppState app, {required bool? battery, required void Function() askBattery}) {
  final on = KeepRunning.wanted(app);
  final reach = core.settingsReach(on, battery);
  return PaneSection(
    title: 'While the app is closed',
    children: [
      SettingRow(
        key: const ValueKey('stay-reachable'),
        icon: _icon(LucideMore.phoneCall),
        label: KeepRunning.reachLabel,
        hint: const Text(KeepRunning.reachHint),
        control: GlacierSwitch(
          checked: on,
          ariaLabel: KeepRunning.reachLabel,
          onCheckedChange: (v) {
            app.setFlag(KeepRunning.key, v);
            // Asked at once where Android would hold the app back: without its leave a call can't ring on a sleeping phone.
            if (core.settingsReach(v, battery).ask) askBattery();
          },
        ),
      ),
      if (reach.allowed case final allowed?)
        SettingRow(
          key: const ValueKey('stay-reachable-sleep'),
          icon: _icon(Lucide.sunMoon),
          label: KeepRunning.sleepLabel,
          hint: Text(allowed ? KeepRunning.sleepAllowedHint : KeepRunning.sleepHint),
          value: Text(allowed ? 'Allowed' : 'Not allowed'),
          onPress: reach.ask ? askBattery : null,
        ),
    ],
  );
}

SettingRow _previewSwitch(AppState app) => SettingRow(
  label: 'Message previews',
  hint: app.flag('notif_preview') ? null : const Tr('The sender’s name stays visible.'),
  control: GlacierSwitch(checked: app.flag('notif_preview'), onCheckedChange: (v) => app.setFlag('notif_preview', v), ariaLabel: 'Message previews'),
);

List<SettingRow> _activitySwitches(AppState app) => [
  SettingRow(
    label: 'Mentions in spaces',
    control: GlacierSwitch(checked: app.flag('notif_mentions'), onCheckedChange: (v) => app.setFlag('notif_mentions', v), ariaLabel: 'Mentions in spaces'),
  ),
  SettingRow(
    label: 'Joins in circles',
    control: GlacierSwitch(checked: app.flag('notif_joins'), onCheckedChange: (v) => app.setFlag('notif_joins', v), ariaLabel: 'Joins in circles'),
  ),
];

List<Widget> _sounds(BuildContext context, SettingsModel m, OpenSettingsSection openSection) {
  final s = Sounds.instance;
  final t = context.tokens;
  final quiet = pluginPages().where((p) => p.id == 'plugin-quiet' && settingsHere(p, m)).firstOrNull;
  return [
    if (Sms.remote) ...[
      _NotificationSample(showMessage: m.app.flag('notif_preview')),
      PaneSection(title: 'Notifications', children: [
        _previewSwitch(m.app),
        ..._activitySwitches(m.app),
        SettingRow(
          label: 'In-app notifications',
          control: GlacierSwitch(checked: m.app.flag('notif_island'), onCheckedChange: (v) => m.app.setFlag('notif_island', v), ariaLabel: 'In-app notifications'.t),
        ),
      ]),
    ],
    PaneSection(title: 'Sounds', children: [
      SettingRow(
        label: 'In-app sounds',
        control: GlacierSwitch(checked: s.on, onCheckedChange: s.setOn, ariaLabel: 'In-app sounds'),
      ),
      if (s.on) SettingRow(
        label: 'Stereo motion',
        hint: const Tr('Bounce alternates speakers. Orbit pans smoothly between them.'),
        layout: SettingRowLayout.adaptive,
        control: GlacierSegmentedControl(
          key: const ValueKey('sound-motion'),
          fullWidth: true,
          size: GlacierSegmentedSize.sm,
          ariaLabel: 'Stereo motion'.t,
          value: s.motion.name,
          onValueChange: (value) => s.setMotion(SoundMotion.values.byName(value)),
          options: const [
            GlacierSegmentedOption(value: 'center', label: Tr('Center')),
            GlacierSegmentedOption(value: 'bounce', label: Tr('Bounce')),
            GlacierSegmentedOption(value: 'orbit', label: Tr('Orbit')),
          ],
        ),
      ),
      if (s.on) SettingRow(
        label: 'Other sounds',
        hint: const Tr('Other sounds are relative to new messages and ringing.'),
        layout: SettingRowLayout.adaptive,
        control: Row(children: [
          Expanded(child: VolumeSlider(value: s.quiet / 100, max: 1, label: 'Loudness of the other sounds', onChanged: (x) => s.setQuiet((x * 100).round()))),
          SizedBox(width: t.space(3)),
          SizedBox(width: t.lenOf('3rem'), child: Text('${s.quiet}%', textAlign: TextAlign.end, style: pageText(t, 13, color: t.color('app-ink-3')))),
        ]),
      ),
      if (quiet != null)
        SettingRow(
          label: 'Quiet hours', icon: _icon(Lucide.clock),
          value: Text(quiet.summary?.call(m) ?? ''),
          onPress: () => openSection(context, m, quiet.id),
        ),
    ]),
    Unfold(from: Alignment.topCenter, child: s.on ? SoundPreviews(motion: s.motion) : null),
  ];
}

core.SettingsNotifications _alerts(SmsStatus? s) => core.settingsNotifications(
  store: StoreBuild.on, remote: Sms.remote, android: PlatformInfo.isAndroid, permission: s?.notifications,
);

List<Widget> _notifications(BuildContext context, SettingsModel m, OpenSettingsSection openSection) {
  final app = m.app;
  final s = m.status;
  final alerts = _alerts(s);
  return [
    if (alerts.openSettings)
      PaneSection(children: [
        SettingRow(
          icon: _icon(Lucide.bell),
          label: 'Open Android settings',
          hint: const Tr('Off in Android'),
          onPress: () => Sms.instance.notificationSettings(),
        ),
      ])
    else
      _NotificationSample(showMessage: app.flag('notif_preview')),
    PaneSection(
      title: 'Notifications',
      children: [
        _previewSwitch(app),
        SettingRow(
          label: 'Copy code button',
          control: GlacierSwitch(checked: app.flag('notif_code'), onCheckedChange: (v) => app.setFlag('notif_code', v), ariaLabel: 'Copy code button'),
        ),
        ..._activitySwitches(app),
        if (!StoreBuild.on)
          SettingRow(
            label: 'Android alerts', icon: _icon(Lucide.smartphone),
            value: s == null ? null : Text((s.notifications ? 'Allowed' : 'Off').t),
            onPress: () => openSection(context, m, 'android-alerts'),
          ),
      ],
    ),
    if (alerts.showReach) reachSection(app, battery: s!.battery, askBattery: () => Sms.instance.askBattery()),
    if (m.status?.beside ?? false)
      PaneSection(
        title: 'Beside Google Messages',
        footer: const Tr('Keep Google Messages\' notifications allowed (set them to Silent): Uplink reads them to see RCS chats. Turned off completely, Uplink sees nothing new.'),
        children: [
          SettingRow(
            icon: _icon(Lucide.bell),
            label: 'Uplink\'s notifications in place of Google Messages\'',
            hint: const Tr('Each Google Messages notification is hidden as it comes and Uplink shows its own. Replying from it goes through Google Messages, as RCS where the chat is RCS.'),
            control: GlacierSwitch(checked: app.flag('gm_proxy', fallback: true), onCheckedChange: (v) => app.setFlag('gm_proxy', v), ariaLabel: 'Uplink\'s notifications in place of Google Messages\''),
          ),
          SettingRow(
            icon: _icon(LucideMore.vibrate),
            label: 'Make Google Messages\' silent',
            hint: const Tr('Which of its notifications still make a sound, as of their last message, each with the way to silence it: its Incoming messages, and any conversation with a sound of its own.'),
            onPress: () => push(context, (_) => const RcsSetupScreen()),
          ),
        ],
      ),
  ];
}

class _NotificationSample extends StatelessWidget {
  const _NotificationSample({required this.showMessage});
  final bool showMessage;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final sounds = Sounds.instance;
    return Semantics(
      liveRegion: true,
      label: 'Message previews'.t,
      child: Container(
        key: const ValueKey('settings-notification-preview'),
        padding: EdgeInsets.all(t.space(4)),
        decoration: BoxDecoration(
          color: t.color('app-paper-2'),
          borderRadius: BorderRadius.circular(t.radius('lg')),
          border: Border.all(color: t.color('app-rule')),
        ),
        child: Row(children: [
          ProfileFace(name: 'Maya', size: 38, ground: t.color('app-paper-3')),
          SizedBox(width: t.space(3)),
          Expanded(child: NoticeWords(title: 'Maya Chen', body: showMessage ? 'The desktop version is ready.'.t : 'New message'.t)),
          if (sounds.on && sounds.enabled(UiSound.messageIn))
            ValueListenableBuilder(
              valueListenable: sounds.previewing,
              builder: (context, playing, _) => IconTap(
                key: const ValueKey('notification-sample-play'),
                label: '${'Preview'.t} ${'New message'.t}',
                icon: playing == UiSound.messageIn ? Lucide.square : Lucide.volume2,
                onPressed: () => sounds.preview(UiSound.messageIn),
                filled: true,
              ),
            ),
        ]),
      ),
    );
  }
}

List<Widget> _androidAlerts(BuildContext context, SettingsModel m) {
  final app = m.app;
  final s = m.status;
  final alerts = _alerts(s);
  return [
    PaneSection(title: 'Android', children: [
      SettingRow(
        icon: _icon(Lucide.bell),
        label: 'Notifications',
        hint: alerts.request ? const Tr('Android isn\'t letting this app notify you. Tap to allow it.') : null,
        value: s == null && m.waiting('status') ? const BonedText('Allowed', label: null) : Text(s == null ? '' : (s.notifications ? 'Allowed' : 'Off')),
        onPress: !alerts.request
            ? null
            : () async {
                await Sms.instance.requestPermissions();
                m.refresh();
              },
      ),
      SettingRow(
        icon: _icon(LucideMore.vibrate),
        label: 'Sound and vibration',
        hint: const Tr('Android\'s own page for this app: the sound, vibration, the lock screen and Do Not Disturb.'),
        onPress: () => Sms.instance.notificationSettings(),
      ),
    ]),
    // Android 11 and later, where system notifications may bubble.
    if (s?.bubbles != null)
      PaneSection(
        title: 'Bubbles',
        footer: const Tr('A conversation\'s notification has a bubble button: press it to keep that conversation on the side of the screen. Drag a bubble to the X to put it away.'),
        children: [
          SettingRow(
            icon: _icon(LucideMore.messageCircle),
            label: 'Conversation bubbles',
            hint: const Tr('A conversation can sit on the side of the screen as a bubble and open over whatever you\'re doing.'),
            control: GlacierSwitch(checked: app.flag(bubblesKey), onCheckedChange: (v) => app.setFlag(bubblesKey, v), ariaLabel: 'Conversation bubbles'),
          ),
          SettingRow(
            icon: _icon(Lucide.settings),
            label: 'Android\'s bubble setting',
            hint: Text(bubbleSettingHint(s!.bubbles, on: app.flag(bubblesKey))),
            value: Text(bubbleSettingWords(s.bubbles)),
            // Asked again as the app comes back from Android's page (SettingsScreen.didChangeAppLifecycleState).
            onPress: () => Sms.instance.bubbleSettings(),
          ),
        ],
      ),
  ];
}
