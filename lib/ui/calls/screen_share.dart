/// Sharing a screen in a call (GMFB-27, from the Uplink gap review: UplinkWeb shipped screen sharing in v2.0.3): the
/// button's work, the computer's choice of screen or window, the large view of someone's screen, and the line saying
/// who is sharing. And its sound (GMFB-63; lib/voice/screen_sound.dart): a switch where the screen is chosen, on a PC
/// and a Mac, and the viewer's loudness on the large view of a screen shared with it.
///
/// The screen goes out in the camera's place (packages/uplink_voice/lib/rtc.dart, RtcMedia.setScreen), so it reaches everyone already
/// connected with nothing worked out again; each member's 'me' says it is a screen ('s'), and it is drawn whole, never
/// cropped or mirrored.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaStream;
import 'package:glacier/glacier.dart';
import '../motion/motion.dart';
import '../common/slider_track.dart';

import '../common/boned.dart';
import '../../art/app_icon.dart';
import '../../desktop/platform.dart' show MacPlatform;
import '../../inbox/discord_voice.dart' show DiscordVoiceRoute, isDiscordVoice;
import '../../kit/gradient_fill.dart';
import '../../kit/settings_type.dart';
import '../../platform_info.dart';
import '../../sms.dart';
import '../../app_state.dart';
import '../../voice/channels.dart';
import '../../voice/screen_sound.dart';
import '../../voice/voice.dart';
import '../common/common.dart';
import '../chat/skeleton.dart' show SkeletonPicture;
import 'tile_grid.dart' show VideoShapes;
import 'voice_screen.dart' show StreamView;
import '../shell/whole_window.dart';
import '../../l10n/words.dart';

/// Opening Discord is also available on devices without Uplink screen capture.
bool canOfferScreenShare(VoiceSession s) {
  final route = s.route;
  return core.controlsOffer(s.canShareScreen, route is DiscordVoiceRoute ? route.stage : null);
}

/// What the button says: "Share screen", or "Stop sharing" while this device shares.
String screenShareLabel(VoiceSession s) => s.screen ? 'Stop sharing' : 'Share screen';

/// Discord runs the broadcast and asks for a source and audio. Opening a
/// channel alone must never stop the current call or start local capture.
Choice discordGoLiveChoice(BuildContext context, String guild, String channel, {
  Future<bool> Function(String, String) open = MacPlatform.openDiscordChannel,
}) {
  final toasts = GlacierToast.of(context);
  return Choice('Open Discord for Go Live', Lucide.externalLink, () async {
    if (!await open(guild, channel)) {
      toasts.toast(message: const Tr('Couldn’t open Discord. Open the voice channel in Discord to go live.'));
    }
  }, hint: PlatformInfo.isLinux ? 'Camera and screen' : 'Camera, screen and audio');
}

/// Choose before enumerating screens. Discord handles its own permissions,
/// and a person who selects it need not give Uplink screen recording access.
Future<bool> _shareInUplink(BuildContext context, DiscordVoiceRoute route, VoiceSession session) async {
  var local = false;
  await showChoices(
    context,
    title: PlatformInfo.isLinux
        ? 'Join this channel in Discord, turn on your camera and select Share Your Screen. Discord on Linux doesn’t share system audio.'
        : 'Join this channel in Discord, turn on your camera, then choose Share Your Screen with audio and select Go Live.',
    choices: [
      discordGoLiveChoice(context, route.guild, route.channelId),
      if (!session.videoLocked && session.canShareScreen)
        Choice('Share as camera in Uplink', LucideMore.screenShare, () => local = true, hint: 'Replaces camera · microphone audio only'),
      Choice('Cancel', Lucide.x, () {}),
    ],
  );
  return local;
}

// Video sharing remains available if the audio API is missing or fails.
Future<bool> _canShareSound(ScreenSoundMedia media) async {
  try {
    return await media.screenSoundSupported();
  } catch (_) {
    return false;
  }
}

