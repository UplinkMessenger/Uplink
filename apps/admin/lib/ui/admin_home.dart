import 'package:flutter/widgets.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/kit/settings_type.dart' show pageText;
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/net/carrier.dart' show CarrierState;
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/ui/circles/circle_face.dart' show CircleFace, spaceKindIcon;
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/voice.dart' show VoiceChannel;
import 'package:glacier/glacier.dart';
import 'package:ghost_messaging/art/lucide.g.dart';

import '../admin_model.dart';
import '../sdk_spaces.dart';
import 'admin_kit.dart';
import 'circle_pane.dart';
import 'overview_pane.dart';
import 'people_pane.dart';
import 'sdk_pane.dart';
import 'space_pane.dart';

/// What the admin home shows: one of its places, a circle, one of the account's own spaces, or a space made with the
/// SDK (by its id in [SdkSpaces]).
enum AdminKind { overview, people, circle, space, sdk, addSdk }

typedef AdminPlace = ({AdminKind kind, String id});

const AdminPlace overviewPlace = (kind: AdminKind.overview, id: '');

/// The admin home: a sidebar of places, circles and spaces, in the wallet page's look (lib/ui/wallet/wallet_home.dart),
/// and what is chosen beside it, drawn by Uplink's own screens where Uplink has them.
class AdminHome extends StatefulWidget {
  const AdminHome({super.key});

  @override
  State<AdminHome> createState() => AdminHomeState();
}

class AdminHomeState extends State<AdminHome> {
  AdminPlace _place = overviewPlace;

  AdminPlace get place => _place;

