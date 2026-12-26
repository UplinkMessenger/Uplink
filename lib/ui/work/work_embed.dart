/// The links to work apps under one message, in the look the person has chosen (WorkLook): opened out where an account of
/// theirs can, or as the post itself says; and where the app isn't connected, an offer to connect it.
library;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../app_state.dart';
import '../../appearance/backgrounds.dart' show lookCorner;
import '../../art/app_icon.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../platform_info.dart';
import '../../work/work_link.dart';
import '../../work/work_net.dart';
import '../common/common.dart';
import 'work_card.dart';
import 'work_ledger.dart';
import 'work_parts.dart';
import 'work_prefs.dart';
import 'work_settings.dart';
import 'work_source.dart';
import 'work_watch.dart';

class WorkEmbeds extends StatefulWidget {
  const WorkEmbeds({super.key, required this.entries, this.offer = false, this.plain});
  final List<WorkEntry> entries;

  /// Whether an app that isn't connected may be offered here: while Link previews is on.
  final bool offer;

  /// The card any other link would have, for one that nothing here can open; null where links have none.
  final Widget? Function(WorkLink link)? plain;

  @override
  State<WorkEmbeds> createState() => _WorkEmbedsState();
}

class _WorkEmbedsState extends State<WorkEmbeds> {
  /// The links none of the accounts can open and that the world can (a site on vercel.app, a page published by Notion):
  /// they get the card of any other link.
  final _open = <String>{};

  static bool _public(WorkLink l) => l.unsure || l.service == WorkService.figma || l.service == WorkService.notion && Uri.parse(l.url).host.endsWith('.notion.site');

  void _seen(WorkEntry e, WorkSeen seen) {
    final trouble = seen.error?.trouble;
    final gone = seen.item == null && e.from == null && _public(e.link) && (trouble == WorkTrouble.hidden || trouble == WorkTrouble.signedOut);
    if (gone && widget.plain?.call(e.link) != null && _open.add(e.key)) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.of(context);
    // Only an account of the person's has to be known of first.
    if (PlatformInfo.isWeb || widget.entries.every((e) => e.link.service == WorkService.github || e.still)) return _build(context, app);
    final work = WorkHere.of(app);
    // Read by the first message with such a link, and every one is told.
    if (!work.loaded) work.load().ignore();
    return ListenableBuilder(listenable: work, builder: (context, _) => _build(context, app));
  }

  Widget _build(BuildContext context, AppState app) {
    final shown = <WorkEntry>[], rest = <Widget>[];
    final offered = <WorkService>{};
    for (final e in widget.entries) {
      final s = e.link.service;
      if (e.still || e.copy != null || e.from != null || WorkHere.reads(app, s) && !_open.contains(e.key)) {
        shown.add(e);
      } else if (widget.offer && !PlatformInfo.isWeb && s != WorkService.github && !_public(e.link) && !WorkPrefs.skips(app, s)) {
        if (WorkHere.of(app).loaded && offered.add(s)) rest.add(WorkOffer(key: ValueKey('work-offer-${s.name}'), link: e.link));
      } else if (PlatformInfo.isWeb || WorkHere.of(app).loaded) {
        // Not before the accounts are known: one of them may open it.
        if (widget.plain?.call(e.link) case final card?) rest.add(card);
      }
    }
    final gap = context.tokens.space(1);
    final parts = [
      if (shown.isNotEmpty && WorkLook.of(app) == WorkLook.ledger) WorkLedger(entries: shown, onSeen: _seen)
      else for (final e in shown) WorkCard(key: ValueKey('work-card-${e.key}'), entry: e, onSeen: _seen),
      ...rest.take(2),
    ];
    if (parts.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      for (final (i, p) in parts.indexed) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : gap), child: p),
    ]);
  }
}

/// "A Sentry issue": what the link is, and the way to have it opened out here, until the person says not for this app.
class WorkOffer extends StatelessWidget {
  const WorkOffer({super.key, required this.link});
  final WorkLink link;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens, s = link.service;
    return Container(
      constraints: const BoxConstraints(maxWidth: 480),
      padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(1) + 2, t.space(1), t.space(1) + 2),
      decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(lookCorner(t, '0.85rem')), border: Border.all(color: t.color('app-rule'))),
      child: Row(children: [
        WorkMark(s),
        SizedBox(width: t.space(3)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(workKindName(link), maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color('app-ink'), height: 1.35)),
            Text('Connect {app} to see it here.'.tf({'app': s.label}), maxLines: 2, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-2'), height: 1.35)),
          ]),
        ),
        SizedBox(width: t.space(2)),
        WorkButton(key: const ValueKey('work-connect'), label: 'Connect'.t, icon: Lucide.link, onPressed: () => openWorkAccounts(context, s)),
        IconTap(
          key: const ValueKey('work-skip'), icon: Lucide.x, size: 15, box: 34, label: 'Not for {app}'.tf({'app': s.label}),
          onPressed: () => WorkPrefs.skip(AppState.of(context), s, true),
        ),
      ]),
    );
  }
}
