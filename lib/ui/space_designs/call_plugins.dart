/// The plugins' places in a call: what a call's menu offers of theirs (Slots.callControls) and what they put
/// over the call's page (Slots.callBanner).
///
/// In a circle's space a plugin a circle may hold is on as the circle says (CircleManifest.pluginOn), not as this
/// device's switch.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../circles/circles.dart';
import '../../plugins/pack/call_media.dart';
import '../../plugins/plugin.dart';
import '../../plugins/soundboard.dart';
import '../inbox/spotify_panel.dart';
import '../../plugins/registry.dart';
import '../../plugins/record_call.dart';
import '../../voice/channels.dart';
import '../../voice/voice.dart';
import '../../voice/watch_together.dart';
import '../common/common.dart';

/// One thing the call itself or a plugin offers in a call's menu, as the call's page draws it.
@immutable
class SpaceExtra {
  const SpaceExtra({required this.label, required this.icon, required this.run, this.danger = false, this.hint});
  final String label;

  /// The line under it in the call's menu, where its name doesn't say it all.
  final String? hint;
  final LucideIcon icon;
  final void Function(BuildContext context) run;
  final bool danger;
}

/// What the plugins have for the call [Voice] is in and for a space's header, asked of the registry afresh each time.
abstract final class CallPlugins {
  /// The call [Voice] is in, as a plugin is shown it.
  static CallPlace? place() {
    final v = Voice.instance;
    final s = v.session;
    if (s == null) return null;
    return CallPlace(
      space: s.channel.seed,
      spaceName: s.channel.name,
      circle: s.channel.circle,
      people: [
        CallPerson(id: 'me', name: s.name.isEmpty ? 'You' : s.name, me: true, muted: s.muted || s.deafened),
        for (final m in s.members.values)
          CallPerson(id: m.id, name: v.nameOf(m.id), muted: m.muted),
      ],
    );
  }

  /// What the plugins have for a call goes by this, and the call says none of it: a plugin added or taken away,
  /// something watched together (the line over the call), and what a pack may play in it. Whether each is on is this
  /// device's choice (AppState, which [banners] has the page follow), or in a circle's space the circle's (Circles).
  static Listenable get changes => Listenable.merge([PluginRegistry.instance, WatchTogether.instance, ?CallMediaRuntime.current]);

  /// Whether plugin `id` is on in [c] as its circle says, in the shape the registry asks for.
  static bool? Function(String id) _circleOn(VoiceChannel c) => (id) => Circles.instance.pluginOnIn(c, id);

  static bool recordingEnabled(VoiceChannel channel) {
    final app = Voice.instance.app;
    const plugin = RecordCallPlugin();
    return app != null && PluginRegistry.instance.isOnIn(plugin, AppStore(app),
        inCircle: channel.circle != null, circleOn: _circleOn(channel)(plugin.id));
  }

  /// What the plugins that are on in this call have for its menu.
  static List<SpaceExtra> extras() {
    final v = Voice.instance;
    final s = v.session;
    final app = v.app;
    final place = CallPlugins.place();
    if (s == null || app == null || place == null) return const [];
    final reg = PluginRegistry.instance;
    return [
      for (final b in reg.actionsIn(Slots.callControls, place, AppStore(app), inCircle: s.channel.circle != null, circleOn: _circleOn(s.channel)))
        SpaceExtra(label: b.action.label, icon: b.action.icon, danger: b.action.danger, run: (context) => b.action.run(_CallHost(reg, b.plugin, context))),
    ];
  }

  /// What the plugins that are on in [c] put in its header (Slots.spaceHeader): in a circle's space as the circle says.
  static List<SpaceExtra> header(VoiceChannel c) {
    final v = Voice.instance;
    final app = v.app;
    if (app == null) return const [];
    final place = SpacePlace(space: c.seed, spaceName: c.name, circle: c.circle, voice: c.hasVoice, inCall: v.session?.channel.room == c.room);
    final reg = PluginRegistry.instance;
    return [
      for (final b in reg.actionsIn(Slots.spaceHeader, place, AppStore(app), inCircle: c.circle != null, circleOn: _circleOn(c)))
        SpaceExtra(label: b.action.label, icon: b.action.icon, danger: b.action.danger, run: (context) => b.action.run(_CallHost(reg, b.plugin, context))),
    ];
  }

  /// What the plugins that are on in this call put over its page.
  static List<Widget> banners(BuildContext context) {
    final v = Voice.instance;
    final s = v.session;
    final place = CallPlugins.place();
    if (s == null || place == null) return const [];
    final banners = PluginRegistry.instance.widgetsIn(Slots.callBanner, context, place, AppStore(AppState.of(context)), inCircle: s.channel.circle != null, circleOn: _circleOn(s.channel));
    final media = CallMediaRuntime.current;
    final extra = core.pageCallBanners(
      music: media?.hasMusic == true, pads: media?.hasPads == true,
      shownMusic: [for (final w in banners) w is MusicLine], shownPads: [for (final w in banners) w is SoundPlayedLine],
    );
    return [
      ...banners,
      if (extra.music) const MusicLine(),
      if (extra.pads) const SoundPlayedLine(),
    ];
  }
}

/// What a plugin's action in a call is handed: it can say, copy and show a page; a call has no conversation to open.
class _CallHost implements PluginHost {
  _CallHost(this.registry, this.plugin, this.context);
  final PluginRegistry registry;
  final GhostPlugin plugin;
  final BuildContext context;

  @override
  PluginPrefs get prefs => registry.prefsOf(plugin, AppStore(AppState.of(context)));

  @override
  void say(String words) {
    if (context.mounted) toast(context, words);
  }

  @override
  void copy(String text, {String? say}) {
    Clipboard.setData(ClipboardData(text: text));
    if (say != null) this.say(say);
  }

  @override
  void present(WidgetBuilder page) {
    if (context.mounted) push(context, page);
  }

  // The rest act on a conversation, which a call has none of: they do nothing here.
  @override
  void open(int thread) {}
  @override
  Future<void> markRead(int thread) async {}
  @override
  void move(int thread, String? section) {}
  @override
  void write(String text) {}
  @override
  Future<void> deleteThread(int thread) async {}
  @override
  Future<void> reload() async {}
}
