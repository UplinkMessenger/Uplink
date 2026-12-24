/// Files, GIFs, stickers and voice messages in a space's chat: who may send them, and how they are drawn.
///
/// - **Who may.** Whoever may write in the space ([HangoutRoom.mayWrite]: its roster's Send messages) and, in a circle,
///   whose circle roles let them write; a file needs the circle's Share files too ([spaceMayAttach]), a sticker only
///   writing. A Files space's own Add files is for its list, which a chat's files never go in.
/// - **Coming in.** A picture shows its small picture at once (it came in the message) and, where it is no bigger than
///   [autoFetchMost], brings the file itself down as it is drawn and shows that (a GIF moving); a tap opens it whole.
///   A video shows its frame with Play and opens in the app's player, played as it comes down; a voice message or any
///   other file has a chip with its name and size. Text files also show a short preview.
/// - **Going out.** [SpaceOutgoing]: the message as it will be, its pictures from the disk, with how far it has got,
///   or why it stopped and a try again.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data' show Uint8List;
import 'dart:math' as math;

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'media_menu.dart';
import 'motion/motion.dart';

import '../art/app_icon.dart';
import '../appearance/backgrounds.dart';
import '../circles/circles.dart' show Circles, CirclePerm;
import '../files/files_store.dart';
import '../kit/picture_decode.dart' show fittedPicture;
import '../kit/settings_type.dart';
import '../platform_info.dart';
import '../stickers.dart';
import '../voice/hangout.dart';
import '../voice/voice.dart' show VoiceChannel;
import '../kit/semantic_colors.dart';
import '../sms.dart' show Sms;
import 'chat_text_file.dart';
import 'common.dart';
import 'boned.dart';
import 'skeleton.dart' show SkeletonPicture;
import 'picture_overlay.dart';
import 'photo_stack.dart';
import '../files/ui/file_badge.dart';
import '../files/ui/file_preview.dart' show openSpaceFile;
import 'space_voice.dart';
import 'voice.dart' show voiceClock, voiceWidth;
import 'voice_strands.dart';

/// Whether this device may write in [room]'s chat, or in [thread] where given (a feed's members comment there and
/// nowhere else: HangoutRoom.mayWriteIn): the space's roster, and in a circle its roles (CirclePerm.write).
bool spaceMayWrite(HangoutRoom room, {Circles? circles, String? thread}) => room.mayWriteIn(thread) && (circles ?? Circles.instance).allows(room.channel, CirclePerm.write);

/// Whether this device may send files in [room]'s chat (or [thread]): whoever may write there, and in a circle whose
/// roles let them share files (CirclePerm.files, on for everyone unless the owner took it off).
bool spaceMayAttach(HangoutRoom room, {Circles? circles, String? thread}) => spaceMayWrite(room, circles: circles, thread: thread) && (circles ?? Circles.instance).allows(room.channel, CirclePerm.files);

/// A picture no bigger than this comes down by itself as it is drawn; a bigger one waits for a tap.
const autoFetchMost = 12 << 20;

/// Whether [f] is a picture the app draws itself: not an SVG, and a HEIC only where this device reads one (an Android
/// phone, an iPhone, a Mac: [FileKind.drawsAsPicture]). It was never a HEIC, so one was a file's chip in every chat and
/// "Open with" on its page, on the phones that took it (GMFB-60).
bool drawsPicture(SpaceFile f) => FileKind.drawsAsPicture(f.name, f.mime);

/// Pictures share a stack. Videos keep their play buttons and other files their chips.
class SpaceChatFiles extends StatelessWidget {
  const SpaceChatFiles({super.key, required this.channel, required this.message, required this.maxWidth, required this.ground, required this.ink, this.mine = false, this.store, this.rim, this.room});
  final VoiceChannel channel;
  final HangoutMessage message;

  /// Your own: laid against the right, as your bubbles are.
  final bool mine;
  final double maxWidth;

