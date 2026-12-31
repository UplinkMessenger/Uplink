/// What each step of setting up a new computer holds (lib/ui/account/desk_setup.dart): the app's own choices, laid out for a
/// page that shows all of them at once.
library;

import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:glacier/glacier.dart';

import '../../app_state.dart';
import '../../appearance/appearance.dart';
import '../../art/app_icon.dart';
import '../../gm/connection.dart';
import '../../inbox/inbox.dart';
import '../../kit/graphite.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../me/me.dart' show Network;
import '../../me/me.dart' as me show networks;
import '../../platform_info.dart';
import '../../sms.dart';
import '../../app/sounds.dart';
import '../../inbox/connection_check.dart';
import '../common/common.dart' show GhostSpinner;
import '../inbox/google_messages_mark.dart';
import '../inbox/connection_status.dart' show LinkMark, linkSignedOut, linkWords;
import '../people/me.dart' show NetworkMark;
import '../motion/motion.dart';
import 'security_page.dart' show securitySummary, securitySwitches;
import '../look/theme_picker.dart' show WindowPreview;

// --- a grid ----------------------------------------------------------------------------------------------------------

/// [tiles] in [most] equal columns, fewer where a column would be narrower than [least].
class _Grid extends StatelessWidget {
  const _Grid({required this.most, required this.least, required this.gap, required this.tiles, this.down});
  final int most;
  final double least, gap;
  final double? down;
  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final wants = MediaQuery.textScalerOf(context).scale(least);
        final across = ((box.maxWidth + gap) / (wants + gap)).floor().clamp(1, most);
        final width = (box.maxWidth - gap * (across - 1)) / across;
        return Wrap(spacing: gap, runSpacing: down ?? gap, children: [for (final tile in tiles) SizedBox(width: width, child: tile)]);
      });
}

// --- language --------------------------------------------------------------------------------------------------------

