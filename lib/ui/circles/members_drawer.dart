/// Circle and space members share the invitation panel's layout. Add people
/// closes the members panel before opening the invite form.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../motion/fold.dart' show FoldMark;
import '../../analytics/analytics.dart';
import '../../art/app_icon.dart';
import '../../circles/circles.dart';
import '../../friends/buddies.dart';
import '../../kit/graphite.dart';
import '../../me/me.dart';
import '../../me/pictures.dart' show ProfilePictures;
import '../../me/verified_numbers.dart' show VerifiedNumbers;
import '../../kit/semantic_colors.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../voice/channels.dart' show Voice;
import '../common/boned.dart';
import '../command_palette/command_palette.dart' show ChatSearch;
import '../shell/shell.dart' show AppShell;
import '../common/common.dart' show Avatar, GhostPage, IconTap, MenuTarget, panelAlignment, showPanel;
import '../dialup/bevel.dart';
import '../people/verified_badge.dart';
import '../shell/drawer_head.dart';
import '../name_tags/name_tags.dart' show NameTag, nameplateStyle;
import '../chat/flat_line.dart' show pictureOfSpace;
import '../calls/hangout_screen.dart' show SpacePicture;
import '../shell/nav_bar.dart' show HoverTip;
import '../look/ripple_avatar.dart';
import '../space_designs/space_design.dart' show callLevels;
import '../calls/watched.dart';
import 'circle_face.dart';
import 'circle_invite.dart';
import 'circle_relays_ui.dart';
import 'new_circle.dart';
import '../motion/motion.dart';

/// Raises the members drawer over everything: [title] and [subtitle] at its top, then Add people, then [list] (a
/// scrollable that shrinks to what it holds, so a short list makes a short drawer). [onAddPeople] is what Add people
/// opens once the drawer has gone; null leaves the button out (a group's space, which nobody is invited into).
/// [mayAdd] false shows it greyed, for someone the space does not let invite.
Future<void> showMembersDrawer(
  BuildContext context, {
  required String title,
  String? subtitle,
  Widget? face,
  required WidgetBuilder list,
  VoidCallback? onAddPeople,
  bool mayAdd = true,
}) {
  return showPanel<void>(context, (_) => MembersDrawer(title: title, subtitle: subtitle, face: face, list: list, onAddPeople: onAddPeople, mayAdd: mayAdd));
}

/// A circle's members in the drawer: its owner, its admins and everyone seen in it, Add people opening the circle's
/// invite drawer.
Future<void> showCircleMembers(BuildContext context, Circle c) => showMembersDrawer(
      context,
      title: 'Members',
      subtitle: c.name,
      face: CircleFace.of(c, size: 40),
      list: (_) => CircleMembersList(seed: c.seed),
      onAddPeople: () => showCircleInvite(context, c),
    );

/// The drawer itself.
class MembersDrawer extends StatelessWidget implements UsagePage {
  const MembersDrawer({super.key, required this.title, this.subtitle, this.face, required this.list, this.onAddPeople, this.mayAdd = true});
  final String title;
  final String? subtitle;