  /// The bubble's colours, for a file's chip.
  final Color ground, ink;
  final Border? rim;
  final FilesStore? store;

  /// The room it is in, where whoever draws it has one: a voice message is heard in the light of who said it.
  final HangoutRoom? room;

  @override
  Widget build(BuildContext context) {
    // A page in a browser keeps no files and opens none yet (Files is not in a page: lib/web/app.dart): each file is
    // shown as what it is, a picture by the small picture that came in the message, and says where it opens.
    if (Sms.browser) return SpaceFilesNotHere(message: message, mine: mine, maxWidth: maxWidth, ground: ground, ink: ink, rim: rim);
    final t = context.tokens;
    final s = store ?? FilesStore.instance;
    // Generated stickers travel as regular sealed pictures for older clients.
    if (message.files.length == 1 && message.text.isEmpty) {
      final f = message.files.single;
      final match = RegExp(r'^ghost-sticker-mcp-(reaction|sticker)-[a-f0-9]{24}\.png$').firstMatch(f.name);
      if (match != null && drawsPicture(f)) {
        final side = math.min(maxWidth, t.lenOf(match[1] == 'reaction' ? '4rem' : '9rem'));
        return _Picture(channel: channel, file: f, store: s, width: side, height: side, radius: BorderRadius.zero, fit: BoxFit.contain);
      }
    }
    final pictures = <SpaceFile>[], videos = <SpaceFile>[], others = <SpaceFile>[];
    for (final f in message.files) {
      (drawsPicture(f) ? pictures : f.kind == FileKind.video ? videos : others).add(f);
    }
    final gap = t.space(1);
    final round = BorderRadius.circular(lookCorner(t, '1rem', most: 1));
    final width = math.min(maxWidth, t.lenOf('17rem'));
    return Column(crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (pictures.isNotEmpty)
        PhotoStack(
          key: ValueKey(message.id),
          maxWidth: maxWidth,
          photos: [
            for (final f in pictures)
              ChatPhoto(
                name: pictures.length > 1 || f.width > 0 ? f.name : null,
                width: f.width, height: f.height,
                preview: f.thumb == null ? null : MemoryImage(f.thumb!),
                build: (size, fit) => _Picture(channel: channel, file: f, store: s, width: size.width, height: size.height, radius: BorderRadius.zero, fit: fit),
              ),
          ],
        ),
      if (videos.isNotEmpty)
        Padding(
          padding: EdgeInsets.only(top: pictures.isEmpty ? 0 : gap),
          child: SizedBox(width: width, child: Wrap(spacing: gap, runSpacing: gap, children: [
            for (final f in videos)
              _Picture(channel: channel, file: f, store: s, width: videos.length == 1 ? width : (width - gap) / 2,
                height: videos.length == 1 ? _heightOf(f, width) : (width - gap) / 2, radius: round),
          ])),
        ),
      for (final f in others)
        Padding(
          padding: EdgeInsets.only(top: pictures.isEmpty && videos.isEmpty && f == others.first ? 0 : gap),
          child: message.voice ? SpaceVoice(
            key: ValueKey('space-voice-${message.id}'), channel: channel, message: message, store: s, room: room, ground: ground, ink: ink, rim: rim, radius: round,
            width: math.min(maxWidth, voiceWidth(t)), open: () => openSpaceFile(context, channel, f, store: s, chat: true),
          ) : _FileChip(channel: channel, file: f, store: s, mine: mine, ground: ground, ink: ink, rim: rim, maxWidth: maxWidth),
        ),
    ]);
  }

  /// A video's frame, kept between half and one and a third of its width.
  static double _heightOf(SpaceFile f, double width) => f.width > 0 && f.height > 0 ? (width * f.height / f.width).clamp(width * 0.5, width * 1.34) : width * 0.75;
}

