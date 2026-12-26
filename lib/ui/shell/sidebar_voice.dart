import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../calls/voice_screen.dart' show showPerson;
import '../common/common.dart' show MenuTarget, showChoices, Choice, copyChoice;
import '../../kit/graphite.dart';
import '../../art/app_icon.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../voice/spotify.dart' show SpotifyMusic;
import '../../voice/voice.dart';
import '../calls/call_layouts.dart' show VoiceLevelBuilder;
import '../motion/motion.dart';
import '../look/ripple_avatar.dart';
import '../spaces/sidebar_space.dart';
import '../space_designs/space_design.dart' show callLevels;
import '../common/text_scale.dart' show ScaledBy;

/// The same participant row under a Circle space and a Discord voice channel.
/// The caller supplies a picture from the appropriate account or room.
class SidebarVoicePerson {
  const SidebarVoicePerson({required this.id, required this.levelId, required this.name, required this.picture, this.onProfile, this.muted = false, this.deafened = false, this.screen = false, this.camera = false, this.speaking = false});
  final String id, levelId, name;
  final Widget picture;
  final VoidCallback? onProfile;
  final bool muted, deafened, screen, camera, speaking;
}

class SidebarVoicePeople extends StatelessWidget {
  const SidebarVoicePeople({super.key, required this.prefix, required this.people, required this.total, this.session, this.listening, this.extra});

  /// The participant list opens one channel. Keep its highlight under the
  /// channel name, leaving room for the speaking rings around each avatar.
  static Widget surface(Tokens t, PressState state, Widget people) => Stack(
    fit: StackFit.passthrough,
    children: [
      PositionedDirectional(
        start: SidebarSpaceRow.nameInset(t) - 10,
        end: t.graphite ? 11 : t.space(2),
        top: 1,
        bottom: t.space(1) + 1,
        child: DecoratedBox(decoration: BoxDecoration(
          color: state.pressed || state.focused ? t.color('glacier-hover') : null,
          borderRadius: BorderRadius.circular(t.radius('md')),
        )),
      ),
      people,
    ],
  );

  static const most = 12;
  static double faceOf(Tokens t) => (t.graphite ? t.lenOf('1.4375rem') : 32.0) * sidebarSpaceScale;
  final String prefix;
  final List<SidebarVoicePerson> people;
  final int total;
  final VoiceSession? session;
  final int? listening;

  /// The music played to the call, given how loud that is and no one else's level: drawn again as it changes.
  final Widget Function(Map<String, double> levels)? extra;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final indent = SidebarSpaceRow.nameInset(t);
    final padding = t.graphite ? EdgeInsetsDirectional.fromSTEB(indent, 5, 21, 5) : EdgeInsetsDirectional.fromSTEB(indent, 6, t.space(4), 6);
    final names = ScaledBy(MediaQuery.textScalerOf(context), sidebarSpaceScale);
    final quiet = t.color('app-ink-3');
    final rest = total - people.length;
    Widget icon(String key, String label, LucideIcon symbol) => Padding(
      padding: EdgeInsetsDirectional.only(start: t.space(1)),
      child: Semantics(label: label, child: AppIcon(symbol, key: ValueKey(key), size: 14, color: quiet, wash: false)),
    );

    // Each row follows its own voice: a reading of the call's levels, several a second, draws only the rows it changes.
    final levels = session == null ? null : callLevels(session!);
    Widget heard(String id, double absent, Widget Function(double level) row) =>
        levels == null ? row(absent) : VoiceLevelBuilder(levels: levels, id: id, absent: absent, builder: (_, level) => row(level));

    Widget person(SidebarVoicePerson p) {
      final key = '$prefix-${p.id}';
      final call = session;
      return MenuTarget(
        key: ValueKey(key),
        focusable: true,
        open: () => showChoices(context, title: p.name, choices: [
          if (call != null && (p.levelId == 'me' || call.members.containsKey(p.levelId)))
            Choice('Participant controls', Lucide.mic, () => showPerson(context, call, p.levelId, p.name)),
          if (p.onProfile != null) Choice('View profile', Lucide.userRound, p.onProfile!),
          copyChoice('Copy name', p.name),
        ]),
        child: Padding(
        padding: padding,
        child: heard(p.levelId, p.speaking ? 1.0 : 0.0, (loud) {
          final level = p.muted || p.deafened ? 0.0 : loud;
          final talking = level > RippleAvatar.talking;
          return Row(children: [
            RippleAvatar(name: p.name, size: faceOf(t), level: level, isolate: true, child: p.picture),
            SizedBox(width: t.space(2) + 3),
            Expanded(child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, textScaler: names,
              style: pageText(t, t.graphite ? t.lenOf('0.8125rem') : t.fontSize('md'), weight: talking ? 'medium' : 'regular', color: t.color(talking ? 'app-ink' : 'app-ink-2')))),
            if (p.deafened) icon('$key-deaf', 'Deafened'.t, LucideMore.headphoneOff)
            else if (p.muted) icon('$key-muted', 'Muted'.t, LucideMore.micOff)
            // Its room is kept: a long name is not cut shorter each time its person speaks.
            else if (t.graphite) talking ? icon('$key-mic', 'Speaking'.t, Lucide.audioLines) : SizedBox(width: t.space(1) + 14),
            if (p.screen) icon('$key-screen', 'Sharing a screen'.t, LucideMore.screenShare)
            else if (p.camera) icon('$key-camera', 'Camera on'.t, Lucide.video),
          ]);
        }),
      ));
    }

    // Someone who joins opens a row of their own, and one who leaves closes theirs up.
    return Comings(children: [
      if (listening != null)
        Padding(
          key: ValueKey('$prefix-stage'),
          padding: padding,
          child: Row(children: [
            AppIcon(Lucide.megaphone, size: 14, color: quiet, wash: false),
            SizedBox(width: t.space(1)),
            Expanded(child: Text('Stage · $listening listening', maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: quiet))),
          ]),
        ),
      for (final p in people) person(p),
      if (extra != null) Padding(key: ValueKey('$prefix-music'), padding: padding, child: heard(SpotifyMusic.levelId, 0, (level) => extra!({SpotifyMusic.levelId: level}))),
      if (rest > 0) Padding(padding: padding, child: Text('and $rest more', style: pageText(t, t.fontSize('xs'), color: quiet))),
      SizedBox(height: t.space(1)),
    ]);
  }
}