  /// The circle's face beside the title, as the circle's invite drawer has it.
  final Widget? face;
  final WidgetBuilder list;
  final VoidCallback? onAddPeople;
  final bool mayAdd;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => Analytics.instance.named('drawer', title);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final pad = MediaQuery.paddingOf(context);
    // Above the keyboard while one is up, so a field in the drawer (Share feedback's) isn't under it.
    final foot = math.max(pad.bottom, MediaQuery.viewInsetsOf(context).bottom);
    final add = onAddPeople;
    return Align(
      alignment: panelAlignment(context),
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(t.space(3), 0, t.space(3), foot + t.space(3)),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: t.lenOf('30rem'), maxHeight: math.max(t.lenOf('12rem'), MediaQuery.sizeOf(context).height - pad.top - foot - t.space(8))),
          child: _Frame(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              // The invite drawer's own head (lib/ui/shell/drawer_head.dart): the same words in the same places.
              DrawerHead(title: title, subtitle: subtitle, face: face, closeKey: const ValueKey('members-close')),
              // Add people at the top: the drawer gives way to the invite drawer, raised from where this one was.
              if (add != null)
                Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(DrawerHead.gutter(t), t.space(2), DrawerHead.gutter(t), t.space(2)),
                  child: _AddPeopleButton(
                    onPressed: mayAdd
                        ? () {
                            Navigator.of(context).pop();
                            add();
                          }
                        : null,
                  ),
                ),
              Container(height: t.len('glacier-hairline'), color: t.color('app-rule')),
              Flexible(child: list(context)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Add people, as the invite drawer's Send button is drawn: the page's ink, round; Dial-Up's raised button that sinks
/// while pressed. Greyed where this device may not invite.
class _AddPeopleButton extends StatelessWidget {
  const _AddPeopleButton({required this.onPressed});
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final bevel = isBevelChrome(t);
    final off = onPressed == null;
    return GlacierPressable(
      key: const ValueKey('members-add-people'),
      onPressed: onPressed,
      semanticLabel: 'Add people',
      builder: (context, state) {
        final ink = bevel ? (off ? DialupColors.of(t).disabled : DialupColors.of(t).onChrome) : t.color(off ? 'app-ink-3' : 'app-paper');
        final words = Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          AppIcon(Lucide.userPlus, size: 16, wash: false, color: ink),
          SizedBox(width: t.space(2)),
          Text('Add people', style: pageText(t, t.fontSize('md'), weight: 'bold', color: ink)),
        ]);
        if (bevel) return Bevel(style: state.pressed && !off ? BevelStyle.sunken : BevelStyle.raised, padding: EdgeInsets.symmetric(vertical: t.space(3) - 2), child: words);
        return Container(
          padding: EdgeInsets.symmetric(vertical: t.space(3) - 2),
          decoration: BoxDecoration(color: t.color(off ? 'app-paper-3' : state.pressed ? 'app-ink-2' : 'app-ink'), borderRadius: BorderRadius.circular(t.radius('full'))),
          child: words,
        );
      },
    );
  }
}

/// The drawer's card: the page's raised paper, round-cornered; Dial-Up's square raised window, its list in the
/// window's white well as its other lists are.
class _Frame extends StatelessWidget {
  const _Frame({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (isBevelChrome(t)) return Bevel(child: child);
    return ClipRRect(borderRadius: BorderRadius.circular(t.radius('xl')), child: ColoredBox(color: t.color('app-paper-2'), child: child));
  }
}

/// Stable ids keep the disclosure state independent of the locale and of role renames.
typedef MemberGroup = ({String id, String title, List<CirclePerson> people});

/// Online people appear under their highest role. Everyone offline shares the last section.
/// Each section is alphabetical, including the owner among the admins.
List<MemberGroup> circleMemberGroups(List<CirclePerson> people) {
  final admins = <CirclePerson>[], members = <CirclePerson>[], offline = <CirclePerson>[];
  final roles = <String, List<CirclePerson>>{};
  for (final p in people) {
    if (!p.here) {
      offline.add(p);
    } else if (p.admin || p.owner) {
      admins.add(p);
    } else if (p.roleName case final name?) {
      (roles[p.roleId ?? name] ??= []).add(p);
    } else {
      members.add(p);
    }
  }
  MemberGroup group(String id, String title, List<CirclePerson> who) {
    who.sort((a, b) {
      final order = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return order != 0 ? order : a.id.compareTo(b.id);
    });
    return (id: id, title: title, people: who);
  }

  return [
    if (admins.isNotEmpty) group('admins', 'Admins'.t, admins),
    for (final e in roles.entries) group('role-${e.key}', e.value.first.roleName!, e.value),
    if (members.isNotEmpty) group('members', 'Members'.t, members),
    if (offline.isNotEmpty) group('offline', 'Offline'.t, offline),
  ];
}

String _memberStatus(CirclePerson p) {
  if (!p.here) return 'Offline'.t;
  if (p.voice case final call?) return 'In {space}'.tf({'space': ownWords(call.channel.name)});
  return p.status.isEmpty ? 'Online'.t : p.status;
}

/// Local roster filtering and the desktop palette search the same names, roles and presence.
List<String> memberSearchTerms(CirclePerson p) => [
  p.name,
  if (p.me) 'You'.t,
  if (p.here) 'Online'.t,
  if (p.owner) 'Owner'.t,
  if (p.admin || p.owner) ...['Admin'.t, 'Admins'.t],
  if (!p.admin && !p.owner && p.roleName == null) 'Members'.t,
  if (p.roleName != null) p.roleName!,
  p.status,
  _memberStatus(p),
];

/// A circle's people, shared by the compact drawer and the full-height aside.
/// Only the aside supplies a close action and needs its own toolbar.
class CircleMembersList extends StatelessWidget {
  const CircleMembersList({super.key, required this.seed, this.onClose, this.onAddPeople});
  final String seed;
  final VoidCallback? onClose, onAddPeople;

