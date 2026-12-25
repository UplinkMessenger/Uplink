/// A circle's face and the marks of its spaces' kinds.
///
/// A circle wears one of the app's hues (lib/kit/settings_css.dart `data-hue`, settled into each look by app.css) and
/// a Lucide icon, or its own small picture. A space's kind has one mark everywhere: headphones for chat and voice, a
/// speech bubble for texting, a folder for files.
library;

import 'dart:convert';
import 'dart:ui' as ui;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../circles/circle.dart';
import '../../files/files_store.dart';
import '../../kit/settings_kit.dart';
import '../../sms.dart' show Sms;
import '../../voice/voice.dart';
import '../look/decorative_motion.dart';
import '../dialup/bevel.dart';
import '../look/interaction_motion.dart';
import '../chat/skeleton.dart' show SkeletonPicture;

/// The icons offered when a circle is made or changed, by Lucide's name, as a grid of 24: people, making, places,
/// moods. Names are kept in the manifest, so a name once offered keeps drawing ([circleIconOf]).
final circleIcons = <String, LucideIcon>{
  'users': Lucide.users,
  'ghost': Lucide.ghost,
  'sparkles': Lucide.sparkles,
  'smile': LucideMore.smile,
  'book': Lucide.book,
  'graduation-cap': Lucide.graduationCap,
  'code': Lucide.code,
  'terminal': Lucide.terminal,
  'palette': Lucide.palette,
  'film': Lucide.film,
  'music': LucideMore.music,
  'headphones': LucideMore.headphones,
  'rocket': LucideMore.rocket,
  'flame': Lucide.flame,
  'sun': Lucide.sun,
  'snowflake': Lucide.snowflake,
  'waves': Lucide.waves,
  'compass': Lucide.compass,
  'globe': Lucide.globe,
  'bird': LucideMore.bird,
  'utensils': LucideMore.utensils,
  'lightbulb': Lucide.lightbulb,
  'flask-conical': Lucide.flaskConical,
  'crown': Lucide.crown,
};

/// Icons offered by an earlier build, still drawn for the circles that chose them.
final _olderCircleIcons = <String, LucideIcon>{
  'circle': Lucide.circle,
  'image': Lucide.image,
  'message-circle': LucideMore.messageCircle,
};

/// A circle's icon by name; one from a newer build that this one doesn't draw shows as [Lucide.users].
LucideIcon circleIconOf(String name) => circleIcons[name] ?? _olderCircleIcons[name] ?? Lucide.all[name] ?? Lucide.users;

/// A space's kind in a word or three, as the new-space cards name it.
/// The kinds of space offered where one is made or changed: all of them, but for Files in a browser whose build has
/// no Files spaces (Sms.filesHere), and an open space in a browser: it is a call to walk around in, and a browser has
/// no calls yet (Sms.callsHere).
List<SpaceKind> get spaceKindsOffered => [
      for (final k in SpaceKind.values)
        if (!(k == SpaceKind.files && !Sms.filesHere) && !(k == SpaceKind.open && Sms.browser)) k,
    ];

String spaceKindTitle(SpaceKind kind) => switch (kind) {
      SpaceKind.voice => 'Chat & voice',
      SpaceKind.text => 'Text',
      SpaceKind.files => 'Files',
      SpaceKind.open => 'Open space',
    };

/// What a space of [kind] is for, in a line.
String spaceKindBlurb(SpaceKind kind) => switch (kind) {
      SpaceKind.voice => 'A chat with a call anyone can hop into',
      SpaceKind.text => 'Just messages, no call',
      SpaceKind.files => 'Share files and pictures, with a chat beside them',
      SpaceKind.open => 'A room you walk around in: hear who is near you',
    };

/// A space's mark for its kind.
LucideIcon spaceKindIcon(SpaceKind kind) => switch (kind) {
      SpaceKind.voice => LucideMore.headphones,
      SpaceKind.text => Lucide.messageSquare,
      SpaceKind.files => Lucide.folder,
      SpaceKind.open => Lucide.compass,
    };