  void choose(AdminPlace p) {
    if (p != _place) setState(() => _place = p);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ListenableBuilder(
      listenable: Listenable.merge([Circles.instance, Voice.instance, SdkSpaces.instance, Me.instance, Net.instance]),
      builder: (context, _) {
        final circles = managedCircles();
        final spaces = ownSpaces();
        // What was chosen and has gone (a circle left, a space deleted): the overview again.
        var p = _place;
        if ((p.kind == AdminKind.circle && !circles.any((c) => c.seed == p.id)) ||
            (p.kind == AdminKind.space && !spaces.any((s) => s.seed == p.id)) ||
            (p.kind == AdminKind.sdk && SdkSpaces.instance.byId(p.id) == null)) {
          p = overviewPlace;
        }
        return ColoredBox(
          color: t.color('glacier-bg'),
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(width: 272, child: _Sidebar(place: p, circles: circles, spaces: spaces, onChoose: choose)),
            Container(width: t.len('glacier-hairline'), color: t.color('app-rule')),
            Expanded(child: KeyedSubtree(key: ValueKey('admin-${p.kind.name}-${p.id}'), child: _pane(p, circles, spaces))),
          ]),
        );
      },
    );
  }

  Widget _pane(AdminPlace p, List<Circle> circles, List<VoiceChannel> spaces) => switch (p.kind) {
        AdminKind.overview => OverviewPane(circles: circles, spaces: spaces, onChoose: choose),
        AdminKind.people => PeoplePane(circles: circles),
        AdminKind.circle => CirclePane(seed: p.id),
        AdminKind.space => SpacePane(channel: spaces.firstWhere((s) => s.seed == p.id)),
        AdminKind.sdk => SdkPane(entry: SdkSpaces.instance.byId(p.id)!, onGone: () => choose(overviewPlace)),
        AdminKind.addSdk => AddSdkPane(onAdded: (id) => choose((kind: AdminKind.sdk, id: id))),
      };
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.place, required this.circles, required this.spaces, required this.onChoose});
  final AdminPlace place;
  final List<Circle> circles;
  final List<VoiceChannel> spaces;
  final ValueChanged<AdminPlace> onChoose;

  @override
  Widget build(BuildContext context) => GlacierScope(
        classes: const {'app-side'},
        child: Builder(builder: (context) {
          final t = context.tokens;
          final sdk = SdkSpaces.instance.all;
          return ColoredBox(
            key: const ValueKey('admin-side'),
            color: t.color('glacier-bg'),
            child: ListView(
              padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(4), t.space(3), t.space(4)),
              children: [
                const _AccountCard(),
                SizedBox(height: t.space(4)),
                _row(context, overviewPlace, label: 'Overview', lead: const AdminDisc(Lucide.layoutGrid, AdminHues.overview, size: 30, iconSize: 16), hue: AdminHues.overview),
                _row(context, (kind: AdminKind.people, id: ''), label: 'People', lead: const AdminDisc(Lucide.users, AdminHues.people, size: 30, iconSize: 16), hue: AdminHues.people),
                _heading(t, 'Circles'),
                if (circles.isEmpty) _empty(t, 'No circle you own or help run.'),
                for (final c in circles)
                  _row(
                    context,
                    (kind: AdminKind.circle, id: c.seed),
                    label: c.name,
                    lead: CircleFace.of(c, size: 30, ringed: false),
                    hue: AdminHues.circle,
                    count: Circles.instance.onlineIn(c),
                  ),
                _heading(t, 'Spaces'),
                for (final s in spaces) _row(context, (kind: AdminKind.space, id: s.seed), label: s.name, lead: AdminDisc(spaceKindIcon(s.kind), AdminHues.space, size: 30, iconSize: 16), hue: AdminHues.space),
                for (final e in sdk) _row(context, (kind: AdminKind.sdk, id: e.id), label: e.space.name, lead: const AdminDisc(Lucide.code, AdminHues.sdk, size: 30, iconSize: 16), hue: AdminHues.sdk, tag: 'SDK'),
                _row(context, (kind: AdminKind.addSdk, id: ''), label: 'Add a space by its link', lead: AdminDisc(Lucide.plus, t.color('app-ink-3'), size: 30, iconSize: 16), hue: AdminHues.sdk),
                SizedBox(height: t.space(5)),
                const AdminNote('Every change is signed with your account\'s keys, and reaches everyone in the circle or space.', icon: Lucide.shieldCheck, hue: AdminHues.people),
              ],
            ),
          );
        }),
      );

  Widget _heading(Tokens t, String words) => Padding(
        padding: EdgeInsetsDirectional.fromSTEB(t.space(2), t.space(5), t.space(2), t.space(1)),
        child: Text(words.toUpperCase(), style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-ink-3'), tracking: 0.8)),
      );

  Widget _empty(Tokens t, String words) => Padding(
        padding: EdgeInsetsDirectional.fromSTEB(t.space(2), t.space(1), t.space(2), t.space(1)),
        child: Text(words, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
      );

  Widget _row(BuildContext context, AdminPlace p, {required String label, required Widget lead, required Color hue, int? count, String? tag}) {
    final t = context.tokens;
    final shown = p == place;
    return Padding(
      padding: EdgeInsets.only(top: t.space(1)),
      child: GlacierPressable(
        key: ValueKey('admin-place-${p.kind.name}${p.id.isEmpty ? '' : '-${p.id}'}'),
        onPressed: () => onChoose(p),
        semanticLabel: label,
        builder: (context, state) => GlacierFocusRing(
          visible: state.focused,
          radius: adminRadius(t, 'md'),
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.space(2) - 1),
            decoration: BoxDecoration(
              color: shown ? hue.withValues(alpha: 0.14) : (state.pressed ? t.color('app-paper-3') : (state.hovered ? t.color('app-paper-2') : null)),
              borderRadius: BorderRadius.circular(adminRadius(t, 'md')),
            ),
            child: Row(children: [
              lead,
              SizedBox(width: t.space(2) + 2),
              Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: shown ? 'semibold' : 'medium', color: t.color(shown ? 'app-ink' : 'app-ink-2')))),
              if (tag != null) AdminChip(tag, hue: AdminHues.sdk),
              if (count != null && count > 0)
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Container(width: 7, height: 7, decoration: const BoxDecoration(color: AdminHues.online, shape: BoxShape.circle)),
                  SizedBox(width: t.space(1)),
                  Directionality(textDirection: TextDirection.ltr, child: Text('$count', style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-ink-3')))),
                ]),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Whose account this is, and whether the relay is reached.
class _AccountCard extends StatelessWidget {
  const _AccountCard();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hub = Net.instance.hub;
    return ValueListenableBuilder<CarrierState>(
      valueListenable: hub?.state ?? ValueNotifier(CarrierState.down),
      builder: (context, state, _) {
        final up = state == CarrierState.up;
        return AdminCard(
          hue: AdminHues.circle,
          padding: EdgeInsets.all(t.space(3)),
          child: Row(children: [
            const AdminDisc(Lucide.shieldCheck, AdminHues.circle, size: 40),
            SizedBox(width: t.space(3)),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Uplink Admin', style: pageText(t, t.fontSize('md'), weight: 'bold')),
                Text('@${Me.instance.username ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
              ]),
            ),
            Tooltipish(
              words: up ? 'Connected to ${Net.instance.relayHost ?? 'the relay'}' : 'Not connected',
              child: Container(width: 9, height: 9, decoration: BoxDecoration(color: up ? AdminHues.online : t.color('app-ink-3'), shape: BoxShape.circle)),
            ),
          ]),
        );
      },
    );
  }
}

/// [child] with [words] read out for it, where a pointer can't hover for a tip.
class Tooltipish extends StatelessWidget {
  const Tooltipish({super.key, required this.words, required this.child});
  final String words;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(label: words, child: child);
}