  @override
  Widget build(BuildContext context) {
    final circles = Circles.instance;
    return ListenableBuilder(
      // Messages and audio samples must not rebuild the roster.
      listenable: Listenable.merge([circles, Voice.instance.people, Me.instance]),
      builder: (context, _) {
        final c = circles.bySeed(seed);
        // On a new device the roster is inferred from greetings and
        // message authors. Don't sort it anew for each historical author.
        final loading = c != null && circles.loadingPeople(c);
        return _Roster(
          key: ValueKey(seed),
          circle: c,
          loading: loading,
          people: c == null || loading ? const [] : circlePeople(c, includeVoice: true),
          onClose: onClose,
          onAddPeople: onAddPeople,
        );
      },
    );
  }
}

class _Roster extends StatefulWidget {
  const _Roster({super.key, required this.circle, required this.people, required this.loading, this.onClose, this.onAddPeople});
  final Circle? circle;
  final bool loading;
  final List<CirclePerson> people;
  final VoidCallback? onClose, onAddPeople;

  @override
  State<_Roster> createState() => _RosterState();
}

class _RosterState extends State<_Roster> {
  static const _foldsUpTo = 40;
  final _closed = <String>{}, _closedResults = <String>{};
  String? _query;
  String get _term => _query?.trim().toLowerCase() ?? '';
  Set<String> get _folded => _term.isEmpty ? _closed : _closedResults;

  bool _matches(CirclePerson p, String term) => memberSearchTerms(p).any((s) => s.toLowerCase().contains(term));

  void _search(String? value) => setState(() {
    _query = value;
    _closedResults.clear();
  });

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = widget.circle;
    final close = widget.onClose;
    if (c == null) {
      return Column(mainAxisSize: MainAxisSize.min, children: [
        if (close != null) _MembersBar(count: 0, onClose: close),
        Padding(padding: EdgeInsets.all(t.space(6)), child: Text('You left this circle.'.t, textAlign: TextAlign.center)),
      ]);
    }