/// How many pixels across a picture is, read from its first bytes: a PNG's or a JPEG's (what a circle's stand-in is);
/// null for anything else.
int? pictureWidthOf(Uint8List b) {
  // A PNG: its signature, then its header's width.
  if (b.length >= 24 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) return (b[16] << 24) | (b[17] << 16) | (b[18] << 8) | b[19];
  // A JPEG: its first start-of-frame (C0 to CF, but for C4, C8 and CC) says how tall, then how wide.
  if (b.length >= 4 && b[0] == 0xFF && b[1] == 0xD8) {
    var i = 2;
    while (i + 8 < b.length) {
      if (b[i] != 0xFF) {
        i++;
        continue;
      }
      final m = b[i + 1];
      if (m == 0xFF) {
        i++;
      } else if (m == 0x01 || (m >= 0xD0 && m <= 0xD9)) {
        i += 2;
      } else if (m >= 0xC0 && m <= 0xCF && m != 0xC4 && m != 0xC8 && m != 0xCC) {
        return (b[i + 7] << 8) | b[i + 8];
      } else {
        i += 2 + ((b[i + 2] << 8) | b[i + 3]);
      }
    }
  }
  return null;
}

/// Full Circle pictures share Flutter's image cache by file ID and decode size.
/// FilesStore combines concurrent requests for the same file across sizes.
class CircleFulls extends ImageProvider<String> {
  const CircleFulls(this.circle, this.file);
  final Circle circle;
  final SpaceFile file;

  /// Where a stand-in's own size can't be read, a face this many pixels across or fewer is drawn from it. Until
  /// 0.12.64 this was the rule for every face, whatever its stand-in: a stand-in is 256 pixels across at best, but
  /// one that had to shrink to fit its circle's manifest is 128, 72 or fewer, and a face of 152 pixels (the 76 points
  /// of a circle's settings on a computer) was drawn from that.
  static const fullFrom = 160;

  /// The files of those that could not be brought down. One is asked for again as a face of it is next drawn.
  static final Set<String> _missed = {};

  /// Whether [circle]'s is on this device after all, where it could not be brought down: a face drawn now has it.
  static bool cameAfterAll(Circle circle) {
    final file = _missed.isEmpty ? null : SpaceFile.fromJson(circle.pictureFile, by: circle.manifest.by ?? '');
    return file != null && _missed.contains(file.id) && FilesStore.instance.cached(file) != null;
  }

  @override
  Future<String> obtainKey(ImageConfiguration configuration) => SynchronousFuture('circle-face:${file.id}');

  @override
  ImageStreamCompleter loadImage(String key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final store = FilesStore.instance;
    final String path;
    try {
      path = await store.fetch(circle.bannerChannel, file);
    } catch (_) {
      _missed.add(file.id);
      rethrow;
    }
    if (!store.browser) return decode(await ui.ImmutableBuffer.fromFilePath(path));
    final bytes = await HeldFiles.bytes(path);
    if (bytes == null) throw StateError('Circle picture is no longer in the tab');
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }
}

/// A circle's face: its picture, or its icon on a wash of its colour; filled with the colour when [selected]. Round,
/// as its name says, and drawn in [hue] through the app's hue tokens, so each look settles it into its own page.
class CircleFace extends StatelessWidget {
  const CircleFace({super.key, required this.hue, required this.icon, this.picture, this.circle, this.size = 44, this.selected = false, this.playAnimation, this.semanticLabel, this.ringed = true});

  /// Drawn for [circle].
  factory CircleFace.of(Circle circle, {Key? key, double size = 44, bool selected = false, bool? playAnimation, bool ringed = true}) =>
      CircleFace(key: key, hue: circle.hue, icon: circle.icon, picture: circle.picture, circle: circle, size: size, selected: selected, playAnimation: playAnimation, semanticLabel: circle.name, ringed: ringed);

  final String hue;
  final String icon;

  /// Its picture's stand-in (base64), as the circle's manifest carries it; null for a face that wears its icon.
  final String? picture;

  /// The circle it is the face of, where it is one's: a face drawn large is drawn from its full picture
  /// ([CircleFulls]) once that is on this device.
  final Circle? circle;
  final double size;
  final bool selected;

  /// Small list and rail pictures already have a static manifest preview.
  /// Only request the animated original during interaction or in a large view.
  final bool? playAnimation;
  final String? semanticLabel;

