import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';
import '../../platform_info.dart';
import 'dart:math' as math;

import 'package:flutter/services.dart' show KeyDownEvent, LogicalKeyboardKey, PlatformException;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../kit/settings_type.dart';
import '../../sms.dart';
import '../../voice/heard_shapes.dart';
import '../../voice/recording_playback.dart' show RecordingPlayback;
import '../../voice/voice_shape.dart';
import '../common/boned.dart';
import '../common/common.dart';
import '../dialup/bevel.dart' show isDialup;
import '../chat/media_menu.dart';
import '../people/person_light.dart';
import '../chat/text_attachment.dart' show textAttachmentFile, textFileName;
import '../../kit/semantic_colors.dart';
import '../motion/motion.dart';
import 'voice_strands.dart';

/// Voice messages on the screen: the
/// row the composer becomes while one is being recorded, and the player a message's sound is drawn as. The phone's
/// half is android/.../Voice.kt.

/// 67 seconds as `1:07`.
String voiceClock(Duration d) {
  final s = d.inSeconds;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// What went wrong, in the phone's own words where it gave some.
String voiceProblem(Object e) => e is PlatformException ? (e.message ?? '$e') : '$e';

/// What to do when the microphone was refused, in this device's own words (GMFB-32: a computer records too).
String micRefusedWords({String? operatingSystem}) => switch (operatingSystem ?? PlatformInfo.operatingSystem) {
  'macos' => 'Allow the microphone for Uplink in System Settings › Privacy & Security › Microphone to record a voice message.',
  'windows' => 'Turn on microphone access for desktop apps in Windows Settings › Privacy & security › Microphone to record a voice message.',
  'ios' => 'Allow the microphone for Uplink in the iPhone\'s Settings to record a voice message.',
  'android' => 'Allow the microphone for Uplink in Android\'s settings to record a voice message.',
  'web' => 'Allow microphone access for this site in your browser to record a voice message.',
  _ => 'Check your microphone input and allow Uplink to record audio in your system settings.',
};

/// The composer while a voice message is being recorded: throw it away, how long it has run and how loud it is, send.
class VoiceRecorder extends StatefulWidget {
  const VoiceRecorder({super.key, required this.limit, required this.onDiscard, required this.onSend, this.onShape, this.note, this.carrier = true});

  /// The most seconds the recording may run: what fits in a message on this carrier.
  final int limit;
  final VoidCallback onDiscard;
  final VoidCallback onSend;

  /// Told how loud it was from start to end, just before [onSend]: what the message is drawn as.
  final ValueChanged<VoiceShape>? onShape;

  /// A line under the row: that it is not encrypted, in a conversation that is.
  final String? note;

  /// A text, whose length the carrier holds; false for one that goes as a file (a network's chat, a space), whose
  /// length is the app's own.
  final bool carrier;

  /// Which way the last one went: to Send at its end, or to the bin at its start.
  static int _went = 0;

  @override
  State<VoiceRecorder> createState() => _VoiceRecorderState();
}

class _VoiceRecorderState extends State<VoiceRecorder> {
  /// How often the loudness is asked for, and how many of the latest readings are kept for the picture of it.
  static final _timing = core.controlsTiming();
  static final _beat = Duration(milliseconds: _timing.sample);
  final _watch = Stopwatch()..start();
  final _levels = _Levels();

  /// Every reading since it began, for its shape.
  final _all = <double>[];

  /// The time as the row last said it.
  String _clock = '';
  Timer? _timer;
  StreamSubscription<void>? _fullSub;
  int _beats = 0;
  bool _full = false;

  /// Holds the keyboard while it records: the message field it took the place of had it.
  final _keys = FocusNode(debugLabel: 'voice recorder');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _keys.requestFocus();
    });
    _timer = Timer.periodic(_beat, (_) => _tick());
    _fullSub = Sms.instance.voiceFull.stream.listen((_) => _fill());
  }

  @override
  void dispose() {
    _keys.dispose();
    _timer?.cancel();
    _fullSub?.cancel();
    _levels.dispose();
    super.dispose();
  }

  /// How long it has run: the clock's word for it, and never less than the beats counted.
  core.ControlsClock get _capture => core.controlsClock(beats: _beats, watch: _watch.elapsedMicroseconds, seconds: widget.limit);
  Duration get _elapsed => Duration(microseconds: _capture.elapsed);

  /// The recording has reached the most it may be (the phone said so, or the clock here did): the clock stops, and
  /// the row says why.
  void _fill() {
    if (_full || !mounted) return;
    _watch.stop();
    setState(() => _full = true);
  }

  /// Every beat: counts it, stops at the limit, and otherwise adds the microphone's level now to the readings.
  Future<void> _tick() async {
    if (_full) return;
    _beats++;
    if (_capture.full) return _fill();
    double level;
    try {
      level = await Sms.instance.voiceLevel();
    } catch (_) {
      level = 0;
    }
    if (!mounted) return;
    _levels.add(level, _timing.readings);
    _all.add(level);
    // The bars and the light follow the readings themselves; the row round them is built again when it has another
    // second to say.
    if (voiceClock(_elapsed) != _clock) setState(() {});
  }

  void _discard() {
    VoiceRecorder._went = -1;
    widget.onDiscard();
  }

  void _send() {
    VoiceRecorder._went = 1;
    widget.onShape?.call(VoiceShape.of(_all, _elapsed));
    widget.onSend();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final red = t.danger;
    _clock = voiceClock(_elapsed);
    final note = _full ? (widget.carrier ? 'That\'s as long as a voice message can be on your carrier.' : 'That\'s as long as a voice message can be.') : widget.note;
    // On a computer the keyboard does it too (GMFB-32): Escape throws it away, Enter sends it.
    return Focus(
      focusNode: _keys,
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.escape) {
          _discard();
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.numpadEnter) {
          _send();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: _Opening(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          IconTap(icon: Lucide.trash2, label: 'Discard the recording', onPressed: _discard),
          SizedBox(width: t.space(1)),
          Expanded(
            child: Container(
              constraints: BoxConstraints(minHeight: t.lenOf('2.75rem')),
              padding: EdgeInsetsDirectional.only(start: t.space(4), end: t.lenOf('0.25rem'), top: t.lenOf('0.25rem'), bottom: t.lenOf('0.25rem')),
              decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(t.lenOf('1.375rem'))),
              child: Row(children: [
                Semantics(
                  label: _full ? 'Recording stopped at $_clock' : 'Recording, $_clock',
                  excludeSemantics: true,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    // The light is as wide as the voice is loud: it hears you.
                    RepaintBoundary(
                      child: ListenableBuilder(
                        listenable: _levels,
                        builder: (context, _) => AnimatedContainer(
                          duration: Pace.time(context, Pace.touch),
                          width: t.lenOf('0.6rem'),
                          height: t.lenOf('0.6rem'),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _full ? t.color('app-ink-3') : red,
                            boxShadow: [BoxShadow(color: red.withValues(alpha: _full ? 0 : .22), spreadRadius: _full || Pace.still(context) ? 0 : 7 * math.sqrt(_levels.now))],
                          ),
                        ),
                      ),
                    ),
                    SizedBox(width: t.space(2)),
                    SizedBox(
                      width: t.lenOf('2.6rem'),
                      child: Text(_clock, style: pageText(t, t.fontSize('md'), weight: 'medium', color: t.color('app-ink'))),
                    ),
                  ]),
                ),
                Expanded(
                  child: SizedBox(
                    height: t.lenOf('1.6rem'),
                    child: _Bars(levels: _levels, beat: _beat, color: t.color('app-ink-2')),
                  ),
                ),
                SizedBox(width: t.space(2)),
                Text(voiceClock(Duration(seconds: widget.limit)), style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
                SizedBox(width: t.space(2)),
                IconTap(icon: Lucide.send, label: 'Send voice message', filled: true, size: 16, box: t.lenOf('2.25rem'), onPressed: _send),
              ]),
            ),
          ),
          SizedBox(width: t.space(1)),
        ]),
        if (note != null)
          Padding(
            padding: EdgeInsetsDirectional.only(top: t.space(1), start: t.space(3), end: t.space(3)),
            child: Text(note, textAlign: TextAlign.end, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
          ),
      ])),
    );
  }
}