/// The button's work: stops sharing, or starts. A computer asks which screen or window first; a phone's system asks
/// itself. Says so where it did not start.
Future<void> toggleScreenShare(BuildContext context, VoiceSession s) async {
  if (s.screen) {
    await s.setScreen(false);
    return;
  }
  // The button may live in a menu that disappears before the choice returns.
  final navigator = Navigator.of(context, rootNavigator: true);
  final toasts = GlacierToast.of(context);
  final app = AppState.maybeOf(context);
  final route = s.route;
  if (route is DiscordVoiceRoute && !route.stage) {
    if (!await _shareInUplink(context, route, s) || !navigator.mounted || !s.joined || s.videoLocked || s.screen) return;
  }
  if (!s.canShareScreen) {
    toasts.toast(message: const Tr('This device can\'t share its screen'));
    return;
  }
  if (s.videoLocked) {
    toasts.toast(message: Tr(isDiscordVoice(s.channel) ? 'Video is unavailable in this Discord channel.' : 'Your role in this space can\'t share video'));
    return;
  }
  String? source;
  var sound = false;
  if (Sms.computer) {
    final media = s.media;
    if (media is! ScreenMedia) return;
    // The computer's sound with it, where this one can take it: asked for with the screen, and kept as it was last.
    final can = !isDiscordVoice(s.channel) && media is ScreenSoundMedia ? _canShareSound(media as ScreenSoundMedia) : Future.value(false);
    final wanted = ValueNotifier(app?.choice(shareSoundKey, '1') != '0');
    source = await pickScreen(navigator.context, (media as ScreenMedia).screenSources, sound: wanted, canSound: can, discord: isDiscordVoice(s.channel));
    // Both the picker and the audio check can outlive the call or its
    // permissions. Never start capture for a session that has ended.
    bool canStart() => navigator.mounted && s.joined && !s.videoLocked && !s.screen;
    if (source == null || !canStart()) return;
    sound = wanted.value && await can;
    if (!canStart()) return;
    if (route is! DiscordVoiceRoute) app?.keep(shareSoundKey, wanted.value ? '1' : '0');
  }
  final started = await s.setScreen(true, source: source, sound: sound);
  if (!started) {
    toasts.toast(message: const Tr('Your screen wasn\'t shared'));
  } else if (sound && !s.screenSound) {
    toasts.toast(message: Text(shareSoundFailedWords(mac: PlatformInfo.isMacOS)));
  }
}

/// Where the choice of sharing the computer's sound with its screen is kept: '0' for not, anything else for yes.
const shareSoundKey = 'share_sound';

/// The switch over the screens and windows, and what it says under it on a PC and on a Mac.
const shareSoundLabel = 'Share sound too';
String shareSoundHint({required bool mac}) => mac
    ? 'What your Mac plays goes with your screen, apart from this call. Your Mac asks once whether Uplink may record system audio.'
    : 'A window\'s own sound goes with it; with a whole screen, everything your PC plays apart from this call.';

/// Said where the screen is shared and its sound could not be taken.
String shareSoundFailedWords({required bool mac}) => mac
    ? 'Your screen is shared without its sound. To send sound, allow Uplink under System Settings › Privacy & Security › Screen & System Audio Recording, then share again.'
    : 'Your screen is shared without its sound: this PC didn\'t give any to send.';

/// Asks which screen or window to share, from [sources]: each with a picture of it. The chosen one's id; null if
/// none was chosen.
///
/// The sheet opens at once and looks for the screens itself. It used to ask [sources] first and open afterwards, and
/// by then the menu the press came from (the call page closes its menu as it runs a row) had gone, its context with
/// it, so
/// nothing opened and nothing was said. [mac] is for the tests: the words for an empty list on a Mac.
///
/// [sound] is whether the computer's sound is to go with it, switched in the sheet where [canSound] says this device
/// can send it; with neither, there is no switch.
Future<String?> pickScreen(BuildContext context, Future<List<ScreenSource>> Function() sources, {bool? mac, ValueNotifier<bool>? sound, Future<bool>? canSound, bool discord = false}) async {
  String? chosen;
  await showChoices(
    context,
    title: discord ? 'Share your screen as your Discord camera'.t : 'Share your screen'.t,
    header: ScreenChoices(sources: sources, mac: mac, sound: sound, canSound: canSound, onPick: (id) => chosen = id),
    choices: [Choice('Cancel', Lucide.x, () {})],
  );
  return chosen;
}

/// The inside of [pickScreen]'s sheet: looks for the screens and windows, says so while it does, shows them, and
/// keeps looking while it is open. Never blank: with nothing found it says why and what to do, with Try again.
class ScreenChoices extends StatefulWidget {
  const ScreenChoices({super.key, required this.sources, required this.onPick, this.mac, this.sound, this.canSound});
  final Future<List<ScreenSource>> Function() sources;

  /// Whether the computer's sound goes with the screen, switched here; shown once [canSound] has said this device can
  /// send it. Null: no switch.
  final ValueNotifier<bool>? sound;
  final Future<bool>? canSound;

  /// Told the chosen one's id; the sheet is closed here.
  final void Function(String id) onPick;

  /// Whether the words for an empty list are a Mac's (its Screen Recording permission). Null: as this device is.
  final bool? mac;

  /// How many times an empty answer is asked again before saying nothing was found, and how long between: the
  /// system's list can come a moment after it is first asked for (flutter_webrtc reports screens as it finds them).
  static final tries = core.filmLimits().tries;
  static final soon = Duration(milliseconds: core.filmLimits().soon);