  /// Chosen, it wears a ring of its colour at its edge. Not in the rail, which draws its own halo round it a little
  /// apart.
  final bool ringed;

  static final Map<String, Uint8List?> _pictures = {};
  static final Map<String, int?> _widths = {};

  /// The last few pictures drawn, decoded: kept to 32, the oldest let go, as each change of a circle's picture would
  /// otherwise add one (of up to 24 KB) for as long as the app runs.
  static Uint8List? _bytes(String b64) {
    if (_pictures.containsKey(b64)) {
      final got = _pictures.remove(b64);
      return _pictures[b64] = got;
    }
    Uint8List? got;
    try {
      got = base64.decode(b64);
    } catch (_) {}
    if (_pictures.length >= 32) {
      final oldest = _pictures.keys.first;
      _pictures.remove(oldest);
      _widths.remove(oldest);
    }
    return _pictures[b64] = got;
  }

  /// How many pixels across a face can be drawn from the stand-in [b64] and still be sharp: as many as the stand-in
  /// has ([CircleFulls.fullFrom] where that can't be read). A face drawn larger asks for the circle's full picture.
  static double sharpTo(String b64) {
    final bytes = _bytes(b64);
    final width = bytes == null ? null : (_widths.containsKey(b64) ? _widths[b64] : (_widths[b64] = pictureWidthOf(bytes)));
    return (width == null || width <= 0 ? CircleFulls.fullFrom : width).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final pixels = size * (MediaQuery.maybeDevicePixelRatioOf(context) ?? 1);
    final c = circle;
    final metadata = c?.pictureFile;
    if (c == null || picture == null || metadata == null || !Sms.filesHere) return _face(context, null);
    final name = metadata['n'];
    final animated = name is String && const {'apng', 'gif', 'webp'}.contains(FileKind.endingOf(name));
    if (animated) {
      if (!(playAnimation ?? size >= 64) || !TickerMode.valuesOf(context).enabled || UiMotion.of(context) == UiMotion.off) {
        return _face(context, null);
      }
    } else if (pixels <= sharpTo(picture!)) {
      return _face(context, null);
    }
    final file = SpaceFile.fromJson(metadata, by: c.manifest.by ?? '');
    if (file == null || file.size > 32 * 1024 * 1024) return _face(context, null);
    final face = _face(context, ResizeImage.resizeIfNeeded(pixels.ceil(), null, CircleFulls(c, file)));
    return animated ? DecorativeMotion(child: face) : face;
  }

  Widget _face(BuildContext context, ImageProvider? full) => Semantics(
        label: semanticLabel,
        image: true,
        child: GlacierScope(
          classes: const {'circle-face'},
          attrs: {'hue': hue},
          child: Builder(builder: (context) {
            final t = context.tokens;
            final bevel = isBevelChrome(t);
            // A look that draws its faces square (`--app-face-shape: square`: Uplink Admin's blueprint).
            final square = circleFaceSquare(t);
            final bytes = picture == null ? null : _bytes(picture!);
            final colour = settingsHue(t);
            // The picture: the full one where it is here, decoded at the size it is drawn, with the stand-in under any
            // trouble reading it; else the stand-in.
            Widget pictured(Uint8List standIn, {FilterQuality quality = FilterQuality.low, required Widget Function() none}) {
              final small = Image.memory(standIn, frameBuilder: SkeletonPicture.sized(size, size), width: size, height: size, fit: BoxFit.cover, gaplessPlayback: true, filterQuality: quality, errorBuilder: (_, _, _) => none());
              if (full == null) return small;
              return Image(image: full, frameBuilder: (_, child, frame, _) => frame == null ? small : child, width: size, height: size, fit: BoxFit.cover, gaplessPlayback: true, filterQuality: FilterQuality.medium, errorBuilder: (_, _, _) => small);
            }

            // A picture fills the round itself: clipped to it, a little zoomed so no edge of a square picture shows, with
            // nothing of the circle's colour behind it to show round its rim. Chosen,
            // its ring is drawn over it.
            if (bytes != null && !bevel) {
              return SizedBox.square(
                dimension: size,
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(shape: square ? BoxShape.rectangle : BoxShape.circle, border: selected && ringed ? Border.all(color: colour, width: 2) : null),
                  child: square
                      ? ClipRect(child: pictured(bytes, quality: FilterQuality.medium, none: () => ColoredBox(color: settingsHueWash(t), child: Center(child: _icon(t, colour, bevel)))))
                      : ClipOval(
                          child: Transform.scale(
                            scale: 1.08,
                            child: pictured(bytes, quality: FilterQuality.medium, none: () => ColoredBox(color: settingsHueWash(t), child: Center(child: _icon(t, colour, bevel)))),
                          ),
                        ),
                ),
              );
            }
            return Container(
              width: size,
              height: size,
              alignment: Alignment.center,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                shape: square ? BoxShape.rectangle : BoxShape.circle,
                // Dial-Up's faces are plain: ink on the well, a ring round them.
                color: bevel ? null : (selected ? colour : settingsHueWash(t)),
                border: bevel || (selected && ringed) ? Border.all(color: bevel ? DialupColors.of(t).dark : colour, width: bevel ? 1 : 2) : null,
              ),
              child: bytes != null ? pictured(bytes, none: () => _icon(t, colour, bevel)) : _icon(t, colour, bevel),
            );
          }),
        ),
      );

  Widget _icon(Tokens t, Color colour, bool bevel) => AppIcon(circleIconOf(icon), size: size * 0.48, color: selected && !bevel ? t.color('glacier-bg') : colour, wash: !selected);
}