/// Where a chat's box is, with the recorder in its place while there is one. The recorder closes up toward what ended it,
/// Send or the bin, and the box is under it at once.
class VoiceRoom extends StatelessWidget {
  const VoiceRoom({super.key, this.recorder, required this.child});
  final VoiceRecorder? recorder;
  final Widget child;

  @override
  Widget build(BuildContext context) => Passage(place: recorder != null, reach: 0, dissolve: true, toward: recorder == null ? VoiceRecorder._went : 0, child: recorder ?? child);
}

/// The recorder opens from its button, at the end of the box, where the press was.
class _Opening extends StatelessWidget {
  const _Opening({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: Pace.time(context),
    curve: Pace.arrive,
    child: child,
    builder: (context, v, child) => Opacity(
      opacity: v,
      child: v == 1 ? child : ClipRect(clipper: _FromEnd(v, Directionality.of(context)), child: child),
    ),
  );
}

class _FromEnd extends CustomClipper<Rect> {
  const _FromEnd(this.value, this.direction);
  final double value;
  final TextDirection direction;

  @override
  Rect getClip(Size size) {
    final wide = size.width * (.35 + .65 * value);
    return direction == TextDirection.ltr ? Rect.fromLTWH(size.width - wide, 0, wide, size.height) : Rect.fromLTWH(0, 0, wide, size.height);
  }

