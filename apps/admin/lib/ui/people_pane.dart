import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/kit/settings_type.dart' show pageText;
import 'package:ghost_messaging/ui/circles/circle_face.dart' show CircleFace;
import 'package:ghost_messaging/ui/common.dart' show Choice, showChoices, toast;
import 'package:glacier/glacier.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/art/lucide.g.dart';

import '../admin_model.dart';
import 'admin_kit.dart';

/// Everyone in the circles looked after here, found by name or id: where each one is and as what, and kicking,
/// banning and unbanning them in one circle or every one at once. A circle keeps no list of members (holding its link
/// is being in it), so these are the people its spaces have seen, as Uplink's Members section lists them.
class PeoplePane extends StatefulWidget {
  const PeoplePane({super.key, required this.circles});
  final List<Circle> circles;

  @override
  State<PeoplePane> createState() => _PeoplePaneState();
}

class _PeoplePaneState extends State<PeoplePane> {
  String _query = '';
  String? _chosen;
  bool _bannedOnly = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final everyone = peopleOf(widget.circles);
    final shown = [for (final p in everyone) if (personMatches(p, _query) && (!_bannedOnly || p.bannedFrom.isNotEmpty)) p];
    final chosen = everyone.where((p) => p.id == _chosen).firstOrNull;
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        width: 360,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(t.space(5), t.space(6), t.space(4), t.space(3)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                const AdminDisc(Lucide.users, AdminHues.people, size: 40),
                SizedBox(width: t.space(3)),
                Expanded(child: Text('People', style: pageText(t, t.fontSize('xl'), weight: 'bold'))),
                AdminChip('${everyone.length}', hue: AdminHues.people),
              ]),
              SizedBox(height: t.space(4)),
              GlacierInput(
                key: const ValueKey('admin-people-find'),
                leadingIcon: AppIcon(Lucide.search, size: 16),
                placeholder: 'Find by name or id',
                ariaLabel: 'Find someone',
                onChange: (v) => setState(() => _query = v),
              ),
              SizedBox(height: t.space(3)),
              GlacierSegmentedControl(
                key: const ValueKey('admin-people-filter'),
                fullWidth: true,
                size: GlacierSegmentedSize.sm,
                value: _bannedOnly ? 'banned' : 'all',
                onValueChange: (v) => setState(() => _bannedOnly = v == 'banned'),
                options: const [GlacierSegmentedOption(value: 'all', label: Text('Everyone')), GlacierSegmentedOption(value: 'banned', label: Text('Banned'))],
              ),
            ]),
          ),
          Expanded(
            child: shown.isEmpty
                ? Padding(padding: EdgeInsets.all(t.space(5)), child: AdminNote(_query.isEmpty ? (_bannedOnly ? 'Nobody is banned from your circles.' : 'Nobody has been seen in your circles yet.') : 'No one matches "$_query".'))
                : ListView(
                    key: const ValueKey('admin-people-list'),
                    padding: EdgeInsetsDirectional.fromSTEB(t.space(3), 0, t.space(3), t.space(6)),
                    children: [for (final p in shown) _PersonRow(person: p, chosen: p.id == _chosen, onPressed: () => setState(() => _chosen = p.id))],
                  ),
          ),
        ]),
      ),
      Container(width: t.len('glacier-hairline'), color: t.color('app-rule')),
      Expanded(
        child: chosen == null
            ? Center(child: Padding(padding: EdgeInsets.all(t.space(6)), child: const AdminNote('Choose someone to see the circles they are in, their roles there, and to kick or ban them.', icon: Lucide.users)))
            : _PersonDetail(key: ValueKey('admin-person-${chosen.id}'), person: chosen),
      ),
    ]);
  }
}

/// A person's initial on a round, coloured by their id, as a stand-in for their picture.
class PersonDot extends StatelessWidget {
  const PersonDot({super.key, required this.id, required this.name, this.size = 34, this.here = false});
  final String id, name;
  final double size;
  final bool here;