  /// How often the list is asked for again while the sheet is open: a window opened since, a picture that was not
  /// ready the first time, the permission just given.
  static final again = Duration(milliseconds: core.filmLimits().again);

  @override
  State<ScreenChoices> createState() => _ScreenChoicesState();
}

class _ScreenChoicesState extends State<ScreenChoices> {
  /// What was found; null while still looking the first time (or after Try again).
  List<ScreenSource>? _found;
  int _asked = 0;
  Timer? _next;
  bool _asking = false;

  /// Whether the sound can go with the screen; null until the device has said, its switch keeping its place meanwhile.
  late bool? _canSound = widget.canSound == null ? false : null;

  @override
  void initState() {
    super.initState();
    ScreenList.changed.addListener(_changed);
    unawaited(_look());
    unawaited(widget.canSound?.then((can) {
      if (mounted) setState(() => _canSound = can);
    }).catchError((_) {
      if (mounted) setState(() => _canSound = false);
    }));
  }

  @override
  void dispose() {
    ScreenList.changed.removeListener(_changed);
    _next?.cancel();
    super.dispose();
  }

  /// A picture, a window or a screen came or went (GMFB-103): drawn now from what is held, not at the next asking.
  void _changed() {
    final held = ScreenList.held?.call();
    if (!mounted || held == null || held.isEmpty) return;
    setState(() => _found = held);
  }

  Future<void> _look() async {
    if (_asking) return;
    _asking = true;
    _next?.cancel();
    List<ScreenSource> list;
    try {
      list = await widget.sources();
    } catch (e) {
      debugPrint('screen share: the screens could not be listed: $e');
      list = const [];
    }
    _asking = false;
    if (!mounted) return;
    final next = core.filmSources(previous: _asked, nonempty: list.isNotEmpty, held: _found?.isNotEmpty ?? false);
    _asked = next.asked;
    if (next.update) setState(() => _found = list);
    _next = Timer(Duration(milliseconds: next.wait), () => unawaited(_look()));
  }

  void _retry() {
    setState(() {
      _found = null;
      _asked = 0;
    });
    unawaited(_look());
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final found = _found;
    Widget words(String s) => Padding(
          padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(2)),
          child: Text(s, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.4)),
        );
    if (found != null && found.isEmpty) {
      final mac = widget.mac ?? PlatformInfo.isMacOS;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        words(mac
            ? 'No screens or windows were found. Your Mac has to allow it: open System Settings › Privacy & Security › Screen & System Audio Recording and turn on Uplink. If macOS asks, quit and reopen Uplink, then try again.'
            : 'No screens or windows were found. Try again; if there is still nothing, close Uplink, open it again and share from there.'),
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(t.space(4), 0, t.space(4), t.space(2)),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: GlacierPressable(
              onPressed: _retry,
              semanticLabel: 'Try again',
              builder: (context, state) => Container(
                padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
                decoration: BoxDecoration(color: t.color(state.pressed ? 'app-paper-3' : 'app-paper'), borderRadius: BorderRadius.circular(999), border: Border.all(color: t.color('app-rule'))),
                child: Text('Try again', style: pageText(t, t.fontSize('sm'), weight: 'bold', color: t.color('app-ink'))),
              ),
            ),
          ),
        ),
      ]);
    }
    final picker = ScreenPicker(
      sources: found ?? [for (var i = 0; i < 4; i++) ScreenSource(id: 'bone-$i', name: boneWords(16, i), window: i > 0)],
      onPick: (id) {
        widget.onPick(id);
        // The sheet's own navigator, from the sheet's own context: the one that asked may be gone.
        Navigator.of(context).pop();
      },
    );
    final sound = widget.sound;
    final list = bonedWhile(found == null, picker, label: 'Loading…');
    if (sound == null || _canSound == false) return list;
    final mac = widget.mac ?? PlatformInfo.isMacOS;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Padding(
        padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(1), t.space(4), t.space(1)),
        child: ValueListenableBuilder<bool>(
          valueListenable: sound,
          builder: (context, on, _) => Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(shareSoundLabel, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink'))),
                SizedBox(height: t.space(1) / 2),
                Text(shareSoundHint(mac: mac), style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'), height: 1.35)),
              ]),
            ),
            SizedBox(width: t.space(3)),
            GlacierSwitch(key: const ValueKey('share-sound'), checked: on, disabled: _canSound == null, ariaLabel: shareSoundLabel, onCheckedChange: (v) => sound.value = v),
          ]),
        ),
      ),
      list,
    ]);
  }
}