  @override
  bool shouldReclip(_FromEnd old) => old.value != value || old.direction != direction;
}

/// How loud the last few seconds were, a reading a beat, the newest last.
class _Levels extends ChangeNotifier {
  final List<double> all = [];

  /// The newest, 0 to 1; nothing heard yet is silence.
  double get now => all.isEmpty ? 0 : all.last.clamp(0.0, 1.0);

  /// Adds [level], keeping the latest [most].
  void add(double level, int most) {
    all.add(level);
    if (all.length > most) all.removeAt(0);
    notifyListeners();
  }
}

/// [_Levels] as bars: one a beat, the newest at the right. Between two beats they glide on and the newest grows to its
/// height, so it runs as a voice does and not as a clock. Only these are painted for it.
class _Bars extends StatefulWidget {
  const _Bars({required this.levels, required this.beat, required this.color});
  final _Levels levels;
  final Duration beat;
  final Color color;

  @override
  State<_Bars> createState() => _BarsState();
}

class _BarsState extends State<_Bars> with SingleTickerProviderStateMixin {
  late final _step = AnimationController(vsync: this, value: 1);

  @override
  void initState() {
    super.initState();
    widget.levels.addListener(_on);
  }

  void _on() => _step
    ..duration = Pace.still(context) ? Duration.zero : widget.beat
    ..forward(from: 0);

  @override
  void dispose() {
    widget.levels.removeListener(_on);
    _step.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(child: ClipRect(child: CustomPaint(size: Size.infinite, painter: _LevelsPainter(widget.levels, widget.color, _step))));
}

class _LevelsPainter extends CustomPainter {
  _LevelsPainter(this.readings, this.ink, this.step) : super(repaint: step);
  final _Levels readings;
  final Color ink;
  final Animation<double> step;

  @override
  void paint(Canvas canvas, Size size) {
    final levels = readings.all;
    const gap = 5.0;
    const width = 3.0;
    // One more than fits, on its way out at the start.
    final room = (size.width / gap).floor() + 1;
    final shown = levels.length > room ? levels.sublist(levels.length - room) : levels;
    final paint = Paint()..color = ink;
    var x = size.width - shown.length * gap + gap * (1 - step.value);
    for (final (i, level) in shown.indexed) {
      // Speech sits low on a microphone's scale: the root brings it up where it can be seen.
      final full = math.max(3.0, math.sqrt(level.clamp(0.0, 1.0)) * size.height);
      final h = i == shown.length - 1 ? 3 + (full - 3) * Curves.easeOut.transform(step.value) : full;
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, (size.height - h) / 2, width, h), const Radius.circular(1.5)), paint);
      x += gap;
    }
  }

  @override
  bool shouldRepaint(_LevelsPainter old) => old.readings != readings || old.ink != ink;
}