/// What a page in a browser shows of a message's files ([SpaceChatFiles]): a picture or video by the small picture
/// that came in the message, where it did, and every file as a chip with its mark, name and size, saying it opens on a
/// phone or a computer. Nothing is fetched or looked for on a disk, and a press says the same.
class SpaceFilesNotHere extends StatelessWidget {
  const SpaceFilesNotHere({super.key, required this.message, required this.maxWidth, required this.ground, required this.ink, this.mine = false, this.rim});
  final HangoutMessage message;
  final bool mine;
  final double maxWidth;
  final Color ground, ink;
  final Border? rim;

  static const words = 'Files can\'t be opened in a browser yet. This one opens in Uplink on a phone or a computer.';

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final width = math.min(maxWidth, t.lenOf('17rem'));
    final round = BorderRadius.circular(lookCorner(t, '1rem', most: 1));
    final pictures = message.files.where((f) => drawsPicture(f) && f.thumb != null).toList();
    return Column(crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (pictures.isNotEmpty)
        PhotoStack(key: ValueKey(message.id), maxWidth: maxWidth, photos: [
          for (final f in pictures)
            ChatPhoto(
              name: pictures.length > 1 ? f.name : null,
              width: f.width, height: f.height, preview: MemoryImage(f.thumb!),
              build: (size, fit) => GlacierPressable(
                semanticLabel: '${f.name}. Opens on a phone or a computer',
                onPressed: () => toast(context, words),
                builder: (context, state) => Image.memory(f.thumb!, width: size.width, height: size.height, fit: fit,
                  frameBuilder: SkeletonPicture.sized(size.width, size.height), errorBuilder: (_, _, _) => FileBadge(kind: f.kind, size: 36)),
              ),
            ),
        ]),
      for (final f in message.files)
        Padding(
          padding: EdgeInsets.only(top: pictures.isEmpty && f == message.files.first ? 0 : t.space(1)),
          child: GlacierPressable(
            key: ValueKey('space-file-not-here-${f.id}'),
            onPressed: () => toast(context, words),
            semanticLabel: '${message.voice ? 'Voice message' : f.name}, ${fileSize(f.size)}. Opens on a phone or a computer',
            builder: (context, state) => ConstrainedBox(
              constraints: BoxConstraints(maxWidth: width),
              child: Container(
                decoration: BoxDecoration(color: ground, border: rim, borderRadius: round),
                clipBehavior: Clip.antiAlias,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                  if (f.kind == FileKind.video && f.thumb != null)
                    Image.memory(f.thumb!, frameBuilder: SkeletonPicture.sized(width, SpaceChatFiles._heightOf(f, width)), width: width, height: SpaceChatFiles._heightOf(f, width), fit: BoxFit.cover, gaplessPlayback: true, filterQuality: FilterQuality.medium, errorBuilder: (_, _, _) => const SizedBox.shrink()),
                  Padding(
                    padding: EdgeInsets.all(t.space(2)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      FileBadge(kind: f.kind, size: 36),
                      SizedBox(width: t.space(2)),
                      Flexible(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                          Text(message.voice ? 'Voice message' : f.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink)),
                          Text('${fileSize(f.size)} · opens on a phone or a computer', maxLines: 2, style: pageText(t, t.fontSize('xs'), color: ink.withValues(alpha: 0.7))),
                        ]),
                      ),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        ),
    ]);
  }
}

/// A picture, GIF or video in a message: its small picture at once, the file itself once it is here (a picture brought
/// down as it is drawn, where small enough), and a tap that opens it.
class _Picture extends StatefulWidget {
  const _Picture({required this.channel, required this.file, required this.store, required this.width, required this.height, required this.radius, this.fit = BoxFit.cover});
  final BoxFit fit;
  final VoiceChannel channel;
  final SpaceFile file;
  final FilesStore store;
  final double width, height;
  final BorderRadius radius;

  @override
  State<_Picture> createState() => _PictureState();
}

class _PictureState extends State<_Picture> {
  String? _path;

  @override
  void initState() {
    super.initState();
    _bring();
  }

