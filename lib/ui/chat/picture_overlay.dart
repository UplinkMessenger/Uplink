import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import '../look/interaction_motion.dart';

import 'skeleton.dart' show SkeletonPicture;
import '../../analytics/analytics.dart';
import '../../art/app_icon.dart';
import '../../files/file_platform.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../platform_info.dart';
import '../../sms.dart' show Sms;
import '../common/common.dart';
import '../look/picture_light.dart';

/// Materialize the full picture only after a Copy or Save command.
Future<String> pictureFile(Uint8List bytes) async {
  // A browser has no files: the picture as an address of its own, which Save downloads (FilePlatform.save).
  if (Sms.browser) return Uri.dataFromBytes(bytes, mimeType: 'application/octet-stream').toString();
  final file = File('${Directory.systemTemp.path}${PlatformInfo.pathSeparator}uplink-picture-${bytes.length}-${bytes.hashCode}.${pictureEnding(bytes)}');
  if (!file.existsSync()) await file.writeAsBytes(bytes, flush: true);
  return file.path;
}

/// Browser file caches hold local blob or data URLs. A path supplied by the
/// cache must never turn into a request to a remote server.
ImageProvider? localPictureSource(String? path) {
  if (path == null) return null;
  if (!Sms.browser) return FileImage(File(path));
  if (path.startsWith('blob:') || path.startsWith('data:')) return NetworkImage(path);
  return null;
}

/// A picture over everything, full screen: on a dark ground, pinched or scrolled to zoom, a tap or Escape or the
/// cross to go back.
/// [thumb] shows at once while [file] comes ([coming]), so the picture is there the moment it is pressed. [more] is a
/// button at the top for what else can be done with it (Save, Share, its details), done once the overlay has gone. Beside it, Copy and Save (Download
/// on a computer) for the picture itself, wherever it was opened from (GMFB-92, Matt: "clicking should open fullscreen
/// and give us options to copy, download, etc"); [name] is what it is saved as. One smaller than [least] is drawn that
/// large, the window allowing: a profile picture, kept at a face's size (GMFB-170).
Future<void> showPictureOverlay(BuildContext context, {Uint8List? bytes, String? path, Future<String?>? coming, Uint8List? thumb, String? title, String? name, VoidCallback? more, double least = 0}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final motion = UiMotion.of(context);
  final box = context.findRenderObject();
  final overlay = navigator.overlay?.context.findRenderObject();
  // Some callers (e.g. profiles) pass the whole page's context. Use a
  // centered fade when there's no visible thumbnail to follow.
  Rect? origin;
  if (least == 0 && box is RenderBox && overlay is RenderBox && box.hasSize && overlay.hasSize && !box.size.isEmpty) {
    final bounds = Offset.zero & overlay.size;
    final thumbRect = (overlay.globalToLocal(box.localToGlobal(Offset.zero)) & box.size).intersect(bounds);
    if (!thumbRect.isEmpty && thumbRect.width < bounds.width * .95 && thumbRect.height < bounds.height * .95) {
      origin = thumbRect;
    }
  }
  return navigator.push(PageRouteBuilder<void>(
    opaque: false,
    barrierDismissible: true,
    barrierColor: const Color(0xF2000000),
    transitionDuration: motion.time(),
    reverseTransitionDuration: motion.time(140),
    pageBuilder: (context, _, _) => PictureOverlay(bytes: bytes, path: path, coming: coming, thumb: thumb, title: title, name: name, more: more, least: least, origin: origin),
    transitionsBuilder: (context, a, _, child) => FadeTransition(
      opacity: a.drive(CurveTween(curve: const Interval(0, .45, curve: Curves.easeOut))),
      child: child,
    ),
  ));
}

/// Move only the image. The delegate sees its fitted size after layout, so
/// a portrait image and a landscape thumbnail can share the same transition.
class _PictureFlight extends FlowDelegate {
  _PictureFlight(this.origin, this.animation, this.round) : super(repaint: animation);
  final Rect? origin;

  /// Kept free round the picture.
  final EdgeInsets round;
  final Animation<double> animation;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) => constraints.loosen().deflate(round);

  @override
  void paintChildren(FlowPaintingContext context) {
    final picture = context.getChildSize(0)!;
    if (picture.isEmpty) return;
    final source = origin;
    final p = Curves.easeOutCubic.transform(animation.value);
    final end = context.size.center(Offset.zero);
    final center = Offset.lerp(source?.center ?? end, end, p)!;
    final start = source == null ? .94 : applyBoxFit(BoxFit.contain, picture, source.size).destination.width / picture.width;
    final scale = start + (1 - start) * p;
    context.paintChild(0, transform: Matrix4.identity()
      ..translateByDouble(center.dx - picture.width * scale / 2, center.dy - picture.height * scale / 2, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1));
  }

  @override
  bool shouldRepaint(_PictureFlight old) => old.origin != origin || old.animation != animation;

  @override
  bool shouldRelayout(_PictureFlight old) => old.round != round;
}

