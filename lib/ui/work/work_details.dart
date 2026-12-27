/// All that is said of one thing, and what can be done to it: a Ledger's row opened, and the whole of a Working card under
/// its title.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../desktop/ui/qr.dart';
import '../../kit/graphite.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../platform_info.dart';
import '../../sms.dart';
import '../../work/work.dart';
import '../../work/work_item.dart';
import '../../work/work_link.dart';
import '../../work/work_net.dart';
import '../common/boned.dart';
import '../common/common.dart';
import '../motion/fold.dart';
import 'work_parts.dart';
import 'work_prefs.dart';
import 'work_settings.dart';
import 'work_source.dart';
import 'work_watch.dart';

/// Why it could not be read or changed, said to whoever pressed.
String workErrorWords(WorkError e, WorkService service) => e.words.isEmpty ? workTroubleWords(e.trouble, service) : e.words.t;

String workTroubleWords(WorkTrouble trouble, WorkService service) {
  final app = {'app': service.label};
  return switch (trouble) {
    WorkTrouble.signedOut => '{app} needs you to sign in again.'.tf(app),
    WorkTrouble.hidden => 'None of your {app} accounts can open this.'.tf(app),
    WorkTrouble.readOnly => 'This {app} account may read this and not change it.'.tf(app),
    WorkTrouble.busy => '{app} is busy. Try again in a moment.'.tf(app),
    WorkTrouble.offline || WorkTrouble.cancelled => 'Couldn’t reach {app}. Try again.'.tf(app),
    WorkTrouble.odd => '{app} gave an answer Uplink couldn’t read.'.tf(app),
    WorkTrouble.storage => 'Couldn’t open this device’s vault. Try again.'.t,
  };
}

/// The menu of a row or a card.
void workMenu(BuildContext context, WorkEntry entry, WorkItem? item) {
  final app = AppState.of(context), look = WorkLook.of(app), url = item?.link.url ?? entry.link.url;
  showChoices(context, choices: [
    Choice('Open in {app}'.tf({'app': entry.link.service.label}), Lucide.externalLink, () => Sms.instance.openLink(url)),
    Choice('Copy link'.t, Lucide.copy, () => Clipboard.setData(ClipboardData(text: url))),
    if (entry.onMenu != null) Choice('Message options'.t, Lucide.ellipsis, entry.onMenu!),
    look == WorkLook.ledger
        ? Choice('Show as working cards'.t, Lucide.layoutGrid, () => app.set(WorkLook.key, WorkLook.card.name))
        : Choice('Show as a ledger'.t, Lucide.list, () => app.set(WorkLook.key, WorkLook.ledger.name)),
    Choice('Work apps'.t, Lucide.settings, () => push<void>(context, (_) => const WorkAppsPage())),
  ]);
}

/// What the way to an account says, where [item] is only what a post said and an account would open it; null where one is
/// there already, or isn't wanted for this app.
String? workSignInWords(BuildContext context, WorkEntry entry, WorkItem item, WorkError? error) {
  final app = AppState.of(context), service = item.link.service;
  if (!item.copied || entry.still || PlatformInfo.isWeb || service == WorkService.github) return null;
  if (error?.trouble == WorkTrouble.signedOut) return 'Sign in again'.t;
  return error == null && !WorkHere.reads(app, service) && !WorkPrefs.skips(app, service) ? 'Connect {app}'.tf({'app': service.label}) : null;
}

class WorkDetails extends StatefulWidget {
  const WorkDetails({super.key, required this.entry, required this.item, this.error, this.titled = false});
  final WorkEntry entry;
  final WorkItem item;

  /// Under a title that shows its state already, so the state is not said again among its buttons.
  final bool titled;

  /// Why the app itself couldn't be asked, where [item] is what the post said.
  final WorkError? error;

  @override
  State<WorkDetails> createState() => _WorkDetailsState();
}

class _WorkDetailsState extends State<WorkDetails> {
  /// What is on its way to the app: a button's or a field's name.
  String? _busy;
  bool _writing = false;
  final _words = TextEditingController();

  WorkItem get item => widget.item;

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  /// Whether this may be changed from here: read with an account of the person's, and not switched off.
  Future<void> _run(String what, Future<void> Function(Work) run, String done) async {
    if (_busy != null) return;
    final work = WorkHere.of(AppState.of(context));
    setState(() => _busy = what);
    String? wrong;
    try {
      await run(work);
    } on WorkError catch (e) {
      wrong = e.trouble == WorkTrouble.hidden || e.trouble == WorkTrouble.odd ? '{app} didn’t take the change.'.tf({'app': item.link.service.label}) : workTroubleWords(e.trouble, item.link.service);
    } catch (_) {
      wrong = '{app} didn’t take the change.'.tf({'app': item.link.service.label});
    }
    if (!mounted) return;
    setState(() => _busy = null);
    if (wrong != null || done.isNotEmpty) toast(context, wrong ?? done, tone: wrong == null ? GlacierToastTone.neutral : GlacierToastTone.danger);
  }

