import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../claude/assistant.dart';
import '../../claude/claude_network.dart' show ClaudeNetwork;
import '../../friends/buddies.dart' show Buddies;
import '../../inbox/inbox.dart' show InboxPresence;
import '../../kit/picture_decode.dart';
import '../../kit/settings_kit.dart';
import '../../platform_info.dart';
import '../../friends/presence.dart';
import '../../sms.dart';
import '../../standalone/chats.dart' show UsernameChats;
import '../calls/watched.dart' show Watched;
import 'boned.dart';
import '../dialup/dialup.dart';
import '../calls/watched.dart' show Told;
import 'assistant_badge.dart' show ClaudeFace;
import 'skeleton.dart' show SkeletonPicture;

/// The section colours of settings.css, one per person by their number, so a face keeps its colour everywhere.
const _hues = ['blue', 'purple', 'coral', 'green', 'amber', 'indigo', 'orange', 'cyan', 'rose', 'mint', 'magenta', 'slate'];

/// Counted in a debug build only, for a test that measures (test/files/perf_audit6_tokens_test.dart): how many times a
/// colour's name and a face's letters were worked out from the words.
@visibleForTesting
int debugHuesWorked = 0;
@visibleForTesting
int debugInitialsWorked = 0;

/// The colour's name for [address]: hashed from its last ten letters and digits, so a number written with or without
/// its spaces or country code's punctuation gets the same one.
String hueFor(String address) {
  final had = _hueKept[address];
  if (had != null) return had;
  if (_hueKept.length >= _mostKept) _hueKept.clear();
  return _hueKept[address] = _hueOf(address);
}

/// What [hueFor] and [initials] have answered, by the words they were asked: a face asks for both at every build, of
/// the same few people. No more than [_mostKept] of each.
final Map<String, String> _hueKept = <String, String>{}, _initialsKept = <String, String>{};
const int _mostKept = 1024;

String _hueOf(String address) {
  assert(() {
    debugHuesWorked++;
    return true;
  }());
  final digits = address.replaceAll(RegExp(r'[^0-9a-zA-Z]'), '');
  final key = digits.length > 10 ? digits.substring(digits.length - 10) : digits;
  var h = 0;
  for (final c in key.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return _hues[h % _hues.length];
}

/// Up to two capitals for a face: the first letters of the first and last words that start with a letter. Empty for
/// a bare number, which gets the person icon.
String initials(String label) {
  final had = _initialsKept[label];
  if (had != null) return had;
  if (_initialsKept.length >= _mostKept) _initialsKept.clear();
  return _initialsKept[label] = _initialsOf(label);
}

String _initialsOf(String label) {
  assert(() {
    debugInitialsWorked++;
    return true;
  }());
  final words = label.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty && RegExp(r'[A-Za-z]').hasMatch(w[0])).toList();
  if (words.isEmpty) return '';
  if (words.length == 1) return words[0][0].toUpperCase();
  return (words.first[0] + words.last[0]).toUpperCase();
}