/// The overlay's page ([showPictureOverlay] raises it): the picture from [bytes], or the file at [path] once there.
class PictureOverlay extends StatefulWidget implements UsagePage {
  const PictureOverlay({super.key, this.bytes, this.path, this.coming, this.thumb, this.title, this.name, this.more, this.least = 0, this.origin});
  final Rect? origin;
  final Uint8List? bytes;
  final String? path;
  final Future<String?>? coming;
  final Uint8List? thumb;
  final String? title;

  /// What the picture is saved as; else its title where that is a file's name, else "Picture" and the ending its bytes
  /// say.
  final String? name;
  final VoidCallback? more;

  /// The least the picture is drawn across and down, where the window has the room.
  final double least;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'picture';

  @override
  State<PictureOverlay> createState() => _PictureOverlayState();
}

class _PictureOverlayState extends State<PictureOverlay> {
  String? _path;
  bool _failed = false;

  /// Something of the picture is on the screen, small or whole: it gives its light from then on.
  bool _seen = false;
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _path = widget.path;
    final coming = widget.coming;
    if (_path == null && coming != null) {
      void finish(String? path) {
        if (!mounted) return;
        setState(() {
          _path = path;
          _failed = localPictureSource(path) == null;
        });
      }
      unawaited(coming.then(finish, onError: (_) => finish(null)));
    }
  }

  @override
  void dispose() {
    // The picture at its own size was decoded for this page alone (a row draws its own, decoded at the row's width,
    // which the cache keeps apart): let go of with the page, where Flutter's cache would keep it, some 49 MB for a
    // phone's photo, until 100 MB of newer pictures pushed it out. One a widget still draws stays that widget's. Each
    // of these sources is its own name in the cache.
    final source = widget.bytes != null ? MemoryImage(widget.bytes!) : localPictureSource(_path);
    if (source != null) PaintingBinding.instance.imageCache.evict(source, includeLive: false);
    _focus.dispose();
    super.dispose();
  }

  void _close() => Navigator.of(context).pop();

  /// The overlay goes and then [PictureOverlay.more] is done, from the page under it: what it opens (a circle's file's
  /// own page) opened behind the picture, once a press (GMFB-110, tintin: "it opens info behind image and you can spam
  /// that button").
  void _more() {
    final more = widget.more;
    if (more == null || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    _close();
    more();
  }

  /// The picture as a file, for Copy and Save: its own, or [PictureOverlay.bytes] written to a file of this run's.
  Future<String?> _file() async {
    if (_path != null) return _path;
    final bytes = widget.bytes;
    if (bytes == null) return null;
    return pictureFile(bytes);
  }

  /// What the picture is saved as.
  String get _name {
    final given = widget.name ?? widget.title;
    if (given != null && given.contains('.')) return given;
    final ending = widget.bytes != null ? pictureEnding(widget.bytes!) : pictureFileEnding(_path);
    return 'Picture.$ending';
  }

  Future<void> _copy() async {
    var done = false;
    try {
      final path = await _file();
      done = path != null && await FilePlatform.copyPicture(path, _name);
    } catch (_) {
      // Writing the temporary picture can fail before the clipboard opens.
    }
    if (mounted) toast(context, done ? 'Picture copied' : 'Couldn\'t copy the picture', tone: done ? GlacierToastTone.neutral : GlacierToastTone.danger);
  }

  Future<void> _save() async {
    try {
      final path = await _file();
      if (path == null) return;
      final ending = _name.split('.').last.toLowerCase();
      final said = await FilePlatform.save(path, _name, 'image/${ending == 'jpg' ? 'jpeg' : ending}');
      if (mounted && said != null) toast(context, said);
    } catch (_) {
      if (mounted) toast(context, 'Couldn\'t save the picture', tone: GlacierToastTone.danger);
    }
  }

  /// [child] is a frame of the picture itself.
  Widget _shows(Widget child) {
    if (!_seen) {
      _seen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
    return child;
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final thumb = widget.thumb;
    const loading = FractionallySizedBox(widthFactor: 0.9, child: AspectRatio(aspectRatio: 4 / 3, child: SkeletonPicture(radius: 12)));
    const unavailable = Tr("Can't show this picture here", style: TextStyle(color: Color(0xE6FFFFFF)));
    final small = thumb == null ? null : Image.memory(thumb, fit: BoxFit.contain, filterQuality: FilterQuality.medium,
      frameBuilder: (_, child, frame, _) => frame == null ? loading : _shows(child),
      errorBuilder: (_, _, _) => unavailable);
    final ImageProvider? source = widget.bytes != null ? MemoryImage(widget.bytes!) : localPictureSource(_path);
    final shown = source == null ? small ?? (_failed ? unavailable : loading) : Image(
      image: source, fit: BoxFit.contain,
      frameBuilder: (_, child, frame, _) => frame == null ? small ?? loading : _shows(child),
      errorBuilder: (_, _, _) => small ?? unavailable,
    );
    // On a computer some of the dark is left on every side, for the picture's light. A phone's screen is all picture.
    final window = MediaQuery.sizeOf(context), round = window.width < 900 ? EdgeInsets.zero : EdgeInsets.symmetric(horizontal: 56, vertical: window.height < 600 ? 24 : 56);
    // Copy and Save once the picture itself is here, not its small stand-in.
    final have = source != null;
    return Focus(
      focusNode: _focus,
      autofocus: true,
      // Escape is taken here: passed on, the app's own Escape then closed what was under the picture too (a profile).
      onKeyEvent: (_, e) {
        if (e.logicalKey != LogicalKeyboardKey.escape) return KeyEventResult.ignored;
        if (e is KeyDownEvent && (ModalRoute.of(context)?.isCurrent ?? true)) _close();
        return KeyEventResult.handled;
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _close,
        onSecondaryTap: () => showChoices(context, choices: [
          if (have && FilePlatform.canCopyPicture) Choice('Copy image', Lucide.copy, _copy),
          if (have && FilePlatform.canSave) Choice('Save image', Lucide.download, _save),
          if (widget.more != null) Choice('More', Lucide.ellipsis, _more),
          Choice('Close', Lucide.x, _close),
        ]),
        child: Stack(children: [
          Positioned.fill(
            child: InteractiveViewer(
              key: const ValueKey('picture-overlay'),
              maxScale: 6,
              child: Flow(
                delegate: _PictureFlight(widget.origin, ModalRoute.of(context)?.animation ?? kAlwaysCompleteAnimation, round),
                children: [Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
                  // From its small stand-in where there is one: the same colours, and here already.
                  if (_seen) Positioned.fill(child: PictureLight(bytes: thumb ?? widget.bytes, path: _path)),
                  ConstrainedBox(constraints: BoxConstraints(minWidth: widget.least, minHeight: widget.least), child: shown),
                  if (small != null && !have && !_failed && widget.coming != null) const GhostSpinner(size: 24),
                ])],
              ),
            ),
          ),
          PositionedDirectional(
            top: pad.top + 8,
            start: 8,
            end: 8,
            child: Row(children: [
              Expanded(
                child: Text(
                  widget.title ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: pageText(context.tokens, context.tokens.fontSize('md'), weight: 'semibold', color: const Color(0xE6FFFFFF)),
                ),
              ),
              if (have && FilePlatform.canCopyPicture) IconTap(key: const ValueKey('picture-overlay-copy'), icon: Lucide.copy, label: 'Copy', color: const Color(0xFFFFFFFF), onPressed: () => unawaited(_copy())),
              if (have && FilePlatform.canSave) IconTap(key: const ValueKey('picture-overlay-save'), icon: Lucide.download, label: FilePlatform.canShare && !PlatformInfo.isMacOS ? 'Save' : 'Download', color: const Color(0xFFFFFFFF), onPressed: () => unawaited(_save())),
              if (widget.more != null) IconTap(key: const ValueKey('picture-overlay-more'), icon: Lucide.ellipsis, label: 'More', color: const Color(0xFFFFFFFF), onPressed: _more),
              IconTap(key: const ValueKey('picture-overlay-close'), icon: Lucide.x, label: 'Close', color: const Color(0xFFFFFFFF), onPressed: _close),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// The ending a picture's [bytes] say it has: png, gif, webp or heic by their first bytes, else jpg.
String pictureEnding(Uint8List bytes) {
  bool starts(List<int> sig, [int at = 0]) => bytes.length >= at + sig.length && [for (var i = 0; i < sig.length; i++) bytes[at + i] == sig[i]].every((b) => b);
  if (starts(const [0x89, 0x50, 0x4E, 0x47])) return 'png';
  if (starts(const [0x47, 0x49, 0x46, 0x38])) return 'gif';
  if (starts(const [0x52, 0x49, 0x46, 0x46]) && starts(const [0x57, 0x45, 0x42, 0x50], 8)) return 'webp';
  if (starts(const [0x66, 0x74, 0x79, 0x70], 4) && (starts(const [0x68, 0x65, 0x69], 8) || starts(const [0x6D, 0x69, 0x66, 0x31], 8))) return 'heic';
  return 'jpg';
}

/// A cache filename may have no extension at all.
String pictureFileEnding(String? path) {
  final suffix = path?.split('.').last.toLowerCase();
  return switch (suffix) {
    'png' || 'gif' || 'webp' || 'heic' || 'jpeg' || 'avif' => suffix!,
    _ => 'jpg',
  };
}