  @override
  void didUpdateWidget(_Picture old) {
    super.didUpdateWidget(old);
    if (old.file.id != widget.file.id) {
      _path = null;
      _coming = false;
      _bring();
    }
  }

  /// It is being brought down now.
  bool _coming = false;

  /// The picture's file: from the store's cache if it is there, else brought down, unless it is over [autoFetchMost].
  void _bring() {
    final f = widget.file;
    if (!drawsPicture(f) || Boned.within(context)) return;
    _path = widget.store.cached(f);
    if (_path != null || f.size > autoFetchMost) return;
    // Brought down once and kept (FilesStore's cache): every later drawing has it from the disk. Out of reach, the small
    // picture stands, and a tap tries again in the preview.
    _coming = true;
    unawaited(widget.store.fetch(widget.channel, f).then((p) {
      if (mounted && widget.file.id == f.id) {
        setState(() {
          _path = p;
          _coming = false;
        });
      }
    }, onError: (Object _) {
      if (mounted && widget.file.id == f.id) setState(() => _coming = false);
    }));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final f = widget.file;
    if (Boned.within(context)) return BoneWhole(child: SizedBox(width: widget.width, height: widget.height));
    final px = (widget.width * MediaQuery.devicePixelRatioOf(context)).round().clamp(64, 2048);
    final thumb = f.thumb;
    final small = thumb == null && _coming
        ? const SkeletonPicture()
        : thumb == null
        ? Container(color: t.color('app-paper-2'), alignment: Alignment.center, child: FileBadge(kind: f.kind, size: math.min(48, widget.width * 0.4)))
        : Image.memory(thumb, frameBuilder: SkeletonPicture.frame, width: widget.width, height: widget.height, fit: widget.fit, gaplessPlayback: true, filterQuality: FilterQuality.medium, errorBuilder: (_, _, _) => Center(child: FileBadge(kind: f.kind, size: 36)));
    final source = localPictureSource(_path);
    final picture = source == null ? small : Image(
      image: fittedPicture(source, px, PhotoStack.decodeHeight(context, Size(widget.width, widget.height), widget.fit)),
      width: widget.width, height: widget.height, fit: widget.fit,
      frameBuilder: (context, child, frame, _) => frame != null ? child : thumb != null ? small : const SkeletonPicture(),
      errorBuilder: (_, _, _) => small,
    );
    final video = f.kind == FileKind.video;
    void open() {
      if (video) return openSpaceFile(context, widget.channel, f, store: widget.store, chat: true);
      final have = _path ?? widget.store.cached(f);
      unawaited(showPictureOverlay(
        context,
        path: have,
        coming: have == null ? widget.store.fetch(widget.channel, f) : null,
        thumb: f.thumb,
        title: f.name,
        more: () => openSpaceFile(context, widget.channel, f, store: widget.store, chat: true),
      ));
    }
    return Semantics(
      button: true,
      label: '${video ? 'Video' : 'Picture'} ${f.name}, ${fileSize(f.size)}',
      excludeSemantics: true,
      child: HoverTarget(child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // A picture or GIF full screen over everything, the chat under it; a video in the player, as before. The …
        // has the file's own page (Save, Share).
        onTap: open,
        onSecondaryTap: () => mediaMenu(context, name: f.name, mime: f.mime, picture: !video, playable: video,
          open: open, local: _path ?? widget.store.cached(f), resolve: () => widget.store.fetch(widget.channel, f)),
        child: ClipRRect(
          borderRadius: widget.radius,
          child: SizedBox(
            width: widget.width,
            height: widget.height,
            child: Stack(fit: StackFit.expand, children: [
              picture,
              if (video)
                Center(
                  child: Container(
                    key: const ValueKey('space-chat-play'),
                    width: 44,
                    height: 44,
                    decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0x8C000000)),
                    child: const Center(child: AppIcon(Lucide.play, size: 20, color: Color(0xFFFFFFFF))),
                  ),
                ),
            ]),
          ),
        ),
      )),
    );
  }
}