/// Every language the app has, each named in itself (Settings › Language), the one drawn now filled.
class SetupLanguages extends StatelessWidget {
  const SetupLanguages({super.key, required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final radius = lookCorner(t, '0.75rem', most: 1);
    return TravelScope(
      child: _Grid(most: 4, least: 126, gap: 5, tiles: [
        for (final MapEntry(key: code, value: name) in Words.languages.entries)
          Builder(builder: (context) {
            final on = Words.instance.language == code;
            return RepaintBoundary(
              child: Semantics(
                selected: on,
                child: GlacierPressable(
                  key: ValueKey('setup-language-$code'),
                  semanticLabel: name,
                  onPressed: () => app.set(Words.key, code),
                  builder: (context, state) => GlacierFocusRing(
                    visible: state.focused,
                    radius: radius,
                    child: TravelMark(
                      on: on,
                      color: t.color('app-accent'),
                      radius: radius,
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 44),
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                        alignment: AlignmentDirectional.centerStart,
                        child: ExcludeSemantics(
                          child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.lenOf('0.90625rem'), weight: on ? 'semibold' : 'medium', color: t.color(on ? 'app-on-accent' : 'app-ink-2'))),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
      ]),
    );
  }
}

// --- the other apps --------------------------------------------------------------------------------------------------

/// An app whose chats can come in: a network's id and its name ([InboxNetwork]), or a phone's own texts.
typedef SetupApp = ({String id, String name});

/// The apps asked about, the most used first. The rest are in the Marketplace.
const setupApps = <SetupApp>[
  (id: 'discord', name: 'Discord'),
  (id: 'slack', name: 'Slack'),
  (id: 'telegram', name: 'Telegram'),
  (id: 'whatsapp', name: 'WhatsApp'),
  (id: 'signal', name: 'Signal'),
  (id: 'messenger', name: 'Messenger'),
  (id: 'instagram', name: 'Instagram'),
  (id: 'twitter', name: 'X'),
  (id: androidTexts, name: ''),
];

/// What [app] is called: a network by its own name, a phone's texts in the app's words.
String setupAppName(SetupApp app) => app.id == androidTexts ? 'Android texts'.t : app.name;

/// The one that is no network: the texts of an Android phone, linked in Settings.
const androidTexts = 'texts';

/// Whether [id]'s chats are here: it is signed in to, or a phone's texts come through, whichever way it was linked
/// ([Sms.texts]).
bool setupConnected(String id) => id == GoogleMessagesConnection.id
    ? GoogleMessagesConnection.desktop?.paired == true
    : setupSelection([id], const []).active.isNotEmpty;

core.SetupSelection setupSelection(List<String> apps, List<String> picked) => core.accountSetupApps((
  apps: apps, picked: picked, ready: [for (final n in Inbox.instance.ready) n.id], phone: Sms.texts,
));

/// [apps] as tiles. One signed in to says how its connection stands (lib/inbox/connection_check.dart), as Settings ›
/// Connections does; the rest say [status], where there is anything to say.
class SetupApps extends StatelessWidget {
  const SetupApps({super.key, this.apps = setupApps, this.picked = const {}, required this.busy, this.status, required this.onPressed});
  final List<SetupApp> apps;
  final Set<String> picked, busy;
  final String? Function(String id)? status;
  final ValueChanged<String> onPressed;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: ConnectionCheck.instance,
        builder: (context, _) => _Grid(most: 3, least: 150, gap: 10, tiles: [
          for (final app in apps)
            _AppTile(
              key: ValueKey('setup-app-${app.id}'),
              app: app,
              connected: setupConnected(app.id),
              status: status?.call(app.id),
              picked: picked.contains(app.id),
              busy: busy.contains(app.id),
              onPressed: () => onPressed(app.id),
            ),
        ]),
      );
}

class _AppTile extends StatelessWidget {
  const _AppTile({super.key, required this.app, required this.connected, required this.status, required this.picked, required this.busy, required this.onPressed});
  final SetupApp app;
  final String? status;
  final bool connected, picked, busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final on = connected || picked;
    final radius = lookCorner(t, '1rem', most: 1);
    final ink = t.color('app-ink');
    final name = setupAppName(app);
    // The network whose connection can be told of: signed in to, or signed out of by its service.
    final net = busy ? null : Inbox.instance.named(app.id);
    final link = net == null ? LinkState.none : ConnectionCheck.instance.stateOf(net);
    final out = net != null && !connected && linkSignedOut(net);
    final google = app.id == GoogleMessagesConnection.id;
    final said = switch (app.id) {
      GoogleMessagesConnection.id when connected && GoogleMessagesConnection.desktop?.connected == false => 'Paired'.t,
      _ when out => 'Signed out'.t,
      _ when link != LinkState.none => linkWords(link),
      _ when connected => 'Connected'.t,
      _ => status,
    };
    final style = pageText(t, t.lenOf('0.78125rem'), color: t.color('app-ink-2'));
    final list = me.networks;
    final index = core.accountSetupIndex([for (final n in list) n.id], app.id);
    final network = index != null ? list[index] : Network(app.id, name, 'blue', name.characters.first, signIn: false);
    return Semantics(
      // A tile that is picked is a choice made; one that is connected only says so.
      selected: picked,
      child: GlacierPressable(
        semanticLabel: [name, ?said].join(', '),
        onPressed: busy || (connected && !google) ? null : onPressed,
        builder: (context, state) => GlacierFocusRing(
          visible: state.focused,
          radius: radius,
          child: Toned(
            on ? t.selection : t.color('app-paper-2'),
            builder: (context, ground) => Container(
              height: MediaQuery.textScalerOf(context).scale(118),
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                color: ground,
                borderRadius: BorderRadius.circular(radius),
                border: Border.all(color: on ? t.unreadBlue : t.controlRule),
              ),
              child: ExcludeSemantics(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    IconTheme.merge(
                      data: IconThemeData(color: ink),
                      child: switch (app.id) {
                        androidTexts => AppIcon(Lucide.smartphone, size: 30, color: t.online, wash: false),
                        GoogleMessagesConnection.id => const GoogleMessagesMark(size: 30),
                        _ => NetworkMark(network, size: 30, tint: NetworkMark.colorOn(t, app.id, t.color('app-paper-2'))),
                      },
                    ),
                    const Spacer(),
                    _Mark(on: on, busy: busy),
                  ]),
                  // The name, and how it stands at the end of its line, or under it where there isn't room for both.
                  Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.end, spacing: 8, runSpacing: 1, children: [
                    Text(name, maxLines: said == null ? 2 : 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.lenOf('0.9375rem'), weight: 'semibold', color: ink)),
                    if (net != null && (out || link != LinkState.none))
                      DefaultTextStyle.merge(style: style, child: LinkMark(net))
                    else if (said != null)
                      Text(said, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
                  ]),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A tile's corner: a plus to add it, a turning ring while it is signed in to, a tick once it is had.
class _Mark extends StatelessWidget {
  const _Mark({required this.on, required this.busy});
  final bool on, busy;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (busy) return const SizedBox.square(dimension: 24, child: Center(child: GhostSpinner(size: 18)));
    return Container(
      width: 24,
      height: 24,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: on ? t.color('app-accent') : null,
        border: on ? null : Border.all(color: t.color('app-ink-3').withValues(alpha: .45), width: 1.5),
      ),
      child: IconChange(on ? Lucide.check : Lucide.plus, size: 14, color: t.color(on ? 'app-on-accent' : 'app-ink-3')),
    );
  }
}

// --- the look --------------------------------------------------------------------------------------------------------

/// Whether the app goes light and dark with the computer: Graphite by day and Orbit by night, until a look is chosen.
bool _withSystem(AppState app) => app.theme == 'system' && app.choice(Look.pref, '').isEmpty && CustomTheme.used(app) == null;

/// Goes light and dark with the computer, as Settings › Appearance's Use system does.
void _useSystem(AppState app) {
  CustomTheme.chooseLook(app, Look.ghost);
  app.setTheme('system');
  app.set(Look.pref, '');
}

String get _systemName => PlatformInfo.isMacOS ? 'Match my Mac'.t : 'System'.t;

/// What the look is called in the list of steps.
String setupLookName(AppState app) => CustomTheme.used(app)?.name ?? (_withSystem(app) ? _systemName : app.look.themeLabel);

/// The looks, each as a small window of the app: the computer's own light and dark first, then each of the app's.
class SetupLooks extends StatelessWidget {
  const SetupLooks({super.key, required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final direction = Directionality.of(context);
    final system = _withSystem(app);
    final chosen = system || CustomTheme.used(app) != null ? null : app.look;
    return _Grid(most: 4, least: 118, gap: 15, down: 18, tiles: [
      _LookTile(
        key: const ValueKey('setup-look-system'),
        label: _systemName,
        on: system,
        onPressed: () => _useSystem(app),
        child: Stack(fit: StackFit.expand, children: [
          CustomPaint(painter: WindowPreview.of(t, Look.orbit, direction)),
          ClipPath(clipper: _Slant(direction), child: CustomPaint(painter: WindowPreview.of(t, Look.ghost, direction, theme: 'light'))),
        ]),
      ),
      for (final look in Look.themes)
        _LookTile(
          key: ValueKey('setup-look-${look.name}'),
          label: look.themeLabel,
          on: chosen == look && (look != Look.ghost || app.theme == 'dark'),
          onPressed: () {
            CustomTheme.chooseLook(app, look);
            // Graphite is the dark half of the app's own look (ThemePicker).
            if (look == Look.ghost) app.setTheme('dark');
          },
          child: CustomPaint(painter: WindowPreview.of(t, look, direction)),
        ),
    ]);
  }
}

/// The half of a window where it is day.
class _Slant extends CustomClipper<Path> {
  const _Slant(this.direction);
  final TextDirection direction;

  @override
  Path getClip(Size size) {
    double x(double part) => (direction == TextDirection.rtl ? 1 - part : part) * size.width;
    return Path()
      ..moveTo(x(.6), 0)
      ..lineTo(x(1), 0)
      ..lineTo(x(1), size.height)
      ..lineTo(x(.4), size.height)
      ..close();
  }

  @override
  bool shouldReclip(_Slant old) => old.direction != direction;
}

class _LookTile extends StatelessWidget {
  const _LookTile({super.key, required this.label, required this.on, required this.onPressed, required this.child});
  final String label;
  final bool on;
  final VoidCallback onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = t.color('app-ink');
    return Semantics(
      selected: on,
      child: GlacierPressable(
        semanticLabel: label,
        onPressed: onPressed,
        builder: (context, state) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          GlacierFocusRing(
            visible: state.focused,
            radius: 13,
            child: AspectRatio(
              aspectRatio: 1.24,
              child: Container(
                padding: EdgeInsets.all(on ? 3 : 4),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: on ? t.color('app-accent') : ink.withValues(alpha: .17), width: on ? 2 : 1),
                ),
                child: ClipRRect(borderRadius: BorderRadius.circular(8), child: child),
              ),
            ),
          ),
          const SizedBox(height: 7),
          ExcludeSemantics(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.lenOf('0.8125rem'), weight: on ? 'semibold' : 'medium', color: on ? ink : t.color('app-ink-2'))),
          ),
        ]),
      ),
    );
  }
}