    final term = _term;
    final groups = circleMemberGroups(widget.people);
    // A member may inherit a name colour from another role. Headings use the role's own colour.
    final hues = {for (final role in c.manifest.roles) if (role.hue != circleRoleNoHue) 'role-${role.id}': role.hue};
    final items = <WidgetBuilder>[];
    final indexByKey = <Key, int>{};
    void add(WidgetBuilder build, {Key? key}) {
      if (key != null) indexByKey[key] = items.length;
      items.add(build);
    }
    if (widget.loading) {
      add((_) => const _LoadingMembers());
    } else if (term.isEmpty) {
      for (final ask in Circles.instance.adminAsksIn(c)) {
        final key = ValueKey('circle-admin-ask-${ask.now}');
        add((_) => _AdminAsk(key: key, ask: ask), key: key);
      }
      for (final offer in circleRelayOffers(c)) {
        add((_) => offer, key: offer.key);
      }
    }
    VoidCallback? openFirst;
    final order = <Object>[];
    var first = true;
    for (final g in groups) {
      final people = term.isEmpty || g.title.toLowerCase().contains(term)
          ? g.people
          : g.people.where((p) => _matches(p, term)).toList();
      if (people.isEmpty) continue;
      if (!first) {
        add((_) => Container(margin: const EdgeInsets.only(top: 6, bottom: 4), height: t.len('glacier-hairline'), color: t.color('app-rule')));
      }
      first = false;
      final closed = _folded.contains(g.id);
      // A role of ordinary size closes under its heading. One with hundreds is taken off the list, as each row costs.
      final folds = people.length <= _foldsUpTo;
      order.add('group ${g.id}');
      final headingKey = ValueKey(('heading', g.id));
      add((_) => GlideRow(key: headingKey, id: 'group ${g.id}', child: _MemberHeading(
        key: ValueKey('circle-member-group-${g.id}'),
        group: g,
        hue: hues[g.id],
        count: people.length,
        closed: closed,
        onToggle: () => setState(() {
          if (closed) {
            _folded.remove(g.id);
          } else {
            _folded.add(g.id);
          }
        }),
      )), key: headingKey);
      if (folds || !closed) {
        for (final p in people) {
          void open() => circlePersonMenu(context, c, p);
          openFirst ??= open;
          order.add(p.id);
          final key = ValueKey(('member', g.id, p.id));
          add((context) {
            void actions() => circleMemberActions(context, c, p);
            final background = close == null ? null : _asideColor(t);
            // Someone coming or going anywhere makes the roster anew: only a row it changes is drawn again. With it the mark
            // of a verified number (VerifiedBadge): yours as you have one, and anyone else's until it is known, as it is
            // asked for each time they are drawn.
            final verified = p.me ? VerifiedNumbers.instance.mine : (VerifiedNumbers.instance.knows(p.id) ? null : Object());
            // Named on the outside, which is where the list looks for a row that moved: one coming in made every row under
            // it anew (list34).
            Widget row() => GlideRow(id: p.id, child: DrawnFor(of: [p, c, t, background, verified, _micOf(p), ...CircleMemberFace.drawnFrom(p)], builder: (_) => MenuTarget(mouse: false, open: actions, child: CircleMemberRow(
              key: ValueKey('circle-member-${p.id}'),
              person: p,
              background: background,
              onPress: open,
              onMenu: actions,
            ))));
            return folds ? Unfold(key: key, from: Alignment.topCenter, rise: 0, child: closed ? null : row()) : KeyedSubtree(key: key, child: row());
          }, key: key);
        }
      }
    }
    if (!widget.loading && term.isEmpty) {
      for (final relay in circleRelayRows(context, c)) {
        add((_) => relay, key: relay.key);
      }
    } else if (!widget.loading && first) {
      add((_) => Padding(padding: EdgeInsets.all(t.space(5)), child: Text('Nothing found'.t, textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3')))));
    }
    // Someone who comes online goes from Offline up to their own group, and the rest make room. A search is another list.
    final list = GlideScope(
      group: (c.seed, term, widget.loading),
      order: order,
      child: ListView.builder(
        shrinkWrap: close == null,
        padding: const EdgeInsets.fromLTRB(10, 9, 10, 12),
        itemCount: items.length,
        findChildIndexCallback: (key) => indexByKey[key],
        itemBuilder: (context, i) => items[i](context),
      ),
    );
    if (close == null) return list;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _MembersBar(
        count: widget.loading ? null : widget.people.length,
        onClose: close,
        onAddPeople: widget.onAddPeople,
        searching: _query != null,
        onSearch: () {
          final shell = t.attrs['platform'] == 'desktop' ? AppShell.maybeOf(context) : null;
          if (shell == null) return _search(_query == null ? '' : null);
          shell.quickSwitch(search: ChatSearch.members(context, c));
        },
      ),
      if (_query != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
          child: GlacierSearchField(
            key: const ValueKey('members-search-field'),
            autoFocus: true,
            placeholder: 'Search members or roles'.t,
            value: _query,
            onValueChange: _search,
            onSubmitted: (_) => openFirst?.call(),
            onKeyDown: (event) {
              if (event.logicalKey != LogicalKeyboardKey.escape) return KeyEventResult.ignored;
              _search(null);
              return KeyEventResult.handled;
            },
          ),
        ),
      Expanded(child: list),
    ]);
  }
}

class _LoadingMembers extends StatelessWidget {
  const _LoadingMembers();