/// A file that isn't drawn as a picture: its mark, name and size in a chip of the bubble's colours.
class _FileChip extends StatelessWidget {
  const _FileChip({required this.channel, required this.file, required this.store, required this.mine, required this.ground, required this.ink, required this.maxWidth, this.rim});
  final VoiceChannel channel;
  final SpaceFile file;
  final FilesStore store;
  final bool mine;
  final Color ground, ink;
  final Border? rim;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final f = file;
    final text = ChatTextKind.of(f.name, f.mime);
    return MenuTarget(
      open: () => mediaMenu(context, name: f.name, mime: f.mime, local: store.cached(f),
        playable: f.kind == FileKind.audio, resolve: () => store.fetch(channel, f),
        open: () => openSpaceFile(context, channel, f, store: store, chat: true)),
      child: text != null ? ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: ChatTextFile(
          key: ValueKey((store, f.id)), name: f.name, kind: text, mime: f.mime, size: f.size,
          local: store.cached(f), held: store.browser, received: !mine, resolve: () => store.fetch(channel, f),
        ),
      ) : GlacierPressable(
        onPressed: () => openSpaceFile(context, channel, f, store: store, chat: true),
        semanticLabel: '${f.name}, ${fileSize(f.size)}. Open',
        builder: (context, state) => ConstrainedBox(
          constraints: BoxConstraints(maxWidth: math.min(maxWidth, t.lenOf('17rem'))),
          child: Container(
            padding: EdgeInsets.all(t.space(2)),
            decoration: BoxDecoration(color: ground, border: rim, borderRadius: BorderRadius.circular(lookCorner(t, '1rem', most: 1))),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              FileBadge(kind: f.kind, size: 36),
              SizedBox(width: t.space(2)),
              Flexible(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink)),
                  Text('${f.kind.label} · ${fileSize(f.size)}', maxLines: 1, style: pageText(t, t.fontSize('xs'), color: ink.withValues(alpha: 0.7))),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// A sticker sent by its name, drawn from the app's own copy: as a conversation of texts draws one, small and on the
/// page with no bubble. One this app doesn't carry (a pack newer than it) says "Sticker".
class SpaceSticker extends StatelessWidget {
  const SpaceSticker({super.key, required this.name, required this.side});
  final String name;
  final double side;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (Boned.within(context)) return BoneWhole(child: SizedBox.square(dimension: side));
    return FutureBuilder<Map<String, String>>(
      future: stickerAssets,
      builder: (context, snap) {
        final asset = snap.data?[name];
        return SizedBox(
          width: side,
          height: side,
          child: asset != null
              ? stickerTarget(context,
                  name: '$name.${asset.split('.').last}',
                  bytes: () async => Uint8List.sublistView(await rootBundle.load(asset)),
                  child: Image.asset(asset, frameBuilder: SkeletonPicture.frame, fit: BoxFit.contain, cacheWidth: (side * MediaQuery.devicePixelRatioOf(context)).round(), gaplessPlayback: true, filterQuality: FilterQuality.medium, semanticLabel: 'Sticker'),
                )
              : snap.connectionState == ConnectionState.done
              ? Center(child: Text('Sticker', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))))
              : SkeletonPicture(radius: t.radius('lg')),
        );
      },
    );
  }
}