/// A voice message in the conversation: play and pause, how far through it is, how long it runs. On a computer
/// ([playable] false) it is named and no more: the sound stays on the phone.
class VoiceBubble extends StatefulWidget {
  const VoiceBubble({super.key, required this.part, this.attachment, this.speaker, required this.ground, required this.ink, required this.radius, this.rim, this.playable = true});
  final int part;
  final Attachment? attachment;

  /// Who says it, whose light it is heard in; null for you.
  final Person? speaker;
  final Color ground;
  final Color ink;
  final BorderRadius radius;
  final BoxBorder? rim;
  final bool playable;

  @override
  State<VoiceBubble> createState() => _VoiceBubbleState();
}

class _VoiceBubbleState extends State<VoiceBubble> {
  StreamSubscription<VoicePlayback>? _sub;
  Duration _length = Duration.zero;
  bool _readingLength = false;
  Duration _at = Duration.zero;
  bool _playing = false;
  VoiceShape? _shape;
  String get _key => 'text ${widget.part}';

  @override
  void initState() {
    super.initState();
    _shape = HeardShapes.of(_key);
    if (!widget.playable) return;
    _askLength();
    _sub = Sms.instance.voice.stream.listen(_heard);
  }

  /// A conversation's list hands this place to another message when one arrives above it: what was known was the
  /// other one's, so it is asked again. (Without this every voice message wore the length of the first one drawn.)
  @override
  void didUpdateWidget(VoiceBubble old) {
    super.didUpdateWidget(old);
    if (old.part == widget.part && old.playable == widget.playable) return;
    if (old.playable != widget.playable) {
      _sub?.cancel();
      _sub = widget.playable ? Sms.instance.voice.stream.listen(_heard) : null;
    }
    _length = Duration.zero;
    _at = Duration.zero;
    _playing = false;
    _shape = HeardShapes.of(_key);
    if (widget.playable) _askLength();
  }