  @override
  Widget build(BuildContext context) => BonedList(
        label: 'Loading members…',
        count: 9,
        row: (context, i) {
          if (i == 0 || i == 4) {
            return _MemberHeading(
              group: (id: 'members', title: boneWords(9, i), people: const []),
              count: 4, closed: false, onToggle: null,
            );
          }
          return CircleMemberRow(person: CirclePerson(id: 'bone-$i', name: boneWords(12, i), here: i < 4), onPress: null);
        },
      );
}

class _MemberHeading extends StatelessWidget {
  const _MemberHeading({super.key, required this.group, this.hue, required this.count, required this.closed, required this.onToggle});
  final MemberGroup group;
  final String? hue;
  final int count;
  final bool closed;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final (icon, ink) = switch (group.id) {
      'admins' => (Lucide.shieldCheck, circleAdminInk(t)),
      'members' => (Lucide.users, t.color('app-ink-3')),
      'offline' => (Lucide.circleDashed, t.color('app-ink-3')),
      _ => (Lucide.tag, hue == null ? t.color('app-ink-2') : circleHueInk(t, hue!)),
    };
    final size = t.lenOf('0.75rem');
    return Semantics(
      expanded: !closed,
      child: GlacierPressable(
        onPressed: onToggle,
        builder: (context, state) => Container(
          margin: const EdgeInsets.symmetric(vertical: 1),
          constraints: BoxConstraints(minHeight: t.attrs['platform'] == 'desktop' ? 28 : 42),
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(
            color: state.pressed ? t.color('app-paper-3') : null,
            borderRadius: BorderRadius.circular(t.radius('md')),
          ),
          child: Row(children: [
            AppIcon(icon, size: 15, color: ink, wash: false),
            const SizedBox(width: 7),
            Expanded(child: Text(group.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, size, weight: 'semibold', color: ink))),
            const SizedBox(width: 4),
            RollText('$count', value: count, style: pageText(t, size, weight: 'medium', color: ink)),
            const SizedBox(width: 6),
            FoldMark(folded: closed, size: 14, color: ink),
          ]),
        ),
      ),
    );
  }
}

/// An admin of the circle who started over with new keys, as its owner sees it (Matt chose asking over doing it
/// automatically, 2026-12-05): the new keys are an ordinary member until Give admin role is pressed; Not now puts the
/// question away.
class _AdminAsk extends StatelessWidget {
  const _AdminAsk({super.key, required this.ask});
  final CircleAdminAsk ask;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final circles = Circles.instance;
    final name = circles.adminAskName(ask);
    Widget action(String key, String words, VoidCallback onPressed, {bool strong = false}) => GlacierPressable(
          key: ValueKey(key),
          onPressed: onPressed,
          semanticLabel: words,
          builder: (context, state) => Padding(
            padding: EdgeInsetsDirectional.fromSTEB(0, t.space(1), t.space(4), t.space(1)),
            child: Text(words, style: pageText(t, t.fontSize('sm'), weight: strong ? 'bold' : 'regular', color: t.color(state.pressed ? 'app-ink-3' : (strong ? 'app-ink' : 'app-ink-2')))
                .copyWith(decoration: state.focused ? TextDecoration.underline : null)),
          ),
        );
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(t.space(2), t.space(1), t.space(2), t.space(3)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('{name} started over with new keys. Give the new keys their admin role?'.tf({'name': ownWords(name.isEmpty ? 'Someone'.t : name)}), style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
        SizedBox(height: t.space(1)),
        Wrap(children: [
          action('circle-admin-ask-give', 'Give admin role'.t, () => unawaited(circles.giveAdminRole(ask)), strong: true),
          action('circle-admin-ask-later', 'Not now'.t, () => circles.dismissAdminAsk(ask)),
        ]),
      ]),
    );
  }
}

/// What the call this device is in says of [p]'s microphone, where they are in it: what [_VoiceMark] draws. Null
/// outside it, where only the room is known.
({ValueListenable<Map<String, double>> levels, bool deafened, bool muted})? _micOf(CirclePerson p) {
  final call = p.voice, s = Voice.instance.session;
  if (call == null || s == null || s.channel.room != call.channel.room) return null;
  final mine = call.id == 'me';
  return (levels: callLevels(s), deafened: mine && s.deafened, muted: mine ? s.muted : s.members[call.id]?.muted == true);
}

/// Only this mark listens to audio frames. The roster and pictures stay still
/// while someone speaks. Outside the joined call only the room is known.
class _VoiceMark extends StatelessWidget {
  const _VoiceMark(this.person);
  final CirclePerson person;