/// A message on its way: its pictures from this device and its files' chips, its words, and under them how far it has
/// got or, where it stopped, why, with Try again and Don't send.
class SpaceOutgoing extends StatelessWidget {
  const SpaceOutgoing({super.key, required this.message, required this.maxWidth, required this.ground, required this.ink, required this.onRetry, required this.onDiscard, this.rim});
  final OutgoingMessage message;
  final double maxWidth;
  final Color ground, ink;
  final Border? rim;
  final VoidCallback onRetry, onDiscard;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final o = message;
    final gap = t.space(1);
    final round = BorderRadius.circular(lookCorner(t, '1rem', most: 1));
    final width = math.min(maxWidth, t.lenOf('17rem'));
    final pictures = o.files.where((f) => f.kind == FileKind.image).toList();
    final videos = o.files.where((f) => f.kind == FileKind.video).toList();
    final others = o.files.where((f) => f.kind != FileKind.image && f.kind != FileKind.video);
    final videoWidth = videos.length == 1 ? width : (width - gap) / 2;
    final waiting = o.files.map((f) => f.waiting).whereType<String>().firstOrNull;
    final why = o.error ?? o.files.map((f) => f.error).whereType<String>().firstOrNull;
    final pct = (o.progress * 100).round();
    return MenuTarget(open: !o.failed && o.text.isEmpty ? null : () => showChoices(context, choices: [
      if (o.text.isNotEmpty) copyChoice('Copy', o.text),
      if (o.failed && o.retryable) Choice('Try again', Lucide.rotateCw, onRetry),
      if (o.failed) Choice('Don’t send', Lucide.x, onDiscard, danger: true),
    ]), child: Opacity(
      opacity: o.failed ? 1 : 0.85,
      child: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
        if (pictures.isNotEmpty)
          PhotoStack(key: ValueKey(o.id), maxWidth: maxWidth, photos: [
            for (final f in pictures)
              ChatPhoto(
                name: f.name, width: f.file?.width ?? 0, height: f.file?.height ?? 0,
                preview: ResizeImage(FileImage(File(f.path)), width: 384),
                build: (size, fit) => Image(
                  image: fittedPicture(FileImage(File(f.path)), (size.width * MediaQuery.devicePixelRatioOf(context)).round().clamp(64, 2048), PhotoStack.decodeHeight(context, size, fit)),
                  frameBuilder: SkeletonPicture.sized(size.width, size.height), width: size.width, height: size.height, fit: fit,
                  errorBuilder: (_, _, _) => Center(child: FileBadge(kind: f.kind, size: 40))),
              ),
          ]),
        if (videos.isNotEmpty)
          SizedBox(width: width, child: Wrap(alignment: WrapAlignment.end, spacing: gap, runSpacing: gap, children: [
            for (final f in videos)
              Container(
                width: videoWidth, height: videos.length == 1 ? width * .75 : videoWidth,
                alignment: Alignment.center, decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: round),
                child: FileBadge(kind: f.kind, size: 40),
              ),
          ])),
        for (final f in others)
          Padding(
            padding: EdgeInsets.only(top: gap),
            child: Container(
              constraints: BoxConstraints(maxWidth: o.voice ? math.min(maxWidth, voiceWidth(t)) : width),
              padding: EdgeInsets.all(t.space(2)),
              decoration: BoxDecoration(color: ground, border: rim, borderRadius: round),
              child: o.voice && o.shape != null ? Row(children: [
                Container(
                  width: 36, height: 36, alignment: Alignment.center,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: ink.withValues(alpha: 0.14)),
                  child: AppIcon(Lucide.mic, size: 16, color: ink, wash: false),
                ),
                SizedBox(width: t.space(2)),
                Expanded(child: SizedBox(height: t.lenOf('2.25rem'), child: VoiceStrands(shape: o.shape!, through: 0, ink: ink, colour: ink))),
                SizedBox(width: t.space(3)),
                Text(voiceClock(o.shape!.length), semanticsLabel: 'Voice message', style: pageText(t, t.fontSize('sm'), weight: 'medium', color: ink)),
                SizedBox(width: t.space(1)),
              ]) : Row(mainAxisSize: MainAxisSize.min, children: [
                FileBadge(kind: f.kind, size: 36),
                SizedBox(width: t.space(2)),
                Flexible(child: Text(o.voice ? 'Voice message' : f.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink))),
              ]),
            ),
          ),
        if (o.text.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: gap),
            child: Container(
              constraints: BoxConstraints(maxWidth: maxWidth),
              padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
              decoration: BoxDecoration(color: ground, border: rim, borderRadius: round),
              child: Text(o.text, style: pageText(t, t.fontSize('md'), color: ink, height: 1.3)),
            ),
          ),
        SizedBox(height: gap),
        if (!o.failed)
          SizedBox(
            width: math.min(width, t.lenOf('10rem')),
            child: GlacierProgressBar(value: o.progress * 100, indeterminate: waiting != null || pct == 0, ariaLabel: 'Sending'),
          ),
        Padding(
          padding: EdgeInsetsDirectional.only(top: 2, end: t.space(1)),
          child: o.failed
              ? Row(mainAxisSize: MainAxisSize.min, children: [
                  Flexible(child: Text('Not sent: ${why ?? 'it stopped'}', maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.end, style: pageText(t, t.fontSize('xs'), color: t.danger))),
                  if (o.retryable) ...[SizedBox(width: t.space(1)), _Link(label: 'Try again', onPressed: onRetry, key: const ValueKey('space-outgoing-retry'))],
                  SizedBox(width: t.space(1)),
                  _Link(label: 'Don\'t send', onPressed: onDiscard),
                ])
              : Text(waiting != null ? 'Waiting: $waiting' : (pct == 0 ? 'Sending…' : 'Sending · $pct%'), style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
        ),
      ]),
    ));
  }
}