/// A person's face: their contact photo, else their initials on their colour; a group is two faces overlapped.
class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.people, this.size = 44, this.presence = true, this.badge, this.badgeRing, this.inSidebar = false});
  final List<Person> people;
  final double size;

  /// A face in the list of conversations (the sidebar), whose mark of how someone is is [dotInSidebarOn], not [dotOn].
  final bool inSidebar;

  /// The mark of the network a conversation is on (inboxMark), at the face's bottom corner. Where the face also wears
  /// how someone is, the mark sits behind that dot, a sliver showing, and slides out beside it while the pointer is on
  /// the face.
  final Widget? badge;

  /// The colour round [badge], the ground it sits on (the row's fill); the page's where null.
  final Color? badgeRing;

  /// A dot on its corner while the one person it shows is online on a network that says so (Telegram's), wherever
  /// the face is drawn. Off for a face that is not someone's (a group's picture).
  final bool presence;

  /// How wide the mark of how someone is (online, away, busy) is on a face [face] across: a third smaller than the
  /// 0.45 of it, from 12 to 24, it was, so 0.3 of it, then a quarter. Both were too
  /// small, so 0.58 of it, with no least or most: the mark grows and shrinks with every face. Your own face at
  /// the rail's foot and on your profile card wear it at the same share (lib/ui/people/profile_bubble.dart); a circle's
  /// members list a little less ([dotInListOn]).
  static double dotOn(double face) => face * 0.58;

  /// The mark in a circle's members list, a little smaller than [dotOn], where a long column of them would otherwise
  /// speckle.
  static double dotInListOn(double face) => face * 0.36;

  /// The mark on a face in the list of conversations, smaller than [dotOn]: its faces are bigger than the members
  /// list's, so the same share read large there.
  static double dotInSidebarOn(double face) => face * 0.44;

  /// The mark on your own face at the rail's foot (lib/ui/people/profile_bubble.dart), well under [dotOn]: alone at the foot
  /// of a narrow column, the share a list's faces wear read as a second face. Near its own 14 of old on the rail's
  /// face.
  static double dotInRailOn(double face) => face * 0.36;

  /// The mark on the big face of a profile card (yours, from the rail's foot), a third of it at most (the same day,
  /// the same words): the share a list's small faces need is a disc half the face on a card's big one.
  static double dotOnProfile(double face) => face * 0.3;

  /// Where a mark of [dot] sits on a face [face] across: at its corner, a sixth of it over the edge.
  static double dotAt(double face, double dot) => face * 0.02 - dot / 6;

  /// How wide the ring of the page's colour round a mark is, so it reads as cut into the face: 0.18 of the mark, never
  /// under a pixel.
  static double dotEdge(double dot) => math.max(1.0, dot * 0.18);

  @override
  Widget build(BuildContext context) {
    final face = _face(context);
    if (!presence || people.length != 1 || people.first.address.isEmpty) {
      return badge == null ? face : _FaceMarks(size: size, face: face, badge: badge, ring: badgeRing, inSidebar: inSidebar);
    }
    final address = people.first.address;
    return Told(
      listenable: Presence.changes,
      of: () => _markOf(Presence.of(address)),
      builder: (context, mark) {
        if (mark == null && badge == null) return face;
        final shown = mark == null ? null : InboxPresence(network: mark.network, online: mark.online, busy: mark.busy, away: mark.away);
        return _FaceMarks(size: size, face: face, presence: shown, badge: badge, ring: badgeRing, inSidebar: inSidebar);
      },
    );
  }

  /// What is drawn of [p] on a face ([PresenceDot]): null for someone who is not here, whenever they last were.
  static ({String network, bool online, bool busy, bool away})? _markOf(InboxPresence? p) =>
      p != null && (p.online || p.busy || p.away) ? (network: p.network, online: p.online, busy: p.busy, away: p.away) : null;

  Widget _face(BuildContext context) {
    // Dial-Up: square, set into the page in a ring of the sunken bevel; a group is a picture of people in the first
    // person's colour, since overlapped squares read as a mistake and two halves of initials as one word.
    if (isBevelChrome(context.tokens)) {
      if (people.length > 1) {
        return DialupFace(
          size: size,
          child: GlacierScope(
            attrs: {'hue': hueFor(people.first.address)},
            child: Builder(builder: (context) {
              final t = context.tokens;
              return ColoredBox(color: settingsHueWash(t), child: Center(child: AppIcon(Lucide.users, size: size * 0.55, color: settingsHue(t))));
            }),
          ),
        );
      }
      return DialupFace(size: size, child: _Face(person: people.isEmpty ? const Person(address: '') : people.first, size: size, square: true));
    }
    if (people.length > 1) {
      final small = size * 0.68;
      return SizedBox.square(
        dimension: size,
        child: Stack(children: [
          PositionedDirectional(start: 0, top: 0, child: _Face(person: people[0], size: small)),
          PositionedDirectional(end: 0, bottom: 0, child: _Ringed(size: small, child: _Face(person: people[1], size: small))),
        ]),
      );
    }
    return _Face(person: people.isEmpty ? const Person(address: '') : people.first, size: size);
  }
}

/// A face in a ring of the page's colour, so the second face of a group stands clear of the one it overlaps.
class _Ringed extends StatelessWidget {
  const _Ringed({required this.size, required this.child});
  final double size;
  final Widget child;
  // The page's colour fills the ring too, so a face whose colour is see-through (initials on a hue wash) hides the face it overlaps.
  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(shape: BoxShape.circle, color: context.tokens.color('glacier-bg'), border: Border.all(color: context.tokens.color('glacier-bg'), width: 2)),
        child: child,
      );
}

/// One person's face: their photo (a file, a web address, or a contact photo asked of the phone), and until it is
/// there or where there is none, their initials or the person icon on their colour.

/// A face's marks at its bottom corner (the end side: right, or left where the app is drawn right to left): how someone
/// is ([PresenceDot]) and the network a conversation is on ([Avatar.badge]). With both, the network's mark sits behind
/// the dot, a sliver of it showing toward the start, and slides out beside it while the pointer is on the face.
class _FaceMarks extends StatefulWidget {
  const _FaceMarks({required this.size, required this.face, this.presence, this.badge, this.ring, this.inSidebar = false});
  final bool inSidebar;
  final double size;
  final Widget face;
  final InboxPresence? presence;
  final Widget? badge;
  final Color? ring;

  @override
  State<_FaceMarks> createState() => _FaceMarksState();
}

class _FaceMarksState extends State<_FaceMarks> {
  bool _over = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final p = widget.presence;
    // The dot's middle a little in from the face's corner, reaching past it by a sixth of itself.
    final dot = widget.inSidebar ? Avatar.dotInSidebarOn(widget.size) : Avatar.dotOn(widget.size), at = Avatar.dotAt(widget.size, dot);
    final both = p != null && widget.badge != null;
    final logo = widget.badge == null
        ? null
        : Container(
            key: const ValueKey('face-network-mark'),
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(shape: BoxShape.circle, color: widget.ring ?? t.color('glacier-bg')),
            child: widget.badge,
          );
    final stack = Stack(clipBehavior: Clip.none, children: [
      widget.face,
      if (logo != null)
        AnimatedPositionedDirectional(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          // Alone, where it always sat; behind the dot, moved toward the start by a third of the dot, or by all of it
          // and a little more while the pointer is on the face.
          end: both ? at + (_over ? dot + 2 : dot / 3) : -3,
          bottom: both ? at : -3,
          child: logo,
        ),
      if (p != null) PositionedDirectional(end: at, bottom: at, child: PresenceDot(presence: p, size: dot)),
    ]);
    if (!both) return stack;
    return MouseRegion(
      onEnter: (_) => setState(() => _over = true),
      onExit: (_) => setState(() => _over = false),
      child: stack,
    );
  }
}