// --- security --------------------------------------------------------------------------------------------------------

/// How many of the protections are on, as Settings' Security row says it.
String setupSecurityWords() => securitySummary();

/// Settings › Security's switches (lib/ui/account/security_page.dart), without the pages behind them.
class SetupSecurity extends StatelessWidget {
  const SetupSecurity({super.key});

  @override
  Widget build(BuildContext context) => securitySwitches(context);
}

// --- notifications ---------------------------------------------------------------------------------------------------

/// How the app tells of what comes in: the switches of Settings › Notifications & sounds, the first of each.
class SetupNotifications extends StatelessWidget {
  const SetupNotifications({super.key, required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final sounds = Sounds.instance;
    Widget icon(LucideIcon icon) => AppIcon(icon, size: 18);
    SettingRow flag(String key, String label, LucideIcon mark, String hint) => SettingRow(
          key: ValueKey('setup-$key'),
          icon: icon(mark),
          label: label,
          hint: Text(hint),
          control: GlacierSwitch(checked: app.flag(key), onCheckedChange: (v) => app.setFlag(key, v), ariaLabel: label.t),
        );
    return PaneSection(children: [
      flag('notif_island', 'In-app notifications', Lucide.bell, 'At the top of the window while you use Uplink'.t),
      flag('notif_preview', 'Message previews', Lucide.messageSquare, 'When off, only who wrote is shown'.t),
      SettingRow(
        key: const ValueKey('setup-sounds'),
        icon: icon(Lucide.volume2),
        label: 'In-app sounds',
        hint: Text('Messages, calls and the rest of the app'.t),
        control: GlacierSwitch(checked: sounds.on, onCheckedChange: sounds.setOn, ariaLabel: 'In-app sounds'.t),
      ),
    ]);
  }
}