  void _askLength() {
    final part = widget.part;
    _readingLength = true;
    Sms.instance.voiceLength(part).then((d) {
      if (!mounted || widget.part != part || !widget.playable) return;
      setState(() {
        _readingLength = false;
        if (_length == Duration.zero) _length = d;
      });
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  /// The phone's word on what is playing, sent to every player: only the one whose part it names follows it.
  void _heard(VoicePlayback v) {
    if (v.part != widget.part) {
      // Another one is playing now: this one is back at its start.
      if (_playing || _at > Duration.zero) setState(() { _playing = false; _at = Duration.zero; });
      return;
    }
    setState(() {
      _playing = v.playing;
      _at = v.position;
      if (v.length > Duration.zero) _length = v.length;
    });
  }

  /// Now that they have asked to hear it, what it looks like: until then nothing of it has been opened.
  Future<void> _hear() async {
    final key = _key, audio = widget.attachment;
    if (_shape != null || audio == null || Sms.browser || !RecordingPlayback.opensHere) return;
    final path = await textAttachmentFile(audio);
    if (path == null || !mounted || _key != key) return;
    final shape = await HeardShapes.hear(key, path);
    if (shape != null && mounted && _key == key) setState(() => _shape = shape);
  }

  Future<void> _toggle() async {
    try {
      if (_playing) {
        await Sms.instance.pauseVoice();
      } else {
        await Sms.instance.playVoice(widget.part);
        unawaited(_hear());
      }
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t play it: ${voiceProblem(e)}', tone: GlacierToastTone.danger);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = widget.ink;
    final under = _playing || _at > Duration.zero;
    final said = !widget.playable || (_length == Duration.zero && !under) ? 'Voice message' : voiceClock(under ? _at : _length);
    final through = _length > Duration.zero ? (_at.inMilliseconds / _length.inMilliseconds).clamp(0.0, 1.0) : 0.0;
    final audio = widget.attachment;
    final label = Padding(
      padding: EdgeInsetsDirectional.only(end: t.space(2)),
      child: widget.playable && _readingLength && !under && _length == Duration.zero
          ? BonedText('0:00', label: 'Loading…', style: pageText(t, t.fontSize('sm'), weight: 'medium', color: ink))
          : Text(said, style: pageText(t, t.fontSize('sm'), weight: 'medium', color: ink)),
    );
    return MenuTarget(open: !widget.playable ? null : audio != null
        ? () => mediaMenu(context, name: textFileName(audio), mime: audio.type, playable: true,
            playing: _playing, open: _toggle, resolve: () => textAttachmentFile(audio))
        : () => showChoices(context, choices: [
      Choice(_playing ? 'Pause' : 'Play', _playing ? Lucide.pause : Lucide.play, _toggle),
      ?MessageMenuScope.more(context),
    ]), child: Container(
      width: widget.playable ? voiceWidth(t) : null,
      padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.space(2)),
      decoration: BoxDecoration(color: widget.ground, borderRadius: widget.radius, border: widget.rim),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (widget.playable)
          VoicePress(playing: _playing, ink: ink, onPressed: _toggle)
        else
          Padding(padding: EdgeInsets.symmetric(horizontal: t.space(1)), child: AppIcon(Lucide.mic, size: 16, color: ink, wash: false)),
        SizedBox(width: t.space(2)),
        // Keep the clock readable in a narrow transcript. A missing duration
        // has no progress to draw, and its longer label needs room to wrap.
        if (!widget.playable || (!under && _length == Duration.zero && !_readingLength))
          Flexible(child: label)
        else
          Expanded(child: LayoutBuilder(builder: (context, box) {
            if (box.maxWidth < t.lenOf('6rem')) return label;
            return Row(children: [
              Expanded(child: SizedBox(height: t.lenOf('2.25rem'), child: LitByPerson(person: widget.speaker, builder: (context, light) => VoiceStrands(
                shape: _shape ?? VoiceShape.quiet, through: through, playing: _playing, ink: ink, colour: voiceColour(context, light, widget.ground, ink),
              )))),
              SizedBox(width: t.space(3)),
              ConstrainedBox(constraints: BoxConstraints(maxWidth: box.maxWidth - t.space(3) - 10), child: label),
            ]);
          })),
      ]),
    ));
  }
}

/// How wide a voice message is, where there is room for it.
double voiceWidth(Tokens t) => t.lenOf('19rem');

/// The colour of what has been heard: of whoever's [light] it is, and the look's own ink in the looks of another age.
Color voiceColour(BuildContext context, PersonLight light, Color ground, Color ink) =>
    isDialup(context) ? ink : light.heard(Color.alphaBlend(ground, context.tokens.color('glacier-bg')), ink);

/// The round button a voice message is played and paused with. [busy]: its sound is on its way.
class VoicePress extends StatelessWidget {
  const VoicePress({super.key, required this.playing, required this.ink, required this.onPressed, this.busy = false});
  final bool playing, busy;
  final Color ink;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final disc = context.tokens.lenOf('2.25rem');
    return GlacierPressable(
      onPressed: onPressed,
      semanticLabel: playing ? 'Pause voice message' : 'Play voice message',
      builder: (context, state) => Container(
        width: disc,
        height: disc,
        alignment: Alignment.center,
        decoration: BoxDecoration(shape: BoxShape.circle, color: ink.withValues(alpha: state.pressed ? 0.26 : 0.14)),
        child: busy ? const GhostSpinner(size: 16) : IconChange(playing ? Lucide.pause : Lucide.play, size: 16, color: ink),
      ),
    );
  }
}