class _Face extends StatelessWidget {
  const _Face({required this.person, required this.size, this.square = false});
  final Person person;
  final double size;

  /// Dial-Up's: square, to fill its frame (DialupFace).
  final bool square;

  @override
  Widget build(BuildContext context) {
    // The Claude chat's face, and Claude's in it (lib/claude/claude_network.dart): its own mark, not a "C".
    if (person.address == 'local:local') return ClaudeFace(size: size, square: square, assistant: Assistant.local);
    if (person.address == 'codex:codex') return ClaudeFace(size: size, square: square, assistant: Assistant.codex);
    if (person.address == ClaudeNetwork.address) return ClaudeFace(size: size, square: square);
    return GlacierScope(
      attrs: {'hue': hueFor(person.address)},
      child: Builder(builder: (context) {
        final t = context.tokens;
        final letters = initials(person.name ?? '');
        final fallback = Container(
          width: size,
          height: size,
          decoration: BoxDecoration(shape: square ? BoxShape.rectangle : BoxShape.circle, color: settingsHueWash(t)),
          alignment: Alignment.center,
          child: letters.isEmpty
              ? AppIcon(Lucide.userRound, size: size * 0.5, color: settingsHue(t))
              : Text(letters, style: pageText(t, size * 0.38, weight: 'semibold', color: settingsHue(t))),
        );
        if (person.photo == null || Boned.within(context)) return fallback;
        // A picture of a chat on another network (lib/inbox): a file Telegram brought down, or Bluesky's address.
        final photo = person.photo!;
        Widget clip(Widget child) => square ? ClipRect(child: child) : ClipOval(child: child);
        Widget display(ImageProvider provider) => clip(Image(
          image: ResizeImage.resizeIfNeeded(faceDecodeWidth(context, size), null, provider),
          width: size,
          height: size,
          fit: BoxFit.cover,
          frameBuilder: SkeletonPicture.sized(size, size),
          errorBuilder: (_, _, _) => fallback,
        ));

        if (photo.startsWith('/') || (PlatformInfo.isWindows && File(photo).isAbsolute)) {
          return display(FileImage(File(photo)));
        }
        if (photo.startsWith('https://')) return display(NetworkImage(photo));
        if (photo.startsWith(UsernameChats.photoPrefix)) {
          final id = photo.substring(UsernameChats.photoPrefix.length);
          String picture() => Buddies.instance.byId(id)?.picture ?? '';
          // Another, or none any more, comes with a word of the friends' alone: [photo] stays as it is, and nobody else
          // is told of it (lib/friends/buddies.dart, keep).
          return Watched(
            listenable: Buddies.instance,
            of: () => [picture()],
            builder: (context) {
              final now = picture(), bytes = now.isEmpty ? null : pictureBytes(now);
              return bytes == null ? fallback : display(MemoryImage(bytes));
            },
          );
        }
        return FutureBuilder<Uint8List?>(
          key: ValueKey(photo),
          future: Sms.instance.photo(photo),
          builder: (context, snap) {
            final bytes = snap.data;
            // Their picture is being read: the face's circle in bones, and their letters only where there is none.
            if (bytes == null) return snap.connectionState == ConnectionState.done ? fallback : clip(SizedBox.square(dimension: size, child: const SkeletonPicture()));
            return display(MemoryImage(bytes));
          },
        );
      }),
    );
  }
}

/// The mark on a face for how someone is (GMFB-34): green online, a red disc with a bar for Busy, a solid amber dot for
/// Away, each ringed in the page's colour.
class PresenceDot extends StatelessWidget {
  const PresenceDot({super.key, required this.presence, required this.size});
  final InboxPresence presence;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final p = presence;
    final ring = t.color('glacier-bg');
    final edge = Avatar.dotEdge(size);
    final (colour, label) = p.busy
        ? (const Color(0xFFED4245), 'Busy')
        : p.online
            ? (const Color(0xFF34C759), 'Online on ${p.network}')
            : (const Color(0xFFF0B232), 'Away');
    return Semantics(
      label: label,
      child: Container(
        key: ValueKey('presence-${p.busy ? 'busy' : p.online ? 'online' : 'away'}'),
        width: size,
        height: size,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(shape: BoxShape.circle, color: colour, border: Border.all(color: ring, width: edge)),
        child: p.busy
            ? Center(child: Container(width: size * 0.42, height: (size * 0.14).clamp(1.5, 3.0), decoration: BoxDecoration(color: ring, borderRadius: BorderRadius.circular(2))))
            : null,
      ),
    );
  }
}