  @override
  Widget build(BuildContext context) {
    final call = person.voice!;
    final mic = _micOf(person);
    if (mic == null) return const SizedBox.shrink();
    final t = context.tokens;
    Widget mark(String state, String label, LucideIcon icon, {bool speaking = false}) => Semantics(
      label: label,
      child: HoverTip(
        message: label,
        end: Directionality.of(context) == TextDirection.ltr,
        child: SizedBox(
          width: 22,
          child: Center(child: AppIcon(icon, key: ValueKey('circle-member-$state-${person.id}'), size: speaking ? 20 : 16, color: speaking ? t.online : t.color('app-ink-3'), wash: false)),
        ),
      ),
    );
    if (mic.deafened) return mark('deafened', 'Deafened'.t, LucideMore.headphoneOff);
    if (mic.muted) return mark('muted', 'Muted'.t, LucideMore.micOff);
    return ValueListenableBuilder<Map<String, double>>(
      valueListenable: mic.levels,
      builder: (context, levels, _) => (levels[call.id] ?? 0) > RippleAvatar.talking
          ? mark('speaking', 'Speaking'.t, Lucide.audioLines, speaking: true)
          : mark('mic', 'Microphone'.t, Lucide.mic),
    );
  }
}

class CircleMemberRow extends StatelessWidget {
  const CircleMemberRow({super.key, required this.person, required this.onPress, this.background, this.onMenu});
  final VoidCallback? onMenu;
  final CirclePerson person;
  final VoidCallback? onPress;
  final Color? background;