/// The screens, then the windows, two across, each a picture and its name.
class ScreenPicker extends StatelessWidget {
  const ScreenPicker({super.key, required this.sources, required this.onPick});
  final List<ScreenSource> sources;
  final void Function(String id) onPick;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final screens = [for (final s in sources) if (!s.window) s];
    final windows = [for (final s in sources) if (s.window) s];
    Widget heading(String words) => Padding(
          padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(1)),
          child: Text(words, style: pageText(t, t.fontSize('xs'), weight: 'bold', color: t.color('app-ink-3'))),
        );
    Widget grid(List<ScreenSource> list) => Padding(
          padding: EdgeInsets.symmetric(horizontal: t.space(3)),
          child: LayoutBuilder(builder: (context, box) {
            final w = (box.maxWidth - t.space(2)) / 2;
            return Wrap(spacing: t.space(2), runSpacing: t.space(2), children: [
              for (final s in list) SizedBox(width: w, child: _SourceTile(source: s, onPick: () => onPick(s.id))),
            ]);
          }),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      if (screens.isNotEmpty) ...[heading('Screens'), grid(screens)],
      if (windows.isNotEmpty) ...[heading('Windows'), grid(windows)],
      SizedBox(height: t.space(2)),
    ]);
  }
}

/// One screen or window to choose: its picture (an icon where there is none) over its name.
class _SourceTile extends StatelessWidget {
  const _SourceTile({required this.source, required this.onPick});
  final ScreenSource source;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final pic = source.thumbnail;
    final icon = Center(child: AppIcon(source.window ? LucideMore.appWindow : LucideMore.monitor, size: 28, wash: false, color: const Color(0xFF8A8A90)));
    return GlacierPressable(
      onPressed: onPick,
      semanticLabel: 'Share ${source.name}',
      builder: (context, state) => Container(
        padding: EdgeInsets.all(t.space(1)),
        decoration: BoxDecoration(
          color: state.pressed ? t.color('app-paper-3') : const Color(0x00000000),
          borderRadius: BorderRadius.circular(t.radius('lg')),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AspectRatio(
            aspectRatio: 16 / 10,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(t.radius('md')),
              child: ColoredBox(
                color: const Color(0xFF1C1C1F),
                // A picture that can't be read (the Mac's are TIFF) is the icon, not a hole.
                child: pic != null && pic.isNotEmpty ? Image.memory(pic, frameBuilder: SkeletonPicture.localFrame, fit: BoxFit.contain, gaplessPlayback: true, errorBuilder: (_, _, _) => icon) : icon,
              ),
            ),
          ),
          SizedBox(height: t.space(1)),
          Text(source.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-ink-2'))),
        ]),
      ),
    );
  }
}

/// Who in [s] is sharing a screen now, other than this device, with their picture once it has arrived: the first to
/// have started, as the members are listed.
({String id, String name, MediaStream? stream})? sharerIn(VoiceSession s) {
  final v = Voice.instance;
  final members = s.members.values.toList();
  final i = core.pageFirst([for (final m in members) m.screen]);
  if (i == null) return null;
  final m = members[i];
  return (id: m.id, name: v.nameOf(m.id), stream: v.media?.remote.value[m.id]);
}

/// Whose picture this device keeps large in a call (GMFB-27: "Viewers see the share as its own large tile, can pin
/// it, and full-screen it"): chosen with Pin in what a press on someone's picture opens, kept until Unpin. This
/// device's alone: nothing of it is said to the call. One call's pin is not the next call's.
abstract final class CallPin {
  /// The call and who is pinned in it ('me' for this device); null for nobody.
  static final ValueNotifier<({VoiceSession session, String id})?> who = ValueNotifier(null);

  /// Who is pinned in [s]; null for nobody.
  static String? inCall(VoiceSession s) => identical(who.value?.session, s) ? who.value!.id : null;

  /// Pins [id] in [s], or unpins them where they were the one pinned.
  static void toggle(VoiceSession s, String id) => who.value = inCall(s) == id ? null : (session: s, id: id);

  static void clear() => who.value = null;

  /// Whether [id] has a picture in [s] to keep large: their camera or their screen.
  static bool canPin(VoiceSession s, String id) {
    return core.pagePinnable(id: id, video: s.video, screen: s.screen, remote: s.members[id]?.video);
  }
}