  void _press(WorkAct act) {
    switch (act.does) {
      case WorkDoes.open:
        Sms.instance.openLink(act.url);
      case WorkDoes.copy:
        Clipboard.setData(ClipboardData(text: act.url));
        toast(context, 'Link copied'.t);
      case WorkDoes.comment:
        setState(() => _writing = !_writing);
      case WorkDoes.act:
        void go() => _run(act.id, (w) => w.act(item, act), act.done.t);
        act.ask == null ? go() : showChoices(context, title: act.ask, choices: [Choice(act.label.t, act.icon, go)]);
    }
  }

  void _comment(WorkAct act) {
    final words = core.workPanelComment(_words.text);
    if (words == null) return;
    _run(act.id, (w) => w.act(item, act, words: words).then((_) {
          _words.clear();
          if (mounted) setState(() => _writing = false);
        }), act.done.t);
  }

  void _choose(WorkField f) {
    final app = item.link.service.label;
    showChoices(
      context,
      title: item.accountName.isEmpty ? '{field} in {app}'.tf({'field': workFieldWords(f), 'app': app}) : '{field} in {app}, as you, in {account}'.tf({'field': workFieldWords(f), 'app': app, 'account': item.accountName}),
      choices: [
        for (final c in f.choices)
          Choice(
            workStateWords(c), Lucide.circle, () {
              if (c != f.state) _run(f.key, (w) => w.change(item, f, c), '');
            },
            selected: c.name == f.state?.name,
            mark: Builder(builder: (context) => Center(child: Container(width: 9, height: 9, decoration: BoxDecoration(color: workInk(context.tokens, c.tone), shape: BoxShape.circle)))),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens, app = AppState.of(context);
    final ink = t.color('app-ink'), ink2 = t.color('app-ink-2'), ink3 = t.color('app-ink-3');
    final small = pageText(t, t.fontSize('sm'), color: ink, height: 1.35), muted = pageText(t, t.fontSize('sm'), color: ink2, height: 1.35);
    final plan = core.workPanel((
      still: widget.entry.still, copied: item.copied, account: item.account.isNotEmpty, edits: app.flag(WorkPrefs.edits),
      ownable: item.ownable, assigned: item.owner != null,
      actions: [for (final a in item.acts) a.does.name],
      fields: [for (final f in item.fields) (name: f.name, state: f.state != null, filled: f.value.isNotEmpty, editable: f.canChange)],
    ));
    final gap = t.space(2), may = plan.change;
    final acts = [for (final i in plan.actions) item.acts[i]];
    final comment = plan.comment == null ? null : item.acts[plan.comment!];
    final design = item.link.service == WorkService.figma;

    Widget field(WorkField f) {
      final Widget value;
      if (f.canChange && may) {
        value = WorkPill(f.state ?? WorkState('Not set', WorkTone.quiet), label: workFieldWords(f), busy: _busy == f.key, onPressed: () => _choose(f));
      } else if (f.state != null) {
        value = WorkPill(f.state!);
      } else {
        value = Text(f.value, maxLines: 2, overflow: TextOverflow.ellipsis, style: small);
      }
      return Padding(
        padding: EdgeInsets.only(bottom: t.space(1) + 1),
        child: Row(children: [
          SizedBox(width: t.lenOf('8rem'), child: Text(workFieldWords(f), maxLines: 1, overflow: TextOverflow.ellipsis, style: muted)),
          SizedBox(width: gap),
          Expanded(child: Align(alignment: AlignmentDirectional.centerStart, child: value)),
        ]),
      );
    }

    final shownFields = [for (final i in plan.fields) item.fields[i]];
    final fields = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      for (final f in shownFields) field(f),
      if (plan.unassigned)
        Row(children: [
          SizedBox(width: t.lenOf('8rem'), child: Text('Assigned to'.t, maxLines: 1, overflow: TextOverflow.ellipsis, style: muted)),
          SizedBox(width: gap),
          Expanded(child: Text('Nobody yet'.t, style: muted)),
        ]),
    ]);
    final pictures = item.pictures.isEmpty ? null : WorkPictures(item.pictures, onOpen: () => Sms.instance.openLink(item.link.url), wide: design, height: design ? 170 : 128);
    final facts = item.facts;
    final signIn = widget.titled ? null : workSignInWords(context, widget.entry, item, widget.error);
    final buttons = <Widget>[
      for (final a in acts.take(4)) WorkButton(key: ValueKey('work-act-${a.id.split('/').first}'), label: a.label.t, icon: a.icon, busy: _busy == a.id, onPressed: () => _press(a)),
      if (!widget.titled) WorkButton(key: const ValueKey('work-open'), label: 'Open in {app}'.tf({'app': item.link.service.label}), icon: Lucide.externalLink, onPressed: () => Sms.instance.openLink(item.link.url)),
      if (signIn != null) WorkButton(key: const ValueKey('work-connect'), label: signIn, icon: Lucide.userPlus, onPressed: () => openWorkAccounts(context, item.link.service)),
      // When the app last heard of it. A post has its own time over it.
      if (item.at != null && widget.titled && !item.copied) Text(messageWhen(item.at!), style: pageText(t, t.fontSize('xs'), color: ink3)),
    ];

    final parts = <Widget>[
      if (widget.entry.said.isNotEmpty) Text(widget.entry.said, style: muted),
      if (item.code.isNotEmpty) Text(item.code, maxLines: 2, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: ink2, height: 1.4).copyWith(fontFamily: 'JetBrains Mono Variable')),
      if (pictures != null && design) pictures,
      if (item.words.isNotEmpty) Text(item.words, maxLines: 3, overflow: TextOverflow.ellipsis, style: muted),
      if (item.bars.any((b) => b > 0)) WorkBars(item.bars, color: workInk(t, item.state?.tone == WorkTone.good ? WorkTone.quiet : WorkTone.bad)),
      if (item.progress != null) WorkProgress(item.progress!, color: workInk(t, item.state?.tone ?? WorkTone.going)),
      if (item.columns != null) ...[
        if (widget.titled && item.note.isNotEmpty) Text(item.note, style: muted),
        WorkBoard(item.columns!),
      ],
      if (shownFields.isNotEmpty || (pictures != null && !design))
        LayoutBuilder(builder: (context, box) {
          final shots = design ? null : pictures;
          if (shots == null) return fields;
          if (shownFields.isEmpty || box.maxWidth < 420) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [if (shownFields.isNotEmpty) ...[fields, SizedBox(height: gap)], shots]);
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: fields), SizedBox(width: t.space(3)), ConstrainedBox(constraints: BoxConstraints(maxWidth: box.maxWidth * .42), child: shots)]);
        }),
      // Its state and who has it, where no field says them.
      if (facts.isNotEmpty || (!widget.titled && item.owner != null && shownFields.isEmpty))
        Wrap(spacing: t.space(3), runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          for (final f in facts) Text(f, style: small),
          if (item.owner != null && shownFields.isEmpty)
            Row(mainAxisSize: MainAxisSize.min, children: [WorkFace(item.owner, size: 18), const SizedBox(width: 6), Flexible(child: Text(item.owner!.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: muted))]),
        ]),
      if (buttons.isNotEmpty) Wrap(spacing: gap, runSpacing: gap, crossAxisAlignment: WrapCrossAlignment.center, children: buttons),
    ];

    Widget body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      for (final (i, p) in parts.indexed) Padding(padding: EdgeInsets.only(top: i == 0 && !widget.titled ? 0 : gap), child: p),
      if (comment != null)
        Unfold(
          from: Alignment.topCenter,
          child: !_writing
              ? null
              : Padding(
                  padding: EdgeInsets.only(top: gap),
                  child: GlacierInput(
                    key: const ValueKey('work-comment'),
                    controller: _words,
                    autoFocus: true,
                    placeholder: 'Comment in {app}'.tf({'app': item.link.service.label}),
                    ariaLabel: 'Comment'.t,
                    trailingExtent: 40,
                    trailing: IconTap(icon: Lucide.send, label: 'Send comment', size: 16, box: 36, onPressed: _busy == null ? () => _comment(comment) : null),
                    onSubmitted: (_) => _comment(comment),
                  ),
                ),
        ),
    ]);
    // A code for the phone, on a computer: on a phone, Install is the way.
    if (item.scan.isNotEmpty && !t.touchLayout && !Boned.within(context)) {
      body = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        QrView(data: item.scan, size: 104, radius: 10, label: 'A code that opens this build on a phone'.t),
        SizedBox(width: t.space(3)),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          body,
          Padding(padding: EdgeInsets.only(top: gap), child: Text('Scan it with your phone to install.'.t, style: pageText(t, t.fontSize('xs'), color: ink3))),
        ])),
      ]);
    }
    return body;
  }
}

/// Why a thing isn't shown, and the way out of it.
class WorkTroubled extends StatelessWidget {
  const WorkTroubled({super.key, required this.entry, required this.error, required this.again});
  final WorkEntry entry;
  final WorkError error;
  final VoidCallback again;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens, service = entry.link.service, trouble = error.trouble;
    final signIn = trouble == WorkTrouble.signedOut || trouble == WorkTrouble.hidden;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Text(workErrorWords(error, service), style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.35)),
      SizedBox(height: t.space(2)),
      Wrap(spacing: t.space(2), runSpacing: t.space(2), children: [
        if (signIn)
          WorkButton(
            key: const ValueKey('work-sign-in'),
            label: trouble == WorkTrouble.signedOut ? 'Sign in again'.t : 'Add an account'.t,
            icon: Lucide.userPlus,
            onPressed: () => openWorkAccounts(context, service),
          ),
        WorkButton(key: const ValueKey('work-again'), label: 'Try again'.t, icon: Lucide.refreshCw, onPressed: again),
        WorkButton(key: const ValueKey('work-open'), label: 'Open in {app}'.tf({'app': service.label}), icon: Lucide.externalLink, onPressed: () => Sms.instance.openLink(entry.link.url)),
      ]),
    ]);
  }
}