  /// How tall a nameplate is drawn in a row, the room round it for its wings and the like included (GMFB-107).
  static const plateLine = 34.0;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final p = person;
    final face = t.lenOf('2.1875rem');
    final dot = Avatar.dotInListOn(face), dotAt = Avatar.dotAt(face, dot);
    final ground = background ?? t.color('app-paper-2');
    final bevel = isBevelChrome(t);
    final quiet = bevel ? DialupColors.of(t).inkSoft : t.color('app-ink-3');
    final roleInk = circleRoleInk(t, p);
    final ink = roleInk ?? (!p.here ? quiet : bevel ? DialupColors.of(t).ink : t.color('app-ink'));
    final status = _memberStatus(p);
    final statusIcon = p.voice != null ? LucideMore.headphones : p.here && p.status.isNotEmpty ? Lucide.messageSquare : null;
    return GlacierPressable(
      onPressed: onPress,
      onLongPress: onMenu ?? onPress,
      semanticLabel: [p.name, if (p.owner) 'Owner'.t, if (p.here && (p.voice != null || p.status.isNotEmpty)) 'Online'.t, status].join(', '),
      builder: (context, state) {
        final highlight = state.pressed ? t.color('app-paper-3') : null;
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 1),
          constraints: BoxConstraints(minHeight: p.here ? math.max(44, t.lenOf('3.125rem')) - 2 : 42),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(color: highlight, borderRadius: BorderRadius.circular(t.radius('md'))),
          child: Row(children: [
            SizedBox.square(
              dimension: face,
              child: Stack(clipBehavior: Clip.none, children: [
                ExcludeSemantics(
                  child: Boned.within(context)
                      ? BoneWhole.round(child: SizedBox.square(dimension: face))
                      : Opacity(opacity: p.here ? 1 : 0.77, child: CircleMemberFace(person: p, size: face)),
                ),
                PositionedDirectional(
                  end: dotAt,
                  bottom: dotAt,
                  child: Container(
                    key: ValueKey('circle-member-dot-${p.id}'),
                    width: dot,
                    height: dot,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: p.here ? t.online : quiet,
                      border: Border.all(color: highlight ?? ground, width: Avatar.dotEdge(dot)),
                    ),
                  ),
                ),
              ]),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: ExcludeSemantics(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Row(children: [
                    // Preserve each person's nameplate, including designs that extend above their name.
                    Flexible(
                      // The whole plate, wings and all, made to fit the name's line (GMFB-107, tintin: "nameplate is too far
                      // on the right and goes over text under it"): its box, with the room it keeps for what it draws round
                      // itself, no taller than [plateLine], so nothing of it hangs over what they say under it. Only ever
                      // made smaller to fit, never larger: a plate with nothing round it (brackets, a line under the name)
                      // was blown up to the whole line, twice a name's size.
                      child: p.nameplate.isNotEmpty && nameplateStyle(p.nameplate) != null
                          ? SizedBox(
                              // The line's full height only for a plate that draws past its box; one that keeps to the
                              // name's line sits as close over what they say as a name alone does.
                              height: NameTag.standsOutOf(p.nameplate) ? plateLine : null,
                              // Wings and the like reach past the plate's own box: half a plate above and below it is
                              // counted in, so they too stay in the line.
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: AlignmentDirectional.centerStart,
                                child: Padding(
                                  padding: EdgeInsets.symmetric(vertical: NameTag.standsOutOf(p.nameplate) ? NameTag.plateFor(t.fontSize('sm')) * 0.5 : 0),
                                  child: NameTag(p.name, key: ValueKey('circle-member-plate-${p.id}'), id: p.nameplate, textColor: roleInk, style: pageText(t, t.fontSize('sm'), weight: 'semibold')),
                                ),
                              ),
                            )
                          : Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.lenOf('0.875rem'), weight: 'semibold', color: ink, height: 1.35, tracking: -0.2)),
                    ),
                    if (p.owner)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(start: 5),
                        child: AppIcon(Lucide.crown, key: const ValueKey('circle-member-owner'), size: 15, color: t.pinned, wash: false),
                      ),
                    if (!Boned.within(context)) VerifiedBadge(id: p.id, me: p.me, size: 15),
                  ]),
                  if (p.here) ...[
                    const SizedBox(height: 1),
                    Row(children: [
                      if (statusIcon != null) ...[
                        AppIcon(statusIcon, size: 13, color: quiet, wash: false),
                        const SizedBox(width: 5),
                      ],
                      Expanded(child: Text(status, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.lenOf('0.75rem'), color: quiet, height: 1.33))),
                    ]),
                  ],
                ]),
              ),
            ),
            if (p.voice != null)
              Padding(padding: const EdgeInsetsDirectional.only(start: 6), child: _VoiceMark(p))
            else
              SizedBox.square(
                dimension: onMenu != null ? 28 : 15,
                child: state.hovered || state.focused
                    ? onMenu != null
                        ? IconTap(icon: Lucide.ellipsis, size: 16, box: 28, label: 'Actions for ${p.name}', onPressed: onMenu)
                        : AppIcon(Directionality.of(context) == TextDirection.rtl ? Lucide.chevronLeft : Lucide.chevronRight, size: 15, color: quiet, wash: false)
                    : null,
              ),
          ]),
        );
      },
    );
  }
}

/// A circle's members in an aside: a panel at the window's end, beside the chat on a wide window and over the page's
/// end on a phone, that stays while the circle is used and is closed by its own button or by Members again. The shell
/// holds it
/// (AppShellState.toggleCircleMembers); [onClose] puts it away and [onAddPeople] opens the circle's invite drawer.
class CircleMembersAside extends StatelessWidget {
  const CircleMembersAside({super.key, required this.seed, required this.onClose, this.onAddPeople});
  final String seed;
  final VoidCallback onClose;
  final VoidCallback? onAddPeople;

  /// How wide it is beside the chat.
  static double widthOf(Tokens t) => t.lenOf('16.75rem');

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final body = CircleMembersList(seed: seed, onClose: onClose, onAddPeople: onAddPeople);
    return Semantics(
      container: true,
      label: 'Members'.t,
      child: isBevelChrome(t)
          ? Bevel(child: body)
          : ColoredBox(key: const ValueKey('circle-members-aside'), color: _asideColor(t), child: body),
    );
  }
}