/// Whose picture is shown large in [s] now: whoever this device pinned ([CallPin]) while their picture is on, else
/// someone else's shared screen unless it was put away ([putAway], their id). Null for nobody. `stream` is null until
/// their picture arrives; `screen` says it is a screen, not a camera.
({String id, String name, MediaStream? stream, bool screen, bool pinned, bool mirror})? stagedIn(VoiceSession s, {String? putAway}) {
  final v = Voice.instance;
  final media = v.media;
  final pin = CallPin.inCall(s);
  final members = s.members.values.toList();
  final plan = core.pageStage(
    items: [for (final m in members) (id: m.id, screen: m.screen, video: m.video)],
    pin: pin, putAway: putAway, local: CallPin.canPin(s, 'me'),
  );
  if (plan.local) {
    final screen = media?.localScreen.value;
    return (id: 'me', name: 'You', stream: screen ?? media?.localVideo.value, screen: s.screen, pinned: true, mirror: !s.screen && !s.backCamera);
  }
  final i = plan.remote;
  if (i == null) return null;
  final m = members[i];
  return (id: m.id, name: v.nameOf(m.id), stream: media?.remote.value[m.id], screen: m.screen, pinned: plan.pinned, mirror: false);
}

/// Someone's screen, large: the whole of it on black, their name over it, and a way back to the call. A camera kept
/// large with Pin is shown the same way ([screen] false).
///
/// Once the picture is here there is a button for full screen (GMFB-27): the picture alone over the whole window, the
/// window full screen on a computer, the bars hidden on a phone; Esc, the button again or the phone's back leaves it.
/// It goes in and out as a played video does (lib/ui/shell/whole_window.dart). With [onPin], a button that pins or unpins.
class ScreenStage extends StatefulWidget {
  const ScreenStage({super.key, required this.name, required this.stream, required this.onBack, this.screen = true, this.mirror = false, this.pinned = false, this.onPin, this.desk, this.picture, this.who, this.sound});
  final String name;

  /// Whose screen it is, by their id in the call: where they share its sound too (GMFB-63), the stage has a button
  /// for how loud that is on this device. Null for this device's own, and for a camera.
  final String? who;

  /// The sound's loudness as a test gives it; null: as the call has it ([ScreenSound]).
  final ({int volume, bool hearing, ValueChanged<int> onVolume})? sound;

  /// Null until their picture arrives.
  final MediaStream? stream;
  final VoidCallback onBack;

  /// A shared screen ("Maya's screen"); false for a camera, named as the person is and filling its space.
  final bool screen;

  /// This device's own camera, drawn as a mirror shows it.
  final bool mirror;

  /// Kept large by this device ([CallPin]); [onPin] pins or unpins, and with none there is no button for it.
  final bool pinned;
  final VoidCallback? onPin;

  /// Whether this is a computer, for a test; null: as the device is.
  final bool? desk;

  /// Drawn where the stream's picture would be, for a test, which has no stream.
  final Widget? picture;

  /// How long the mouse is still over the screen before the bar over it goes (GMFB-104).
  static final barStays = Duration(milliseconds: core.pageTimers().stage);

  @override
  State<ScreenStage> createState() => _ScreenStageState();
}

class _ScreenStageState extends State<ScreenStage> {
  bool _full = false;

  /// Whether the loudness of the share's sound is open under the buttons.
  bool _soundOpen = false;
  final _over = OverlayPortalController(debugLabel: 'shared screen full screen');
  final _stage = GlobalKey(debugLabel: 'shared screen');
  final _focus = FocusNode(debugLabel: 'shared screen');

  bool get _desk => widget.desk ?? (!kIsWeb && (PlatformInfo.isMacOS || PlatformInfo.isWindows || PlatformInfo.isLinux));

  /// The bar over the screen (its name, the buttons, Back to call) is up: on a dark wash so it reads over any picture,
  /// and on a computer gone once the mouse has been still a while, so the screen is seen whole (GMFB-104, tintin:
  /// "no background for the bar / action buttons"). It comes back as the mouse moves.
  bool _barUp = true;
  Timer? _barTimer;

  @override
  void initState() {
    super.initState();
    _stir();
  }

  /// The mouse moved over the screen: the bar up, and gone again once it is still (not while the loudness is open).
  void _stir() {
    if (!_barUp) setState(() => _barUp = true);
    _barTimer?.cancel();
    if (!_desk) return;
    _barTimer = Timer(ScreenStage.barStays, () {
      if (mounted && !_soundOpen) setState(() => _barUp = false);
    });
  }

  @override
  void dispose() {
    _barTimer?.cancel();
    _focus.dispose();
    if (_full) WholeWindow.gone(desk: _desk);
    super.dispose();
  }