  static const _hues = [Color(0xFF2F80ED), Color(0xFF1FA971), Color(0xFF8B5CF6), Color(0xFFE5673A), Color(0xFF0EA5B7), Color(0xFFE39B2F), Color(0xFFD6409F)];

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hue = _hues[id.codeUnits.fold(0, (n, c) => n + c) % _hues.length];
    final letter = name.isEmpty ? '?' : String.fromCharCode(name.runes.first).toUpperCase();
    return SizedBox(
      width: size,
      height: size,
      child: Stack(clipBehavior: Clip.none, children: [
        Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(shape: BoxShape.circle, color: hue.withValues(alpha: 0.18)),
          child: Text(letter, style: pageText(t, size * 0.42, weight: 'bold', color: hue)),
        ),
        if (here)
          PositionedDirectional(
            end: -1,
            bottom: -1,
            child: Container(width: size * 0.32, height: size * 0.32, decoration: BoxDecoration(color: AdminHues.online, shape: BoxShape.circle, border: Border.all(color: t.color('glacier-bg'), width: 2))),
          ),
      ]),
    );
  }
}

class _PersonRow extends StatelessWidget {
  const _PersonRow({required this.person, required this.chosen, required this.onPressed});
  final AdminPerson person;
  final bool chosen;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final p = person;
    final where = [for (final m in p.memberships) m.circle.name];
    return Padding(
      padding: EdgeInsets.only(top: t.space(1)),
      child: GlacierPressable(
        key: ValueKey('admin-person-row-${p.id}'),
        onPressed: onPressed,
        semanticLabel: p.name,
        builder: (context, state) => Container(
          padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.space(2)),
          decoration: BoxDecoration(
            color: chosen ? AdminHues.people.withValues(alpha: 0.14) : (state.hovered ? t.color('app-paper-2') : null),
            borderRadius: BorderRadius.circular(adminRadius(t, 'md')),
          ),
          child: Row(children: [
            PersonDot(id: p.id, name: p.name, here: p.here),
            SizedBox(width: t.space(3)),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'semibold')),
                Text(where.isEmpty ? 'Not in any of your circles' : where.join(', '), maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
              ]),
            ),
            if (p.bannedFrom.isNotEmpty) const AdminChip('Banned', hue: AdminHues.danger),
          ]),
        ),
      ),
    );
  }
}

class _PersonDetail extends StatefulWidget {
  const _PersonDetail({super.key, required this.person});
  final AdminPerson person;

  @override
  State<_PersonDetail> createState() => _PersonDetailState();
}

class _PersonDetailState extends State<_PersonDetail> {
  bool _busy = false;

  Future<void> _act(Future<bool> Function() go, String done, String failed) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final ok = await go();
      if (mounted) toast(context, ok ? done : failed, tone: ok ? GlacierToastTone.neutral : GlacierToastTone.danger);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _sure(String title, String action, VoidCallback go) => unawaited(showChoices(context, title: title, choices: [Choice(action, Lucide.ban, go, danger: true)]));

  void _kick(Circle c) {
    final p = widget.person;
    _sure('Kick ${p.name} out of ${c.name}? They can come back if invited again.', 'Kick', () => _act(() => Circles.instance.kickMember(c, p.id), 'Kicked out of ${c.name}', 'Couldn\'t kick them out of ${c.name}'));
  }

  void _ban(Circle c) {
    final p = widget.person;
    _sure('Ban ${p.name} from ${c.name}? They are kept out, the circle gets a new key, and nobody there hears them.', 'Ban', () => _act(() => Circles.instance.removeMember(c, p.id), 'Banned from ${c.name}', 'Couldn\'t ban them from ${c.name}'));
  }

  void _unban(Circle c) {
    final p = widget.person;
    unawaited(_act(() => Circles.instance.removeMember(c, p.id, back: true), 'Unbanned from ${c.name}', 'Couldn\'t unban them from ${c.name}'));
  }