class _MembersBar extends StatelessWidget {
  const _MembersBar({required this.count, required this.onClose, this.onAddPeople, this.onSearch, this.searching = false});
  final int? count;
  final VoidCallback onClose;
  final VoidCallback? onAddPeople, onSearch;
  final bool searching;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final desktop = t.attrs['platform'] == 'desktop';
    final quiet = t.color('app-ink-3');
    Widget tap(String key, LucideIcon icon, String label, VoidCallback onPressed) => GlacierPressable(
      key: ValueKey(key),
      onPressed: onPressed,
      semanticLabel: label,
      builder: (context, state) => Container(
        width: desktop ? 32 : 44,
        height: desktop ? 32 : 44,
        decoration: BoxDecoration(color: state.pressed ? t.color('app-paper-3') : null, borderRadius: BorderRadius.circular(t.radius('md'))),
        alignment: Alignment.center,
        child: AppIcon(icon, size: 18, color: quiet, wash: false),
      ),
    );
    return Container(
      padding: EdgeInsetsDirectional.fromSTEB(16, MediaQuery.paddingOf(context).top, 8, 0),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(width: t.len('glacier-hairline'), color: t.color('app-rule')))),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: math.max(48, GhostPage.barOf(t))),
        child: Row(children: [
          Expanded(child: Row(children: [
            Flexible(child: Text('Members'.t, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.lenOf('1.0625rem'), weight: 'bold', tracking: -0.5))),
            const SizedBox(width: 7),
            bonedWhile(count == null, Container(
              key: const ValueKey('members-count'),
              decoration: BoxDecoration(color: t.graphite ? t.selection : t.color('app-paper-3'), borderRadius: BorderRadius.circular(t.radius('sm'))),
              padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 6),
              child: Text('${count ?? 12}', style: pageText(t, t.lenOf('0.75rem'), weight: 'semibold', color: quiet)),
            )),
          ])),
          if (onSearch != null) tap('members-search', searching ? Lucide.arrowLeft : Lucide.search, searching ? 'Back'.t : 'Search'.t, onSearch!),
          if (onAddPeople != null) tap('members-add-people', Lucide.userPlus, 'Add people'.t, onAddPeople!),
          tap('members-close', Lucide.x, 'Close'.t, onClose),
        ]),
      ),
    );
  }
}

/// A member's face in the list (GMFB-80: everyone was their initial): your own picture for you, a friend's as they
/// sent it, else theirs as this device keeps it, a space they are in now asked for it where they say they have one
/// (SpacePicture, as their messages there draw it); their initial where none is had.
class CircleMemberFace extends StatelessWidget {
  const CircleMemberFace({super.key, required this.person, required this.size});
  final CirclePerson person;
  final double size;

  /// What [p]'s face is drawn from besides what it follows by itself, for whoever draws it again only as this changes:
  /// the mark of the picture they say they have among it, and something new each time while that picture is still to
  /// come, since each look asks for it again where none was sent ([SpacePicture]).
  static List<Object?> drawnFrom(CirclePerson p) {
    final hash = p.me ? null : p.room?.present[p.id]?.pictureHash;
    final awaited = hash != null && hash.isNotEmpty && ProfilePictures.instance.of(p.id, hash: hash) == null && (Buddies.instance.byId(p.id)?.picture ?? '').isEmpty;
    return [p.id, p.name, p.me, p.room, hash, if (awaited) Object()];
  }

  @override
  Widget build(BuildContext context) {
    final p = person, room = p.room;
    Widget face(String? picture) => RippleAvatar(name: p.me ? youFaceName() : p.name, level: 0, size: size, child: pictureOfSpace(context, picture, size));
    // Drawn again as its own picture changes, not for anyone else's: each that comes is told to every face on the screen.
    if (p.me) return Told(listenable: Me.instance, of: () => (Me.instance.pictureSharp, youFaceName()), builder: (_, _) => face(Me.instance.pictureSharp));
    return Told(
      listenable: room == null ? Listenable.merge([ProfilePictures.instance, Buddies.instance]) : Buddies.instance,
      of: () => (friend: Buddies.instance.byId(p.id)?.picture ?? '', kept: room == null ? ProfilePictures.instance.of(p.id) : null),
      builder: (context, had) {
        if (had.friend.isNotEmpty) return face(had.friend);
        // Follows the pictures by itself, and asks the room for theirs.
        if (room != null) return SpacePicture(room: room, id: p.id, builder: (context, picture) => face(picture));
        return face(had.kept);
      },
    );
  }
}

Color _asideColor(Tokens t) => t.color(t.graphite ? 'app-graphite-aside' : t.isDark ? 'glacier-bg' : 'app-paper-2');