  Future<void> _toggleFull() async {
    setState(() => _full = !_full);
    final done = WholeWindow.set(_full, desk: _desk, over: _over, aspect: VideoShapes.of(widget.stream?.id) ?? 0);
    // The keys are the stage's while it is full screen: Esc leaves it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _full) _focus.requestFocus();
    });
    await done;
  }

  void _back() {
    if (_full) unawaited(_toggleFull());
    widget.onBack();
  }

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.escape || !_full) return KeyEventResult.ignored;
    unawaited(_toggleFull());
    return KeyEventResult.handled;
  }

  /// A round button over the picture.
  Widget _tool(Tokens t, LucideIcon icon, String label, VoidCallback onPressed, {bool on = false, Key? key}) => Padding(
        padding: EdgeInsetsDirectional.only(end: t.space(2)),
        child: GlacierPressable(
          key: key,
          onPressed: onPressed,
          semanticLabel: label,
          builder: (context, state) => Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(shape: BoxShape.circle, color: on ? const Color(0xFFFFFFFF) : Color(state.pressed ? 0xCC000000 : 0x99000000)),
            child: IconChange(icon, size: 16, wash: false, color: on ? const Color(0xFF000000) : const Color(0xFFFFFFFF)),
          ),
        ),
      );

  /// The share's sound on this device: what a test gave, else what the call has where [ScreenStage.who] shares it.
  ({int volume, bool hearing, ValueChanged<int> onVolume})? get _sound {
    if (widget.sound != null) return widget.sound;
    final who = widget.who, sounds = ScreenSound.instance;
    if (who == null || !widget.screen || !sounds.sounds(who)) return null;
    return (volume: sounds.volume, hearing: sounds.hearing(who), onVolume: sounds.setVolume);
  }

  /// How loud the share's sound is here: a button to silence it or bring it back, and its loudness.
  Widget _loudness(Tokens t, ({int volume, bool hearing, ValueChanged<int> onVolume}) sound) => Container(
        key: const ValueKey('stage-sound-strip'),
        constraints: const BoxConstraints(maxWidth: 340),
        padding: EdgeInsetsDirectional.fromSTEB((t.space(3) - 6).clamp(0.0, double.infinity), t.space(1), t.space(3), t.space(1)),
        decoration: BoxDecoration(color: const Color(0xCC000000), borderRadius: BorderRadius.circular(999)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          IconTap(
            key: const ValueKey('stage-sound-mute'),
            icon: sound.volume == 0 ? LucideMore.volumeX : Lucide.volume2,
            box: 28, size: 16, color: const Color(0xFFFFFFFF),
            onPressed: () => sound.onVolume(sound.volume == 0 ? 100 : 0),
            label: sound.volume == 0 ? 'Hear this screen\'s sound' : 'Silence this screen\'s sound',
          ),
          SizedBox(width: (t.space(2) - 6).clamp(0.0, double.infinity)),
          Expanded(child: _StageSlider(key: const ValueKey('stage-sound-volume'), value: sound.volume / 100, label: 'Loudness of this screen\'s sound', onChanged: (x) => sound.onVolume((x * 100).round()))),
          SizedBox(width: t.space(2)),
          SizedBox(width: t.lenOf('2.6rem'), child: Text('${sound.volume}%', textAlign: TextAlign.end, style: pageText(t, t.fontSize('xs'), color: const Color(0xFFFFFFFF)))),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final stage = ListenableBuilder(listenable: ScreenSound.instance, builder: (context, _) => _build(context));
    final who = widget.screen ? widget.who ?? 'me' : null;
    // To and from the floating picture, as a tile's is (lib/ui/calls/call_layouts.dart).
    return who == null ? stage : CarriedIn(id: Places.floating('screen:$who'), child: Leaving(id: Places.shown('screen:$who'), child: stage));
  }

  Widget _build(BuildContext context) {
    final t = context.tokens;
    final top = MediaQuery.paddingOf(context).top;
    final s = widget.stream;
    final name = widget.name;
    final here = s != null || widget.picture != null;
    final sound = _sound;
    final stage = KeyedSubtree(
      key: _stage,
      // A phone's back gesture leaves full screen first, as Esc does on a computer.
      child: PopScope(
        canPop: !_full,
        onPopInvokedWithResult: (popped, _) {
          if (!popped && _full) unawaited(_toggleFull());
        },
        child: Focus(
          focusNode: _focus,
          onKeyEvent: _key,
          child: MouseRegion(
            onHover: (_) => _stir(),
            child: ColoredBox(
            color: const Color(0xFF000000),
            child: Stack(children: [
              Positioned.fill(
                child: widget.picture ??
                    (s == null
                        ? Center(child: Text(widget.screen ? 'Waiting for $name\'s screen…' : 'Waiting for $name\'s video…', style: pageText(t, t.fontSize('sm'), color: const Color(0xFFB0B0B6))))
                        // One renderer per stream (GMFB-5). A camera is drawn whole too: large, nothing of it cut off.
                        : StreamView(key: ObjectKey(s), stream: s, mirror: widget.mirror, contain: true)),
              ),
              // A dark wash from the top down behind the bar, so it reads over a bright screen, with the bar.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: top + t.space(2) + 44 + t.space(6),
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    key: const ValueKey('stage-bar-wash'),
                    opacity: _barUp ? 1 : 0,
                    duration: const Duration(milliseconds: 220),
                    child: const GradientFill(LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xB3000000), Color(0x00000000)])),
                  ),
                ),
              ),
              PositionedDirectional(
                top: top + t.space(2),
                start: t.space(3),
                end: t.space(3),
                child: IgnorePointer(
                  ignoring: !_barUp,
                  child: AnimatedOpacity(
                  key: const ValueKey('stage-bar'),
                  opacity: _barUp ? 1 : 0,
                  duration: const Duration(milliseconds: 220),
                  child: Row(children: [
                  // The name has the room the buttons leave, so they stand at the edge, over the loudness they open.
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Container(
                        padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
                        decoration: BoxDecoration(color: const Color(0x99000000), borderRadius: BorderRadius.circular(999)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          AppIcon(widget.screen ? LucideMore.screenShare : Lucide.video, size: 16, wash: false, color: const Color(0xFFFFFFFF)),
                          SizedBox(width: t.space(2)),
                          Flexible(child: Text(widget.screen ? (name == 'You' ? 'Your screen' : '$name\'s screen') : name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: const Color(0xFFFFFFFF)))),
                        ]),
                      ),
                    ),
                  ),
                  SizedBox(width: t.space(2)),
                  if (sound != null)
                    _tool(t, sound.volume == 0 ? LucideMore.volumeX : Lucide.volume2, 'Sound of this screen', () {
                      setState(() => _soundOpen = !_soundOpen);
                      _stir();
                    }, on: _soundOpen, key: const ValueKey('stage-sound')),
                  if (widget.onPin != null)
                    _tool(t, widget.pinned ? Lucide.pinOff : Lucide.pin, widget.pinned ? 'Unpin' : 'Pin', widget.onPin!, on: widget.pinned, key: const ValueKey('stage-pin')),
                  if (here)
                    _tool(t, _full ? LucideMore.minimize : Lucide.maximize, _full ? 'Leave full screen' : 'Full screen', () => unawaited(_toggleFull()), key: const ValueKey('stage-full')),
                  GlacierPressable(
                    onPressed: _back,
                    semanticLabel: 'Back to the call',
                    builder: (context, state) => Container(
                      padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
                      decoration: BoxDecoration(color: Color(state.pressed ? 0xFFDDDDDD : 0xFFFFFFFF), borderRadius: BorderRadius.circular(999)),
                      child: Text('Back to call', style: pageText(t, t.fontSize('sm'), weight: 'bold', color: const Color(0xFF000000))),
                    ),
                  ),
                ]),
                ),
                ),
              ),
              if (sound != null && _soundOpen)
                PositionedDirectional(top: top + t.space(2) + 44, end: t.space(3), start: t.space(3), child: Align(alignment: AlignmentDirectional.centerEnd, child: _loudness(t, sound))),
            ]),
          ),
          ),
        ),
      ),
    );
    if (!_desk) return stage;
    // On a computer, full screen draws it over the whole window: the list, the rail and the title bar are under it,
    // as under a played video (GMFB-65). Black stands in its place meanwhile.
    final whole = _full && _over.isShowing;
    return OverlayPortal(
      controller: _over,
      overlayLocation: OverlayChildLocation.rootOverlay,
      overlayChildBuilder: (_) => Positioned.fill(child: whole ? stage : const SizedBox.shrink()),
      child: whole ? const ColoredBox(color: Color(0xFF000000), child: SizedBox.expand()) : stage,
    );
  }
}

