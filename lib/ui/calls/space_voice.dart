import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../files/files_store.dart';
import '../../kit/settings_type.dart';
import '../../voice/hangout.dart';
import '../../voice/heard_shapes.dart';
import '../../voice/voice.dart' show VoiceChannel;
import '../../voice/voice_shape.dart';
import '../common/common.dart';
import '../dialup/bevel.dart' show isDialup;
import 'hangout_screen.dart' show SpacePicture;
import '../chat/media_menu.dart';
import '../people/person_light.dart';
import 'video_engine.dart';
import 'video_screen.dart' show VideoScreen;
import 'voice.dart';
import 'voice_strands.dart';

/// A voice message in one of Uplink's own chats: played where it stands, drawn as what was said (lib/ui/calls/voice_strands.dart),
/// and lit as it is heard in the colour of whoever said it. Its sound is brought down when it is first played.
class SpaceVoice extends StatefulWidget {
  const SpaceVoice({super.key, required this.channel, required this.message, required this.store, required this.open, required this.width, required this.ground, required this.ink, required this.radius, this.rim, this.room});
  final VoiceChannel channel;
  final HangoutMessage message;
  final FilesStore store;

  /// Opens the file's own page: where it can be saved, and what is left where it can't be played here.
  final VoidCallback open;
  final double width;
  final Color ground, ink;
  final BorderRadius radius;
  final BoxBorder? rim;

  /// The room, for the picture of whoever said it; null and it is heard in the ink of the page.
  final HangoutRoom? room;

  @override
  State<SpaceVoice> createState() => _SpaceVoiceState();
}

class _SpaceVoiceState extends State<SpaceVoice> with AutomaticKeepAliveClientMixin {
  /// The one playing: another started stops it.
  static _SpaceVoiceState? _one;

  VideoEngine? _engine;
  bool _coming = false;

  /// How long it runs, once a player has said; it says so for as long as the row is there.
  Duration _length = Duration.zero;
  VoiceShape? _shape;

  SpaceFile get _file => widget.message.files.single;
  String get _key => 'file ${_file.id}';

  /// Scrolled away while it plays, it plays on.
  @override
  bool get wantKeepAlive => _engine != null;

  @override
  void initState() {
    super.initState();
    _shape = widget.message.shape ?? HeardShapes.of(_key);
  }

  @override
  void didUpdateWidget(SpaceVoice old) {
    super.didUpdateWidget(old);
    if (old.message.files.single.id != _file.id) {
      _let(tell: false);
      _length = Duration.zero;
      _shape = null;
    }
    _shape ??= widget.message.shape ?? HeardShapes.of(_key);
  }

  @override
  void dispose() {
    _let(tell: false);
    super.dispose();
  }

  /// Lets go of the player: it is back at its start.
  void _let({bool tell = true}) {
    final p = _engine;
    if (identical(_one, this)) _one = null;
    _engine = null;
    _coming = false;
    if (p != null) {
      p.removeListener(_moved);
      unawaited(p.pause().then((_) => p.release()).catchError((_) {}).whenComplete(p.dispose));
    }
    if (tell && mounted) {
      setState(() {});
      updateKeepAlive();
    }
  }

  void _moved() {
    final v = _engine?.value;
    if (v == null || !mounted) return;
    if (v.duration > Duration.zero) _length = v.duration;
    if (v.error != null) return _failed();
    if (v.ended) return _let();
    setState(() {});
  }

  void _failed() {
    _let();
    toast(context, 'This sound can\'t be played here. Open it to play it.', tone: GlacierToastTone.danger);
  }

  Future<void> _toggle() async {
    final going = _engine;
    if (going != null) {
      if (_coming) return;
      return going.value.playing ? going.pause() : _play(going);
    }
    final VideoEngine p;
    try {
      p = VideoEngine.make();
    } catch (_) {
      return widget.open();
    }
    p.addListener(_moved);
    final f = _file, key = _key;
    setState(() {
      _engine = p;
      _coming = true;
    });
    updateKeepAlive();
    try {
      final path = widget.store.cached(f) ?? await widget.store.fetch(widget.channel, f);
      if (!identical(_engine, p)) return;
      await p.open(path).timeout(VideoScreen.openPatience);
      if (!identical(_engine, p)) return;
      if (!p.value.ready) return _failed();
      setState(() => _coming = false);
      await _play(p);
      if (_shape == null && !widget.store.browser) {
        final shape = await HeardShapes.hear(key, path);
        if (shape != null && mounted && _key == key) setState(() => _shape = shape);
      }
    } catch (_) {
      if (identical(_engine, p) && mounted) _failed();
    }
  }

  Future<void> _play(VideoEngine p) async {
    final other = _one;
    if (other != null && !identical(other, this)) other._let();
    _one = this;
    await p.play();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final t = context.tokens;
    final v = _engine?.value;
    final at = v?.position ?? Duration.zero, playing = v?.playing ?? false;
    final length = _length > Duration.zero ? _length : (_shape?.length ?? Duration.zero);
    final under = v != null && !_coming;
    final through = under && length > Duration.zero ? (at.inMilliseconds / length.inMilliseconds).clamp(0.0, 1.0) : 0.0;
    final f = _file, ink = widget.ink;
    final small = pageText(t, t.fontSize('sm'), weight: 'medium', color: ink);
    Widget strands(PersonLight light) => VoiceStrands(shape: _shape ?? VoiceShape.quiet, through: through, playing: playing, ink: ink, colour: voiceColour(context, light, widget.ground, ink));
    final room = widget.room;
    return MenuTarget(
      open: () => mediaMenu(context, name: f.name, mime: f.mime, local: widget.store.cached(f), playable: true, playing: playing,
        resolve: () => widget.store.fetch(widget.channel, f), open: _toggle),
      child: Container(
        width: widget.width,
        padding: EdgeInsets.all(t.space(2)),
        decoration: BoxDecoration(color: widget.ground, border: widget.rim, borderRadius: widget.radius),
        child: Row(children: [
          VoicePress(playing: playing, busy: _coming, ink: ink, onPressed: () => unawaited(_toggle())),
          SizedBox(width: t.space(2)),
          // Nothing is known of how it goes or how long it is until it is played: it says what it is and how big.
          if (_shape == null && _length == Duration.zero)
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text('Voice message', maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink)),
              Text(fileSize(f.size), maxLines: 1, style: pageText(t, t.fontSize('xs'), color: ink.withValues(alpha: 0.7))),
            ]))
          else ...[
            Expanded(child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: under && length > Duration.zero ? (d) => _to(d.localPosition.dx, length) : null,
              onHorizontalDragUpdate: under && length > Duration.zero ? (d) => _to(d.localPosition.dx, length) : null,
              child: SizedBox(
                key: _line,
                height: t.lenOf('2.25rem'),
                child: room == null || isDialup(context)
                    ? strands(PersonLight.plain)
                    : SpacePicture(room: room, id: widget.message.from, builder: (context, picture) => LitBy(picture: picture, builder: (context, light) => strands(light))),
              ),
            )),
            SizedBox(width: t.space(3)),
            Text(voiceClock(under ? at : length), style: small),
            SizedBox(width: t.space(1)),
          ],
        ]),
      ),
    );
  }

  final _line = GlobalKey();

  /// Moved to where the strands were pressed, [x] along them.
  void _to(double x, Duration length) {
    final wide = _line.currentContext?.size?.width ?? 0;
    if (wide > 0) unawaited(_engine?.seek(length * (x / wide).clamp(0.0, 1.0)));
  }
}