/// Whether the look draws circles' faces square (`--app-face-shape: square`), as Uplink Admin's blueprint does.
bool circleFaceSquare(Tokens t) => t.raw('app-face-shape')?.trim() == 'square';

/// A space's kind mark in a small round of its colour: voice green, texting blue, files amber (the app's hues).
class SpaceKindBadge extends StatelessWidget {
  const SpaceKindBadge({super.key, required this.kind, this.size = 28, this.live = false});
  final SpaceKind kind;
  final double size;

  /// Someone is in its call now.
  final bool live;

  /// The name of the app hue a kind is drawn in.
  static String hueOf(SpaceKind kind) => switch (kind) {
        SpaceKind.voice => 'green',
        SpaceKind.text => 'blue',
        SpaceKind.files => 'amber',
        SpaceKind.open => 'purple',
      };

  @override
  Widget build(BuildContext context) => GlacierScope(
        attrs: {'hue': hueOf(kind)},
        child: Builder(builder: (context) {
          final t = context.tokens;
          final bevel = isBevelChrome(t);
          // Dial-Up settles every hue into black: there the kind keeps a colour of the era's sixteen (green, navy,
          // olive; their bright twins on Runestone's dark stone), so voice, texting and files still read apart.
          final colour = bevel ? Color(switch (kind) {
            SpaceKind.voice => t.isDark ? 0xFF00FF00 : 0xFF008000,
            SpaceKind.text => t.isDark ? 0xFF8080FF : 0xFF000080,
            SpaceKind.files => t.isDark ? 0xFFFFFF00 : 0xFF808000,
            SpaceKind.open => t.isDark ? 0xFFFF80FF : 0xFF800080,
          }) : settingsHue(t);
          return Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bevel ? null : (live ? colour : settingsHueWash(t)),
              borderRadius: BorderRadius.circular(bevel || circleFaceSquare(t) ? 0 : size * 0.32),
            ),
            child: AppIcon(spaceKindIcon(kind), size: size * 0.56, color: live && !bevel ? t.color('glacier-bg') : colour, wash: !live),
          );
        }),
      );
}

/// A small mark for a page's title bar ([GhostPage.titleLeading]): [child] in every look but Dial-Up, whose navy title
/// bar sinks a mark drawn in a hue or in black; there it is [icon] alone in the title bar's own ink.
class TitleBarMark extends StatelessWidget {
  const TitleBarMark({super.key, required this.icon, required this.child, this.size = 18});
  final LucideIcon icon;
  final Widget child;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (!isBevelChrome(t)) return child;
    return SizedBox.square(dimension: size, child: Center(child: AppIcon(icon, size: size * 0.86, color: DialupColors.of(t).titlebarInk, wash: false)));
  }
}