/// A loudness from nothing to all of it, dragged or pressed along its track, in white on the dark of a shared screen
/// (the app's own slider is drawn in the theme's ink, which is not seen there).
class _StageSlider extends StatelessWidget {
  const _StageSlider({super.key, required this.value, required this.onChanged, required this.label});
  final double value;
  final ValueChanged<double> onChanged;
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
        label: label,
        value: '${(value * 100).round()}%',
        increasedValue: '${((value + 0.1).clamp(0.0, 1.0) * 100).round()}%',
        decreasedValue: '${((value - 0.1).clamp(0.0, 1.0) * 100).round()}%',
        onIncrease: () => onChanged((value + 0.1).clamp(0.0, 1.0)),
        onDecrease: () => onChanged((value - 0.1).clamp(0.0, 1.0)),
        child: SliderTrack(
          fraction: value,
          color: const Color(0xFFFFFFFF),
          compact: true,
          onChanged: onChanged,
          onStep: (by) => onChanged((value + by * .1).clamp(0, 1)),
        ),
      );
}

/// A call's page with what is shown large over it (GMFB-27): a friend's call and a group's get the stage a space's
/// call has. Someone else's shared screen covers [child] until Back to call, which leaves a line over the call with
/// View; whoever this device pinned ([CallPin]) covers it until unpinned. This device's own share is a line with Stop.
class StagedCall extends StatefulWidget {
  const StagedCall({super.key, required this.session, required this.child, this.among});
  final VoiceSession session;
  final Widget child;