/// Words to press under a message that has not gone: "Try again", "Don't send".
class _Link extends StatelessWidget {
  const _Link({super.key, required this.label, required this.onPressed});
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GlacierPressable(
      onPressed: onPressed,
      semanticLabel: label,
      builder: (context, state) => Padding(
        padding: EdgeInsets.symmetric(vertical: t.space(1)),
        child: Text(label, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-accent'))
            .copyWith(decoration: state.focused ? TextDecoration.underline : null)),
      ),
    );
  }
}

/// The files chosen to go with the next message, over the composer, each with a way to take it off.
class SpacePickedStrip extends StatelessWidget {
  const SpacePickedStrip({super.key, required this.files, required this.onRemove});
  final List<({String path, bool owned})> files;
  final ValueChanged<({String path, bool owned})> onRemove;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final side = t.lenOf('4rem');
    return SizedBox(
      height: side + t.space(2),
      child: SingleChildScrollView(scrollDirection: Axis.horizontal, padding: EdgeInsetsDirectional.only(bottom: t.space(2), start: t.space(1)), child: Comings(axis: Axis.horizontal, cross: CrossAxisAlignment.start, children: [
        for (final p in files)
          KeyedSubtree(key: ValueKey(p.path), child: draftAttachment(context, p.path, () => onRemove(p), Padding(
              padding: EdgeInsetsDirectional.only(end: t.space(2)),
              child: Builder(builder: (context) {
                final name = p.path.split(PlatformInfo.pathSeparator).last.split('/').last;
                final kind = FileKind.of(name, FileKind.mimeOf(name));
                return Stack(children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(t.radius('md')),
                    child: kind == FileKind.image
                        ? Image.file(File(p.path), frameBuilder: SkeletonPicture.sized(side, side), width: side, height: side, fit: BoxFit.cover, cacheWidth: (side * MediaQuery.devicePixelRatioOf(context)).round(), errorBuilder: (_, _, _) => _named(t, side, kind, name))
                        : _named(t, side, kind, name),
                  ),
                  PositionedDirectional(top: 0, end: 0, child: IconTap(icon: Lucide.x, label: 'Take off $name', size: 14, box: t.lenOf('1.5rem'), onPressed: () => onRemove(p))),
                ]);
              }),
            ))),
      ])),
    );
  }

  /// A square for a file that is not drawn as a picture: its kind's badge over its name.
  Widget _named(Tokens t, double side, FileKind kind, String name) => Container(
        width: side,
        height: side,
        color: t.color('app-paper-2'),
        padding: EdgeInsets.all(t.space(1)),
        alignment: Alignment.center,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          FileBadge(kind: kind, size: 24),
          Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
        ]),
      );
}