  void _banEverywhere() {
    final p = widget.person;
    final from = p.bannable;
    _sure('Ban ${p.name} from all ${from.length} of your circles they are in?', 'Ban from ${from.length} circles', () => _act(() async {
          var all = true;
          for (final c in from) {
            all = await Circles.instance.removeMember(c, p.id) && all;
          }
          return all;
        }, 'Banned from ${from.length} circles', 'Couldn\'t ban them from every circle'));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final p = widget.person;
    final bannable = p.bannable;
    return ListView(
      padding: EdgeInsets.fromLTRB(t.space(6), t.space(6), t.space(6), t.space(8)),
      children: [
        AdminPlaceHead(
          icon: Lucide.users,
          hue: AdminHues.people,
          lead: PersonDot(id: p.id, name: p.name, size: 52, here: p.here),
          title: p.name,
          hint: p.here ? 'Here now' : 'Not here now',
          end: bannable.length > 1 ? AdminButton(key: const ValueKey('admin-ban-everywhere'), label: 'Ban from all', icon: Lucide.ban, hue: AdminHues.danger, onPressed: _busy ? null : _banEverywhere) : null,
        ),
        AdminCard(
          child: Row(children: [
            AppIcon(Lucide.keyRound, size: 15, color: t.color('app-ink-3')),
            SizedBox(width: t.space(2)),
            Text('Id', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
            SizedBox(width: t.space(3)),
            Expanded(child: Directionality(textDirection: TextDirection.ltr, child: Text(p.id, style: pageText(t, t.fontSize('sm'), mono: true)))),
          ]),
        ),
        SizedBox(height: t.space(5)),
        for (final m in p.memberships) ...[
          AdminCard(
            key: ValueKey('admin-person-in-${m.circle.seed}'),
            hue: AdminHues.circle,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              AdminCardHead(
                icon: Lucide.circle,
                hue: AdminHues.circle,
                lead: CircleFace.of(m.circle, size: 32, ringed: false),
                title: m.circle.name,
                subtitle: m.person.owner ? 'Owner' : (m.person.admin ? 'Admin' : (m.person.roleName ?? 'Member')),
                end: p.bannedFrom.contains(m.circle) ? const AdminChip('Banned', hue: AdminHues.danger) : (m.person.here ? const AdminChip('Here', hue: AdminHues.online) : null),
              ),
              if (p.mayRemoveFrom(m.circle) && !p.bannedFrom.contains(m.circle))
                Wrap(spacing: t.space(2), runSpacing: t.space(2), children: [
                  AdminButton(key: ValueKey('admin-kick-${m.circle.seed}'), label: 'Kick', icon: Lucide.userMinus, hue: AdminHues.danger, onPressed: _busy ? null : () => _kick(m.circle)),
                  AdminButton(key: ValueKey('admin-ban-${m.circle.seed}'), label: 'Ban', icon: Lucide.ban, hue: AdminHues.danger, filled: true, onPressed: _busy ? null : () => _ban(m.circle)),
                ])
              else if (!p.bannedFrom.contains(m.circle))
                AdminNote(m.person.owner ? 'The circle\'s owner can\'t be put out.' : 'Your role here doesn\'t let you put them out.'),
            ]),
          ),
          SizedBox(height: t.space(3)),
        ],
        for (final c in p.bannedFrom.where((c) => !p.memberships.any((m) => m.circle == c))) ...[
          AdminCard(
            key: ValueKey('admin-person-banned-${c.seed}'),
            hue: AdminHues.danger,
            child: AdminCardHead(
              icon: Lucide.ban,
              hue: AdminHues.danger,
              lead: CircleFace.of(c, size: 32, ringed: false),
              title: c.name,
              subtitle: 'Banned',
              end: Circles.instance.canEdit(c) ? AdminButton(key: ValueKey('admin-unban-${c.seed}'), label: 'Unban', icon: Lucide.userCheck, onPressed: _busy ? null : () => _unban(c)) : null,
            ),
          ),
          SizedBox(height: t.space(3)),
        ],
      ],
    );
  }
}