  /// Given, what is shown large is handed to it to place among the call's people, in [child]'s place, rather than
  /// laid over [child]: a layout that keeps the people and the buttons beside it (lib/ui/calls/call_layouts.dart).
  final Widget Function(BuildContext context, Widget stage)? among;

  @override
  State<StagedCall> createState() => _StagedCallState();
}

class _StagedCallState extends State<StagedCall> {
  /// Whose shared screen was put away with Back to call.
  String? _putAway;

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final media = Voice.instance.media;
    return ListenableBuilder(
      listenable: Listenable.merge([s, CallPin.who, ?media?.remote, ?media?.localVideo, ?media?.localScreen]),
      builder: (context, _) {
        if (_putAway != null && sharerIn(s) == null) _putAway = null;
        final staged = stagedIn(s, putAway: _putAway);
        final viewing = staged != null && !staged.pinned;
        final stage = staged == null
            ? null
            : ScreenStage(
                name: staged.name,
                stream: staged.stream,
                screen: staged.screen,
                mirror: staged.mirror,
                pinned: staged.pinned,
                who: staged.id == 'me' ? null : staged.id,
                onPin: () => CallPin.toggle(s, staged.id),
                onBack: () => leaveStage(s, staged.id, pinned: staged.pinned, putAway: (id) => setState(() => _putAway = id)),
              );
        final among = widget.among;
        return Stack(children: [
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (ScreenShareBanner.shows(s, viewing: viewing))
              ScreenShareBanner(
                session: s,
                onView: () {
                  CallPin.clear();
                  setState(() => _putAway = null);
                },
              ),
            Expanded(child: stage != null && among != null ? among(context, stage) : widget.child),
          ]),
          if (among == null) Positioned.fill(child: Unfold(room: false, from: Alignment.center, rise: 0, scale: .94, child: stage)),
        ]);
      },
    );
  }
}

/// Back to call from what is shown large: a pin is let go, and where it is someone's shared screen it is put away
/// too ([putAway], told their id), so the call is what shows.
void leaveStage(VoiceSession s, String id, {required bool pinned, required void Function(String id) putAway}) {
  if (pinned) CallPin.clear();
  if (id != 'me' && (s.members[id]?.screen ?? false)) putAway(id);
}

/// The line over a call while a screen is shared: this device's own, with Stop; or someone else's, with View, while
/// their screen is not the one shown large ([onView]).
class ScreenShareBanner extends StatelessWidget {
  const ScreenShareBanner({super.key, required this.session, this.onView});
  final VoiceSession session;
  final VoidCallback? onView;

  /// Whether there is anything to say: this device shares, or someone else does and can be viewed.
  static bool shows(VoiceSession s, {bool viewing = false}) => core.pageShared(screen: s.screen, viewing: viewing, other: sharerIn(s) != null);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final s = session;
    final other = sharerIn(s);
    final mine = s.screen;
    if (!mine && (other == null || onView == null)) return const SizedBox.shrink();
    const blue = Color(0xFF2F6FDE);
    Widget pill(String word, PressState state) => Container(
          padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(1)),
          decoration: BoxDecoration(color: state.bannerButton(), borderRadius: BorderRadius.circular(999)),
          child: Text(word, style: pageText(t, t.fontSize('xs'), weight: 'bold', color: blue)),
        );
    Widget line(String words, Widget end) => Container(
      padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
      decoration: BoxDecoration(color: blue, borderRadius: BorderRadius.circular(t.radius('lg'))),
      child: Row(children: [
        const AppIcon(LucideMore.screenShare, size: 16, wash: false, color: Color(0xFFFFFFFF)),
        SizedBox(width: t.space(2)),
        Expanded(
          child: Text(words, maxLines: 2, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: const Color(0xFFFFFFFF))),
        ),
        end,
      ]),
    );
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(1)),
      // Your own is stopped by its button alone: a stray press on the line doesn't end the sharing.
      child: mine
          ? line(
              s.screenSound ? 'You\'re sharing your screen and its sound' : 'You\'re sharing your screen',
              GlacierPressable(onPressed: () => unawaited(s.setScreen(false)), semanticLabel: 'Stop sharing', builder: (context, state) => pill('Stop', state)),
            )
          : GlacierPressable(onPressed: onView, semanticLabel: 'View their screen', builder: (context, state) => line('${other!.name} is sharing their screen', ExcludeSemantics(child: pill('View', state)))),
    );
  }
}
