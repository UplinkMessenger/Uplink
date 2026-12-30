import 'dart:async';
import 'dart:convert' show jsonDecode, jsonEncode;
import 'package:uplink_core/uplink_core.dart' as core;
import '../../app_lock/app_lock.dart' show AppLock;
import '../../chat/hidden_chats.dart';
import '../chat/conversations.dart' show ConversationsScreen;
import 'dart:io' show File;
import 'dart:math' as math;
import 'dart:ui' as ui show Gradient, ImageFilter;

import 'package:flutter/foundation.dart' show listEquals, visibleForTesting;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../ai/qwen.dart';
import '../../ai/summary_pacer.dart';
import '../../ai/summary_sync.dart';
import '../../app_core.dart' show AppCore;
import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../appearance/backgrounds.dart' show lookCorner;
import '../../circles/circles.dart' show Circles;
import '../../chat/composer_handoff.dart';
import '../../friends/buddies.dart' show Buddies;
import '../../inbox/account_helper.dart' show AccountHelper;
import '../../inbox/inbox.dart' show InboxChat, Inbox;
import '../../inbox/chat_links.dart';
import '../../inbox/merged_chats.dart' show MergedChats;
import '../../kit/gradient_fill.dart';
import '../../kit/graphite.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../ai/local_ai.dart';
import '../../perf/profile.dart' show ProfileSession, ProfileTask;
import '../../plugins/portable_sync.dart' show DraftCopy, PortableSync, PortableTopic;
import '../../chat/scheduled.dart';
import '../../sms.dart' show Conversation, Person, Sms;
import '../../chat/snooze.dart';
import '../../ai/summaries.dart';
import '../../tldr/dashboard.dart';
import '../../tldr/front_page.dart';
import '../../tldr/visual_insights.dart';
import '../../topics/followed_topics.dart';
import '../../voice/recorder.dart' show CallRecorder, Recording;
import '../../voice/scribe.dart' show CallScribe, SaidLine, Transcript;
import '../../files/files_store.dart' show FilesStore;
import '../../kit/picture_decode.dart' show fittedPicture;
import '../dialup/bevel.dart' show isDialup;
import '../people/person_light.dart';
import '../chat/picture_overlay.dart' show localPictureSource;
import '../motion/motion.dart';
import '../calls/recording_float.dart' show showRecordingPlayback;
import '../../chat/typing.dart' show Typing;
import '../../voice/channels.dart' show Voice;
import '../../voice/voice.dart' show VoiceChannel;
import '../common/boned.dart';
import '../circles/circle_face.dart' show spaceKindIcon;
import '../circles/circle_screen.dart' show CircleRowFace, pressCircleSpace;
import '../circles/circle_view.dart' show CircleSpaceView;
import '../circles/members_drawer.dart' show showMembersDrawer;
import '../command_palette/command_palette.dart' show SearchDigestStrip;
import '../spaces/community_dashboard.dart' show showDashboardMenu;
import '../common/common.dart' show push, MenuTarget, showChoices, Choice, Avatar, IconTap, UnreadBadge, listWhen, messageWhen, shortDateRange, toast, longDay;
import '../chat/followed_topics.dart';
import '../inbox/inbox_ui.dart' show inboxTab, inboxMark, openInboxChat, InboxChatScreen;
import '../look/interaction_motion.dart';
import '../chat/schedule_ui.dart' show scheduleWhen, showScheduledMessage;
import '../shell/shell.dart' show AppShell;
import '../../store_build.dart';
import '../../wallet/chains.dart' show WalletAsset, WalletChain;
import '../../wallet/wallet.dart' show Wallet;
import '../wallet/wallet_home.dart' show WalletPlace, groupedCoins;
import '../wallet/wallet_entry.dart' show WalletEntry;
import '../chat/skeleton.dart' show Bone, Skeleton;
import '../calls/watched.dart' show DrawnFor, Watched;
import '../workspace/discord_voice_rows.dart' show joinDiscordVoice;

part 'home_widgets.dart';
part 'tldr_week_view.dart';
part 'tldr_projection.dart';
part 'tldr_editor.dart';
part 'tldr_sources.dart';
part 'tldr_widgets.dart';
part 'tldr_wallet.dart';
part 'tldr_settings.dart';
part 'tldr_extras.dart';
part 'tldr_activity.dart';
part 'tldr_visuals.dart';
part 'tldr_plots.dart';
part 'tldr_moments.dart';
part 'tldr_front_page.dart';

TldrSlot? _tileSlot(TldrLayout layout, TldrWidget id) {
  final i = core.pageItem([for (final slot in layout.slots) slot.id.name], id.name);
  return i == null ? null : layout.slots[i];
}

List<T> _tileRows<T>(Iterable<T> input, bool Function(T) matches) {
  final rows = input.toList(growable: false);
  final indexes = core.windowIndexes([for (final row in rows) matches(row)]);
  return [for (final i in indexes) rows[i]];
}

/// The idle conversation pane shows TL;DR until the person switches back to the logo.
const tldrChoice = 'tldr_dashboard';

bool tldrChosen(AppState app) => app.flag(tldrChoice);

/// The pane while nothing is open in it: the dashboard where it is turned on, else [nothing], the logo and its words.
class TldrPane extends StatelessWidget {
  const TldrPane({super.key, required this.nothing});
  final Widget nothing;

  @override
  Widget build(BuildContext context) {
    final app = AppState.maybeOf(context);
    return app != null && tldrChosen(app) ? const TldrDashboard(key: ValueKey('tldr-dashboard')) : nothing;
  }
}

/// "Enable TL;DR Dashboard", under the logo's words. [ink]: its words' colour where the page has its own (Dial-Up's
/// window ink).
class TldrSwitch extends StatelessWidget {
  const TldrSwitch({super.key, this.ink});
  final Color? ink;

  @override
  Widget build(BuildContext context) {
    final app = AppState.maybeOf(context);
    if (app == null) return const SizedBox.shrink();
    final t = context.tokens;
    return GlacierSwitch(
      key: const ValueKey('tldr-switch'),
      checked: tldrChosen(app),
      onCheckedChange: (on) => app.setFlag(tldrChoice, on),
      size: GlacierSwitchSize.md,
      ariaLabel: 'Enable TL;DR Dashboard'.t,
      label: Tr('Enable TL;DR Dashboard', style: pageText(t, t.fontSize('sm'), weight: 'medium', color: ink ?? t.color('app-ink-2'))),
    );
  }
}

/// The dashboard itself: the day read ([TldrDay]) while it is shown, and let go with it.
class TldrDashboard extends StatefulWidget {
  const TldrDashboard({super.key, this.clock, this.standalone = false}) : scope = null;

  /// A new community gets a fresh reader, drafts, filters and undo stack.
  TldrDashboard.forScope(TldrScope community, {this.clock})
      : scope = community, standalone = false, super(key: ValueKey('tldr-dashboard-${community.key}'));

  final TldrScope? scope;

  /// Opened explicitly from the phone's message list. The idle-pane switch
  /// belongs only on the wide layout and must not disable this route.
  final bool standalone;

  /// Now, for a test; the device's clock where null.
  final DateTime Function()? clock;

  @override
  State<TldrDashboard> createState() => _TldrDashboardState();
}

class _TldrDashboardState extends State<TldrDashboard> {
  TldrDay? _day;
  bool _showStandIns = false;
  TldrWeek? _week;

  // Keep the scan with the dashboard. Closing its inspector leaves the day's
  // filters, selection, drafts and scroll position in place.
  void _progress() {
    final week = _week;
    final needsScan = core.tileWeekly(
      running: week?.running ?? false,
      until: week?.until.microsecondsSinceEpoch,
      now: (widget.clock ?? DateTime.now)().microsecondsSinceEpoch,
    );
    // Checking background work must never start an unrelated weekly scan.
    showChoices(context, title: 'Summary progress'.t, header: _SummaryStatus(day: _day, week: week), choices: [
      Choice(needsScan ? 'Start weekly catch-up'.t : 'Weekly catch-up'.t, Lucide.calendarDays, () {
        if (mounted) unawaited(_showWeek(scan: needsScan));
      }),
    ]);
  }

  Future<void> _showWeek({bool scan = false}) async {
    final initial = _week == null;
    if (initial) setState(() => _week = TldrWeek(AppState.of(context), clock: widget.clock));
    final week = _week!;
    if (scan) {
      unawaited(week.scan());
    }
    // Its filter is a sheet on a phone, which stands over a page and not over another panel.
    final shown = !context.tokens.desktopMenus
        ? push<TldrCard>(context, (page) => ColoredBox(
            key: const ValueKey('week-inspector'),
            color: page.tokens.color('glacier-bg'),
            child: SafeArea(child: _WeekView(week: week, page: true, back: () => Navigator.of(page).pop(), open: (card) => Navigator.of(page).pop(card))),
          ))
        : showGeneralDialog<TldrCard>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close'.t,
      barrierColor: context.tokens.sheetScrim,
      transitionDuration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 150),
      pageBuilder: (dialog, _, _) {
        final t = dialog.tokens;
        final size = MediaQuery.sizeOf(dialog);
        return SafeArea(minimum: EdgeInsets.all(size.width < 600 ? 8 : 32), child: Center(
          child: Container(
            key: const ValueKey('week-inspector'),
            clipBehavior: Clip.antiAlias,
            constraints: BoxConstraints(maxWidth: 780, maxHeight: math.min(760, size.height * .91)),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16), border: Border.all(color: t.color('app-rule')), color: t.color('glacier-bg'),
            ),
            child: _WeekView(week: week, back: () => Navigator.of(dialog).pop(), open: (card) => Navigator.of(dialog).pop(card)),
          ),
        ));
      },
    );
    final card = await shown;
    if (mounted && card != null) openTldrCard(context, card);
  }

  core.DashboardSelection _selection = (source: null, unreadOnly: false, picked: null, missed: false, browseMentions: false);
  TldrKind? get _source => _selection.source == null ? null : TldrKind.values.byName(_selection.source!);
  bool get _unreadOnly => _selection.unreadOnly;
  bool _marking = false;

  void _select(core.TileAction action, {TldrKind? source, TldrCard? card, bool? missed, bool unread = false, TldrLayout? layout}) {
    _selection = core.tileSelect(
      action: action, selection: _selection, source: source?.name ?? card?.kind.name,
      picked: card?.key, missed: missed ?? card?.missed, unread: unread,
      parts: [if (layout != null) for (final slot in layout.slots) slot.id.name],
    );
  }

  final _spotlight = GlobalKey();

  /// A message to read has been on it since it opened, so nothing left is news.
  bool _showed = false;
  final _editorFocus = FocusNode(skipTraversal: true);
  final _drafts = <String, String>{};
  TldrLayout? _editing;
  late core.DashboardEditor _editor;
  String? _added;
  String? _saved;
  TldrLayout _layout = TldrLayout.daily;
  final _projections = _ProjectionCache();

  String get _preference => widget.scope == null ? TldrLayout.preference : '${TldrLayout.preference}:${widget.scope!.key}';
  TldrLayout get _defaultLayout => widget.scope?.hasDms == false ? TldrLayout.community : TldrLayout.daily;

  core.DashboardEditor _apply(core.DashboardAction action, {String key = '', String options = '', String? saved}) =>
      core.dashboardEdit(
        scope: (key: widget.scope?.key, network: widget.scope?.network != null, dms: widget.scope?.hasDms ?? true),
        kept: saved ?? _layout.encode(),
        previous: action == core.DashboardAction.load ? null : _editor,
        change: (action: action, key: key, x: 0, y: 0, narrowest: 3, options: options),
      );

  List<TldrWidget> get _choices => _editor.choices.map(TldrWidget.values.byName)
      .where((id) => !id.walletTile || _walletAllowed).toList();

  bool get _walletAllowed => widget.scope == null && !StoreBuild.on && !Sms.remote;

  void _updateEditor(core.DashboardEditor next) {
    setState(() {
      _editor = next;
      _editing = next.editing == null ? null : TldrLayout.decode(next.editing!);
      _added = next.reveal;
    });
  }

  void _change(TldrLayout next, {String? reveal}) {
    if (_editing == null) return;
    _updateEditor(_apply(core.DashboardAction.preview, key: reveal ?? '', options: next.encode()));
  }

  void _undoChange() {
    if (_editing != null) _updateEditor(_apply(core.DashboardAction.undo));
  }

  void _edit() {
    _updateEditor(_apply(core.DashboardAction.edit));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _editing != null && ModalRoute.isCurrentOf(context) != false) _editorFocus.requestFocus();
    });
  }

  void _finish({bool save = false}) {
    if (_editing == null) return;
    final next = _apply(save ? core.DashboardAction.save : core.DashboardAction.cancel);
    if (next.write case final value?) {
      _layout = TldrLayout.decode(value);
      _saved = value;
      AppState.of(context).set(next.preference, value);
      _select(core.TileAction.layout, layout: _layout);
    }
    _updateEditor(next);
  }

  void _add() {
    final layout = _editing!;
    showMembersDrawer(context, title: 'Add widget'.t, list: (_) => _WidgetPicker(_choices, (id) {
      if (!mounted || _editing != layout) return;
      _updateEditor(_apply(core.DashboardAction.add, key: id.name));
    }));
  }

  void _configure(TldrSlot slot) {
    if (_editing == null) _edit();
    final layout = _editing!;
    showMembersDrawer(context, title: 'Widget settings'.t, subtitle: slot.id.label,
      list: (_) => _WidgetSettings(slot: slot, day: _day!, apply: (options) {
        if (mounted && _editing == layout) _updateEditor(_apply(core.DashboardAction.configure, key: slot.key, options: jsonEncode(options)));
      }));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppState.of(context);
    final raw = app.choice(_preference, '');
    if (_saved != raw) {
      final next = _apply(core.DashboardAction.load, saved: raw);
      _layout = TldrLayout.decode(next.saved, fallback: _defaultLayout);
      if (_editing == null) _editor = next;
      _saved = raw;
    }
    if (_day == null) {
      final day = TldrDay(app: app, scope: widget.scope, clock: widget.clock);
      _day = day..start();
      // A local read can finish between the first two frames. Reserve each
      // panel immediately, then build the full stand-in conversations only
      // if the phone still hasn't answered on the next frame.
      _showStandIns = day.cards.isNotEmpty;
      if (day.reading && !_showStandIns) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && day.reading) setState(() => _showStandIns = true);
        });
      }
    }
    if (Qwen.deviceRunsIt) unawaited(Qwen.instance.look());
  }

  @override
  void dispose() {
    _editorFocus.dispose();
    _day?.dispose();
    _week?.dispose();
    super.dispose();
  }

  void _pick(TldrCard card, {bool reveal = false}) {
    final brief = _tileSlot(_layout, TldrWidget.brief);
    if (brief==null || !DashboardFilter(brief.options, _day!.now).accepts(card)) {
      openTldrCard(context, card, write: core.tileTrim(_drafts.remove(card.replyKey)));
      return;
    }
    setState(() => _select(core.TileAction.pick, card: card));
    if (reveal) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _spotlight.currentContext;
        if (target != null) _revealWidget(target);
      });
    }
  }

  Future<void> _mark(List<TldrCard> cards, TldrCard? selected, List<TldrCard> unread) async {
    if (_marking) return;
    final start = _selection;
    setState(() => _marking = true);
    final ok = await _day!.markRead(cards);
    if (!mounted) return;
    setState(() {
      _marking = false;
      final result = core.tileMark(
        sameSource: _selection.source == start.source,
        samePick: (_selection.picked, _selection.missed) == (start.picked, start.missed),
        selected: cards.contains(selected), ok: ok,
        marked: cards.length, unread: unread.length, position: cards.isEmpty ? -1 : unread.indexOf(cards.first),
      );
      if (!result.apply) return;
      final next = result.next;
      _select(core.TileAction.pick, card: next == null ? null : unread[next], missed: true);
    });
    if (!ok) toast(context, 'Couldn’t mark all selected conversations as read.'.t, tone: GlacierToastTone.danger);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final day = _day!;
    final editing = _editing != null;
    if (editing || !TickerMode.valuesOf(context).enabled || !_layout.has(TldrWidget.brief)) day.focusReplies(null);
    final view = ColoredBox(
      color: t.color('glacier-bg'),
      child: LayoutBuilder(builder: (context, box) {
        final pad = (box.maxWidth * .032).clamp(16.0, 32.0);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(height: MediaQuery.paddingOf(context).top),
          if (editing)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: pad, vertical: 11),
              child: Center(child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1200),
                child: _EditBar(
                  add: _choices.isNotEmpty ? _add : null,
                  undo: _editor.undo.isEmpty ? null : _undoChange,
                  reset: () => _updateEditor(_apply(core.DashboardAction.reset)),
                  cancel: _finish,
                  save: () => _finish(save: true),
                ),
              )),
            ),
          Expanded(
            child: _NoTopPadding(
              child: SingleChildScrollView(
                key: const ValueKey('tldr-scroll'),
                padding: EdgeInsets.fromLTRB(pad, editing ? 8 : 16, pad, pad + MediaQuery.paddingOf(context).bottom),
                child: Center(child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1200),
                  child: ListenableBuilder(
                    // Keep drafts and scroll positions while a conversation covers the pane.
                    listenable: TickerMode.valuesOf(context).enabled ? day : Listenable.merge(const []),
                    builder: (context, _) {
                      final loading = day.reading && day.cards.isEmpty && !editing;
                      final layout = _editing ?? _layout;
                      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        if (!editing) ...[
                          _Head(day: day, edit: _edit, week: _week, showWeek: _progress, standalone: widget.standalone),
                          if (widget.scope == null) ...[const FollowedTopicStrip(), const SearchDigestStrip()],
                          const SizedBox(height: 16),
                        ],
                        if (loading && !_showStandIns)
                          Skeleton(
                            key: const ValueKey('tldr-reading'),
                            label: 'Reading the last day…',
                            child: _TldrGrid(
                              layout: layout,
                              children: {for (final slot in layout.slots) slot.key: const Bone(height: double.infinity)},
                              configure: _configure,
                              onChanged: null,
                              reveal: null,
                            ),
                          )
                        else if (loading)
                          Boned(
                            key: const ValueKey('tldr-reading'),
                            label: 'Reading the last day…',
                            child: _panels(context, [for (var i = 0; i < 6; i++) _standIn(i)], layout),
                          )
                        else
                          _panels(context, day.cards, layout),
                        if (!editing && day.reading && !loading)
                          Tr('Reading the last day…', key: const ValueKey('tldr-reading'), style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
                      ]);
                    },
                  ),
                )),
              ),
            ),
          ),
        ]);
      }),
    );
    return CallbackShortcuts(
      bindings: editing ? {
        const SingleActivator(LogicalKeyboardKey.escape): _finish,
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _undoChange,
        const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): _undoChange,
      } : const {},
      child: Focus(focusNode: _editorFocus, canRequestFocus: editing, skipTraversal: true, child: widget.standalone
          ? PopScope(
              canPop: !editing,
              onPopInvokedWithResult: (popped, _) {
                if (!popped && editing) _finish();
              },
              child: view,
            )
          : view),
    );
  }

  void _selectSource(TldrKind? value) => setState(() => _select(core.TileAction.source, source: value));

  void _pickConversation(TldrCard card) {
    setState(() => _select(core.TileAction.conversation, card: card));
    _pick(card, reveal: true);
  }

  Widget _panels(BuildContext context, List<TldrCard> cards, TldrLayout layout) {
    final t = context.tokens;
    final day = _day!;
    day.clockSensitive = core.panelClock([for (final s in layout.slots) (id: s.id.name, hours: s.options.hours)]);
    if (layout.slots.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Center(child: _Action(icon: Lucide.plus, words: 'Add widget'.t, onPressed: () {
          if (_editing == null) _edit();
          _add();
        })),
      );
    }
    // Give panels with the same settings one view of this reading. Rebuild
    // it on the next pass so a source change or a moving time window applies.
    final hasBrief = layout.has(TldrWidget.brief);
    final now = day.now;
    final selections = <TldrOptions, List<TldrCard>>{};
    List<TldrCard> filtered(TldrOptions options) =>
        selections[options] ??= DashboardFilter(options, now).cards(cards);
    final index = {for (final c in cards) c.key: c};
    List<TldrCard> ofKeys(List<String> keys) => [for (final k in keys) ?index[k]];
    final view = core.dashboardThreads(
      day: jsonEncode([for (final c in cards) {
        'source': c.sourceId, 'thread': c.key, 'network': c.networkId, 'kind': c.kind.name,
        'last': c.last.millisecondsSinceEpoch, 'unread': c.unread, 'mentioned': c.mentioned,
      }]),
      layout: layout.encode(),
      selection: _selection,
      now: now.millisecondsSinceEpoch,
    )!;
    final scope = ofKeys(view.all);
    final unread = ofKeys(view.unread);
    final visible = ofKeys(view.visible);
    final selected = index[view.selected];
    if (_editing == null && hasBrief && TickerMode.valuesOf(context).enabled) day.focusReplies(selected);
    final queue = ofKeys(view.queue);
    void mark(List<TldrCard> items) => unawaited(_mark(items, selected, unread));
    void browse() => setState(() => _select(core.TileAction.browse, card: scope.firstOrNull));
    Widget brief(TldrSlot slot) {
      final quiet = cards.isEmpty
          ? _Empty(day: day)
          : scope.isEmpty && _source == null
          ? _Quiet(icon: Lucide.sparkles, words: 'No matching messages'.t)
          : _CaughtUpCard(filtered: _source != null, onBrowse: browse, fresh: _showed);
      if (selected != null) _showed = true;
      return KeyedSubtree(
        key: _spotlight,
        child: _BriefDeck(
          count: selected == null ? 0 : queue.length,
          kind: selected?.kind,
          child: Passage(place: selected == null, at: selected == null ? 1 : 0, axis: Axis.vertical, reach: 10, child: selected == null
              ? slot.options.title.isEmpty
                    ? quiet
                    : _Panel(id: slot.id, child: quiet)
              : _Feature(
                  key: ValueKey('tldr-spotlight-${selected.key}'),
                  card: selected,
                  queue: queue,
                  onPick: _editing == null ? _pick : null,
                  summary: day.summaryOf(selected),
                  replies: day.repliesOf(selected),
                  onMark: _marking ? null : () => mark([selected]),
                  draft: _drafts[selected.replyKey],
                  onDraft: (value) => setState(() {
                    if (value == null) {
                      _drafts.remove(selected.replyKey);
                    } else {
                      _select(core.TileAction.pick, card: selected);
                      _drafts[selected.replyKey] = value;
                    }
                  }),
                ).controlMotion(context, ControlEffect.deck, value: selected.key, onInsert: true)),
        ),
      );
    }

    Widget inbox() {
      final scope = ofKeys(view.inboxAll);
      final unread = ofKeys(view.inboxUnread);
      final onlyMentions = view.onlyMentions;
      final list = ofKeys(view.inbox);
      return _Panel(
        id: TldrWidget.mentions,
        title: onlyMentions ? null : 'All threads'.t,
        count: onlyMentions ? view.mentions : null,
        trailing: view.mentions == 0 ? null : (compact) => _Action(
          iconOnly: compact,
          icon: onlyMentions ? Lucide.messageSquare : Lucide.atSign,
          words: onlyMentions ? 'All threads'.t : 'Mentions'.t,
          onPressed: () => setState(() => _select(core.TileAction.mentions)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (!onlyMentions && scope.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: _Filters(
                all: scope.length, unread: unread.length, unreadOnly: _unreadOnly,
                onChanged: (value) => setState(() => _select(core.TileAction.filter, unread: value, card: selected)),
                onMark: _marking ? null : () => mark(unread),
              ),
            ),
          const SizedBox(height: 6),
          Expanded(child: list.isEmpty
            ? _Quiet(icon: Lucide.atSign, words: 'Nothing missed'.t)
            : _Threads(
                key: ValueKey('tldr-inbox-$_source-$_unreadOnly-$onlyMentions'),
                rows: [
                  for (final c in list)
                    TldrCardView(
                      key: ValueKey(c.key),
                      card: c,
                      selected: hasBrief && c == selected,
                      showMention: onlyMentions,
                      summary: onlyMentions ? null : day.summaryOf(c),
                      draft: _drafts[c.replyKey],
                      onPick: () => _pick(c, reveal: true),
                      onContinue: () {
                        openTldrCard(context, c, write: core.tileTrim(_drafts[c.replyKey]));
                        setState(() => _drafts.remove(c.replyKey));
                      },
                      onMark: _marking ? null : () => mark([c]),
                    ),
                ],
              )),
        ]),
      );
    }

    late final panels = _projections.read(day.cards, layout, now);
    Widget projected(TldrSlot slot, Widget Function(_PanelRows rows) show) => FutureBuilder<_PanelRows>(
      key: ValueKey((panels, slot.key)),
      future: panels,
      builder: (context, result) => result.hasData ? show(result.requireData) : const Bone(height: double.infinity),
    );

    Widget content(TldrSlot slot) {
      final id = slot.id;
      final options = slot.options;
      final editing = _editing != null;
      late final filter = DashboardFilter(options, now);
      late final items = filter.timeline(day.cards);
      // Keep the renderer exhaustive so a newly saved widget always has a view.
      return switch (id) {
        TldrWidget.walletActions || TldrWidget.walletBalances => _walletAllowed
            ? _WalletWidget(kind: id, editing: editing)
            : _Panel(id: id, child: _Quiet(icon: id.icon, words: 'Wallet unavailable'.t)),
        TldrWidget.brief => brief(slot),
        TldrWidget.mentions => inbox(),
        TldrWidget.unread => _Metrics(
          cards: filtered(options),
          scope: widget.scope,
          source: _source,
          onChanged: _selectSource,
        ),
        TldrWidget.upcoming => _Upcoming(day: day),
        TldrWidget.dms || TldrWidget.circles || TldrWidget.chats || TldrWidget.missed || TldrWidget.recent => _ConversationList(
          id: id,
          cards: filtered(options),
          onPick: _pickConversation,
        ),
        TldrWidget.live || TldrWidget.seatingChart => _Live(day, editing),
        TldrWidget.planChanges => _PlanChanges(day, items),
        TldrWidget.callRewind => _CallRewind(day, items),
        TldrWidget.handoffs => ListenableBuilder(listenable: ChatLinks.instance, builder: (context, _) => _handoffs(context, items)),
        TldrWidget.buriedMentions => Builder(builder: (context) => _buriedMentions(context, items)),
        TldrWidget.contextZoom => Builder(builder: (context) => _contextZoom(context, items)),
        TldrWidget.linkEchoes => projected(slot, (rows) => _linkEchoes(context, rows.links(slot))),
        TldrWidget.replyBranches => projected(slot, (rows) => _replyBranches(context, rows.trees(slot))),
        TldrWidget.topicTides => projected(slot, (rows) => _topicTides(context, rows.tides(slot), now)),
        TldrWidget.favorites => _favoritesPanel(day, filter, options, () => _configure(slot)),
        TldrWidget.drafts => _Drafts(
          filter.cards(day.conversations),
          _drafts,
          (key) => setState(() => _drafts.remove(key)),
          options,
        ),
        TldrWidget.needsReply => projected(slot, (rows) => _Panel(
          id: id,
          child: _Messages(rows.messages(slot), options, empty: 'All caught up'.t, icon: id.icon, day: editing ? null : day, compactTitle: slot.title),
        )),
        TldrWidget.feed => projected(slot, (rows) => _Panel(
          id: id,
          child: _Messages(rows.messages(slot), options, empty: 'No matching messages'.t, icon: id.icon, reminders: true),
        )),
        TldrWidget.trending => projected(slot, (rows) => _Panel(id: id, child: _Topics(rows.topics(slot), options))),
        TldrWidget.followUps => projected(slot, (rows) => _FollowUps(rows.messages(slot), options, day)),
        TldrWidget.activity => _Panel(id: id, child: _Pulse(items, now, options)),
        TldrWidget.decisions => _Panel(
          id: id,
          child: Builder(builder: (context) => _Decisions(items, options, !editing && Summaries.chosen(day.app) && TickerMode.valuesOf(context).enabled)),
        ),
        TldrWidget.media => projected(slot, (rows) => _Media(rows.messages(slot), options)),
        TldrWidget.frontPage => _FrontPage(cards: filtered(options), day: day, options: options, still: editing),
      };
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TldrGrid(
          layout: layout,
          children: {for (final s in layout.slots) s.key: _WidgetStyle(slot: s, child: content(s))},
          configure: _configure,
          onChanged: _editing == null ? null : _change,
          reveal: _added,
        ),
        if (core.tileSummary(
          editing: _editing != null, visible: [for (final c in visible) day.summaryOf(c) != null],
          brief: hasBrief, mentions: layout.has(TldrWidget.mentions),
        ))
          Padding(
            padding: EdgeInsetsDirectional.only(start: t.space(1), top: t.space(3)),
            child: Row(
              children: [
                AppIcon(Lucide.shieldCheck, size: 14, wash: false, color: t.color('app-ink-3')),
                SizedBox(width: t.space(1)),
                Flexible(
                  child: Text(
                    SummarySync.instance.sending || SummarySync.instance.hasReceived
                        ? 'Summaries from your devices'.t
                        : 'Summaries stay on this device'.t,
                    style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The page below the room kept for a notch. From a context of its own: taking the room away follows every measure of
/// the window, and the whole dashboard would be made again at each step of its edge, under an open conversation too.
class _NoTopPadding extends StatelessWidget {
  const _NoTopPadding({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => MediaQuery.removePadding(context: context, removeTop: true, child: child);
}

Color _accent(Tokens t, TldrKind kind) => switch (kind) {
  TldrKind.circle => t.graphite ? t.unreadBlue : t.isDark ? const Color(0xff90acff) : t.unread,
  TldrKind.dm => t.isDark ? const Color(0xff70d9bc) : const Color(0xff087765),
  TldrKind.chat => t.isDark ? const Color(0xffffb36e) : const Color(0xffab500b),
};

// A connected account may supply a count for messages it has not downloaded yet.
List<core.PanelCard> _panelCards(List<TldrCard> cards) => [
  for (final c in cards) (kind: c.kind.name, count: c.count, unread: c.unread, missed: c.missed, last: c.last.microsecondsSinceEpoch),
];
String _messages(int n) => n == 1 ? '1 message'.t : '{n} messages'.tf({'n': n});

// A new message changes the contents of both panes. Keep the scrolling,
// keyboard and gesture widgets mounted with the same configuration.
class _PanelScroll extends InheritedWidget {
  const _PanelScroll({required this.contents})
      : super(child: const SingleChildScrollView(primary: false, child: _ScrollBody()));

  final Widget contents;

  @override
  bool updateShouldNotify(_PanelScroll oldWidget) => contents != oldWidget.contents;
}

class _ScrollBody extends StatelessWidget {
  const _ScrollBody();

  @override
  Widget build(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_PanelScroll>()!.contents;
}

/// The threads, each made as it comes near the window: a day holds up to sixty, and the panel shows five. What scrolls
/// them stays mounted as it is, as in [_PanelScroll].
class _Threads extends StatefulWidget {
  const _Threads({super.key, required this.rows});
  final List<TldrCardView> rows;

  @override
  State<_Threads> createState() => _ThreadsState();
}

class _ThreadsState extends State<_Threads> {
  /// The threads read since the list before: their ticks are drawn in. One made again as it is scrolled back to has had
  /// its own.
  final _ticked = <String>{};
  Set<String> _missed = const {};

  @override
  void initState() {
    super.initState();
    _look();
  }

  @override
  void didUpdateWidget(_Threads old) {
    super.didUpdateWidget(old);
    if (!identical(widget.rows, old.rows)) _look();
  }

  void _look() {
    final changes = core.tileTicks(_missed.toList(), [
      for (final row in widget.rows) (key: row.card.key, missed: row.card.missed),
    ]);
    _missed = changes.missed.toSet();
    _ticked.addAll(changes.ticked);
    if (_ticked.isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => _ticked.clear());
  }

  @override
  Widget build(BuildContext context) => _ThreadRows(widget.rows, _ticked);
}

class _ThreadRows extends InheritedWidget {
  const _ThreadRows(this.rows, this.ticked) : super(child: const _ThreadWindow());
  final List<TldrCardView> rows;
  final Set<String> ticked;

  @override
  bool updateShouldNotify(_ThreadRows oldWidget) => rows != oldWidget.rows;
}

class _ThreadWindow extends StatefulWidget {
  const _ThreadWindow();

  @override
  State<_ThreadWindow> createState() => _ThreadWindowState();
}

class _ThreadWindowState extends State<_ThreadWindow> {
  /// All of the threads are made once the keyboard has been on one: it goes from thread to thread by where they stand,
  /// in view or not, and the focus comes back to the last it was on. Were that one gone, the focus would fall to what
  /// had it before, the button that marks them all as read.
  bool _all = false;

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onFocusChange: (on) {
          if (on && !_all) setState(() => _all = true);
        },
        child: CustomScrollView(
          primary: false,
          // Further than sixty threads reach.
          scrollCacheExtent: _all ? const ScrollCacheExtent.pixels(100000) : null,
          slivers: const [SliverPadding(padding: EdgeInsets.symmetric(horizontal: 10), sliver: _ThreadList())],
        ),
      );
}

class _ThreadList extends StatelessWidget {
  const _ThreadList();

  @override
  Widget build(BuildContext context) => SliverList.list(
    // _ThreadWindow keeps every row mounted once keyboard focus enters.
    // Until then a row has no editor or other offscreen state to retain.
    addAutomaticKeepAlives: false,
    children: context.dependOnInheritedWidgetOfExactType<_ThreadRows>()!.rows,
  );
}

class _Head extends StatelessWidget {
  const _Head({required this.day, required this.edit, required this.week, required this.showWeek, required this.standalone});
  final TldrDay day;
  final TldrWeek? week;
  final VoidCallback edit, showWeek;
  final bool standalone;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final scope = day.scope;
    final cards = day.cards;
    final title = Semantics(header: true, child: Text('TL;DR', style: pageText(t, t.lenOf('1.875rem'), weight: 'bold', tracking: -1.4, color: t.color('app-ink'), height: 1.15)));
    final details = Text('The last 24 hours'.t, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3')));
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 920 && scope == null;
      final editAction = _Action(key: const ValueKey('tldr-edit'), icon: Lucide.pencilLine, words: 'Edit layout'.t,
        iconOnly: box.maxWidth < (scope == null ? 300 : 540), onPressed: edit);
      final actions = ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 308),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (day.thought && cards.isNotEmpty && Summaries.chosen(day.app))
            _Action(key: const ValueKey('tldr-retry'), icon: Lucide.refreshCw, words: 'Resummarize'.t,
                iconOnly: true, onPressed: day.resummarize),
          Flexible(child: _SummaryProgress(day: day, week: week, onPressed: scope == null ? showWeek : null)),
        ]),
      );
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          if (standalone || scope != null && !AppShell.wideOf(context))
            IconTap(key: const ValueKey('tldr-back'), icon: Lucide.arrowLeft, label: 'Back', size: 22,
              onPressed: () => Navigator.of(context).maybePop()),
          title,
          SizedBox(width: t.space(3)),
          if (scope != null)
            Expanded(child: Text(ownWords(scope.name ?? ''), maxLines: 1, overflow: TextOverflow.ellipsis,
                style: pageText(t, t.fontSize('md'), weight: 'medium', color: t.color('app-ink-2'))))
          else if (wide) Expanded(child: details),
          if (scope != null && day.sources.isNotEmpty) ...[
            _Action(key: const ValueKey('tldr-sources'), icon: Lucide.listFilter, words: 'Sources'.t,
              iconOnly: box.maxWidth < 540,
              color: core.tileSources(day.sources.map(day.shown).toList()).all ? null : _accent(t, TldrKind.circle),
              onPressed: () => showMembersDrawer(context, title: 'Include in TL;DR'.t, subtitle: scope.name,
                  list: (_) => _Sources(day: day))),
            if (box.maxWidth >= 540) SizedBox(width: t.space(3)),
          ],
          // In the compact dashboard the edit label takes the room left by
          // the title and menu. A long translation can then ellipsize.
          if (scope == null && !wide)
            Expanded(child: Align(alignment: AlignmentDirectional.centerEnd, child: editAction))
          else
            editAction,
          if (scope != null || !standalone)
            IconTap(key: const ValueKey('tldr-more'), icon: Lucide.ellipsis, label: 'More', size: 18, box: 36,
                color: t.color('app-ink-2'), onPressed: () => scope != null
                    ? showDashboardMenu(context, scope)
                    : showChoices(context, title: 'TL;DR', choices: [
                        Choice('Remove TL;DR dashboard', Lucide.layoutGrid, () => day.app.setFlag(tldrChoice, false), hint: 'Your layout will be kept.'),
                      ])),
          if (wide) ...[
            SizedBox(width: t.space(3)),
            actions,
          ],
        ]),
        if (!wide) ...[
          SizedBox(height: t.space(2)),
          if (box.maxWidth >= 620)
            Row(children: [Expanded(child: details), actions])
          else ...[
            details,
            if (scope == null) SizedBox(height: t.space(1)),
            Align(alignment: AlignmentDirectional.centerEnd, child: actions),
          ],
        ],
      ]);
    });
  }
}



class _CaughtUpCard extends StatelessWidget {
  const _CaughtUpCard({required this.filtered, required this.onBrowse, this.fresh = false});
  final bool filtered;

  /// The last was read just now, with this on the way in: its second tick is drawn.
  final bool fresh;
  final VoidCallback onBrowse;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final mint = _accent(t, TldrKind.dm);
    return Container(
      key: const ValueKey('tldr-caught-up'),
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: t.space(5), vertical: t.space(8)),
      decoration: BoxDecoration(
        color: t.color('app-paper-2'),
        border: Border.all(color: t.color('app-rule')),
        borderRadius: BorderRadius.circular(lookCorner(t, '1.2rem')),
      ),
      child: Center(child: SingleChildScrollView(primary: false, child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 48, height: 48,
          decoration: BoxDecoration(shape: BoxShape.circle, color: mint.withValues(alpha: .11)),
          alignment: Alignment.center,
          child: IconChange(Lucide.checkCheck, from: fresh ? Lucide.check : null, size: 26, wash: false, color: mint),
        ),
        SizedBox(height: t.space(4)),
        Tr('You’re all caught up', textAlign: TextAlign.center,
            style: pageText(t, t.lenOf('1.25rem'), weight: 'semibold', tracking: -.5, color: t.color('app-ink'))),
        SizedBox(height: t.space(4)),
        _Pill(
          words: filtered ? 'Show all sources'.t : 'Browse read threads'.t,
          ink: t.color('app-ink-2'), primary: false, onPressed: onBrowse,
        ),
      ]))),
    );
  }
}

const _white = Color(0xffffffff);
const _night = Color(0xff0b1321);

String _line(TldrLine line) => line.who.isEmpty ? line.text : '${line.who}: ${line.text}';

void _cardMenu(BuildContext context, TldrCard card, VoidCallback? mark, VoidCallback? resume) {
  // What is chosen goes by the dashboard: the thread may be read on another device meanwhile, and be too far down the
  // list to be there still ([_Threads]).
  final page = context.findAncestorStateOfType<_TldrDashboardState>()?.context ?? context;
  final events = card.messages.toList();
  final followUp = core.tileReminder(
    [for (final m in events) m.id != null],
    [for (final m in events) m.line == card.replyLines.lastOrNull],
  );
  showChoices(
    context,
    choices: [
      Choice('Open thread', Lucide.messageSquare, () => openTldrCard(page, card)),
      if (followUp != null)
        Choice('Follow up', Lucide.bell, () => _remind(page, (card: card, event: events[followUp]))),
      if (resume != null) Choice('Continue draft', Lucide.penLine, resume),
      if (card.missed && mark != null) Choice('Mark as read', Lucide.checkCheck, mark),
    ],
  );
}

/// The rear cards share the widget's allotted space so their edges never
/// overlap a resize handle or the next row. Only the top card is interactive.
class _BriefDeck extends StatelessWidget {
  const _BriefDeck({required this.count, required this.kind, required this.child});
  final int count;
  final TldrKind? kind;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final options = _WidgetStyle.of(context).options;
    final base = t.color('app-paper-2');
    final accent = options.tone == WidgetTone.auto ? _accent(t, kind ?? TldrKind.circle) : options.ink(t);
    final radius = BorderRadius.circular(lookCorner(t, '1.1rem'));
    final layers = (count - 1).clamp(0, 2);
    Color tint(double opacity) => Color.alphaBlend(accent.withValues(alpha: opacity), base);
    final edge = Border.all(color: Color.alphaBlend(accent.withValues(alpha: .16), t.color('app-rule')));
    final shadow = layers == 0 ? null : const [BoxShadow(color: Color(0x40081120), offset: Offset(0, 2), blurRadius: 6)];
    return LayoutBuilder(
      builder: (context, box) {
        final step = box.maxHeight < 310 ? 5.0 : 7.0;
        final inset = (box.maxWidth * .035).clamp(10.0, 16.0);
        return Stack(
          fit: StackFit.expand,
          children: [
            for (int i = layers; i > 0; i--)
              Positioned(
                bottom: step * (layers - i),
                height: 52,
                left: inset * i,
                right: inset * i,
                child: DecoratedBox(
                  key: ValueKey('tldr-brief-back-$i'),
                  decoration: BoxDecoration(
                    color: tint(i == 1 ? .26 : .13),
                    borderRadius: radius,
                    border: edge,
                    boxShadow: const [BoxShadow(color: Color(0x29081120), offset: Offset(0, 2), blurRadius: 4)],
                  ),
                ),
              ),
            Positioned.fill(
              bottom: layers * step,
              child: DecoratedBox(
                key: const ValueKey('tldr-brief-face'),
                decoration: kind == null
                    ? BoxDecoration(borderRadius: radius, color: base, border: Border.all(color: t.color('app-rule')), boxShadow: shadow)
                    : GradientBox(
                        borderRadius: radius,
                        color: base,
                        gradient: LinearGradient(
                          begin: AlignmentDirectional.topStart,
                          end: AlignmentDirectional.bottomEnd,
                          colors: [tint(t.isDark ? .18 : .13), tint(.065), base],
                          stops: const [0, .54, 1],
                        ),
                        border: edge,
                        boxShadow: shadow,
                      ),
                child: ClipRRect(borderRadius: radius, child: child),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Feature extends StatelessWidget {
  const _Feature({
    super.key,
    required this.card,
    required this.queue,
    required this.onPick,
    required this.summary,
    required this.replies,
    required this.onMark,
    required this.draft,
    required this.onDraft,
  });
  final TldrCard card;
  final List<TldrCard> queue;
  final ValueChanged<TldrCard>? onPick;
  final String? summary, draft;
  final List<String>? replies;
  final VoidCallback? onMark;
  final ValueChanged<String?> onDraft;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = card;
    final style = _WidgetStyle.of(context);
    final lines = c.replyLines;
    final newest = lines.last;
    final detail = summary ?? (lines.length > 1 ? _line(lines[lines.length - 2]) : null);
    final target = c.opens;
    final source = c.kind == TldrKind.circle && target is VoiceChannel ? '#${target.name}' : c.where;
    final author = [?source, if (c.kind != TldrKind.dm || newest.mine) newest.who].where((s) => s.isNotEmpty).join(' · ');
    final choices = replies ?? const [];
    final index = queue.indexOf(c);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final ink = t.color('app-ink');
    final secondary = t.color('app-ink-2');
    void open([String? submitted]) {
      // The keyboard can submit the last edit before onDraft has rebuilt this card.
      openTldrCard(context, c, write: core.spaceNonempty(submitted ?? draft ?? ''));
      if (draft != null) onDraft(null);
    }

    Widget step(int delta) => ClipOval(child: DecoratedBox(
      decoration: BoxDecoration(shape: BoxShape.circle, color: ink.withValues(alpha: .12)),
      child: IconTap(
        key: ValueKey(delta < 0 ? 'tldr-previous' : 'tldr-next'),
        icon: (delta < 0) != rtl ? Lucide.chevronLeft : Lucide.chevronRight,
        label: delta < 0 ? 'Previous'.t : 'Next'.t, size: 17, box: 36, color: ink,
        onPressed: () => onPick?.call(queue[core.tileStep(position: index, delta: delta, count: queue.length)]),
      ),
    ));

    return MenuTarget(
      open: () => _cardMenu(context, c, onMark, core.spaceNonempty(draft ?? '') != null ? open : null),
      child: LayoutBuilder(builder: (context, box) {
        final accent = style.options.tone == WidgetTone.auto ? _accent(t, c.kind) : style.options.ink(t);
        final side = (box.maxWidth * .05).clamp(12.0, 24.0);
        final compact = box.maxWidth < 375 || MediaQuery.textScalerOf(context).scale(14) > 17;
        final small = box.maxWidth < 265 || box.maxWidth < MediaQuery.textScalerOf(context).scale(230);
        return Padding(
            padding: EdgeInsets.symmetric(horizontal: side - t.space(2), vertical: 6 + style.options.spacing),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                AppIcon(Lucide.sparkles, color: accent, size: 20, wash: false),
                const SizedBox(width: 7),
                Expanded(child: Text(c.missed || style.options.title.isNotEmpty ? style.title : 'Already read'.t, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: pageText(t, t.fontSize('sm') + 1, color: ink, weight: 'semibold'))),
                if (!small || queue.length > 1)
                  ConstrainedBox(constraints: BoxConstraints(maxWidth: box.maxWidth * .36), child:
                    Semantics(label: c.missed ? 'Reply queue'.t : 'Read'.t, child:
                      Text('{n} of {total}'.tf({'n': index + 1, 'total': queue.length}), textAlign: TextAlign.end,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: secondary)))),
              ]),
              const SizedBox(height: 2),
              Expanded(child: Align(alignment: AlignmentDirectional.centerStart,
                child: _PanelScroll(contents: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  GlacierPressable(
                    key: const ValueKey('tldr-open'),
                    onPressed: open,
                    semanticLabel: 'Open thread'.t,
                    builder: (context, state) => Container(
                      padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: 4),
                      decoration: BoxDecoration(
                        color: state.pressed || state.focused ? ink.withValues(alpha: .10) : null,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Row(children: [
                          _Face(card: c, size: 26),
                          const SizedBox(width: 8),
                          Expanded(child: Text.rich(TextSpan(children: [
                            TextSpan(text: ownWords(c.title), style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink)),
                            if (author.isNotEmpty) TextSpan(text: '  ${ownWords(author)}', style: pageText(t, t.fontSize('xs'), color: secondary)),
                          ]), maxLines: 1, overflow: TextOverflow.ellipsis)),
                          if (!compact) Text(listWhen(newest.at), style: pageText(t, t.fontSize('xs'), color: secondary)),
                          const SizedBox(width: 4),
                          AppIcon(rtl ? Lucide.chevronLeft : Lucide.chevronRight, size: 15, wash: false, color: secondary),
                        ]),
                        const SizedBox(height: 9),
                        Text('“${ownWords(newest.text)}”', maxLines: box.maxHeight < 330 ? 2 : 3, overflow: TextOverflow.ellipsis,
                            style: pageText(t, t.lenOf(compact ? '1.25rem' : '1.625rem'), weight: 'semibold', color: ink, height: 1.16, tracking: -.65)),
                        if (detail != null) ...[
                          const SizedBox(height: 6),
                          Text(ownWords(detail), maxLines: box.maxHeight < 330 ? 2 : 3, overflow: TextOverflow.ellipsis,
                              style: pageText(t, t.fontSize('sm'), color: secondary, height: 1.35)),
                        ],
                      ]),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Padding(padding: EdgeInsets.symmetric(horizontal: t.space(2)), child: draft != null
                    ? _Draft(key: ValueKey(c.replyKey), words: draft!, onChanged: onDraft, onContinue: open, ink: ink)
                    : Wrap(key: ValueKey('tldr-replies-${c.key}'), spacing: 6, runSpacing: 6, children: [
                        if (choices.isEmpty)
                          _Pill(words: 'Write a reply'.t, ink: ink, primary: true, onPressed: () => onDraft('')),
                        for (final (i, words) in choices.indexed)
                          _Pill(words: words, ink: ink, primary: i == 0, label: 'Reply: {words}'.tf({'words': words}), onPressed: () => onDraft(words)),
                      ])),
                ])),
              )),
              const SizedBox(height: 10),
              Padding(
                padding: EdgeInsetsDirectional.only(end: t.space(2)),
                child: Row(children: [
                Expanded(child: Align(alignment: AlignmentDirectional.centerStart, child: c.missed
                  ? _Action(key: const ValueKey('tldr-mark'), icon: Lucide.checkCheck, words: 'Mark read'.t,
                      color: secondary, iconOnly: compact, onPressed: onMark)
                  : const SizedBox(height: 36))),
                // Keep the resize grip clear of the preview controls in edit mode.
                if (onPick == null)
                  const SizedBox(width: 40)
                else if (queue.length > 1) ...[step(-1), const SizedBox(width: 6), step(1)],
              ])),
            ]),
          );
      }),
    );
  }
}

/// Draft here, then review and send through the conversation's own composer.
class _Draft extends StatelessWidget {
  const _Draft({super.key, required this.words, required this.onChanged, required this.onContinue, required this.ink});
  final String words;
  final ValueChanged<String?> onChanged;
  final ValueChanged<String> onContinue;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Row(children: [
      Expanded(child: GlacierInput(
        key: const ValueKey('tldr-draft'),
        defaultValue: words, autoFocus: true,
        placeholder: 'Write a reply'.t, ariaLabel: 'Write a reply'.t,
        onChange: onChanged,
        onSubmitted: (value) { if (core.spaceNonempty(value) != null) onContinue(value); },
      )),
      IconTap(icon: Lucide.x, size: 17, box: 36, color: ink, label: 'Discard draft', onPressed: () => onChanged(null)),
      IconTap(key: const ValueKey('tldr-continue'), icon: rtl ? Lucide.arrowLeft : Lucide.arrowRight, size: 18, box: 36, color: ink,
          label: 'Continue in thread', onPressed: core.spaceNonempty(words) == null ? null : () => onContinue(words)),
    ]);
  }
}

class _Filters extends StatefulWidget {
  const _Filters({required this.all, required this.unread, required this.unreadOnly, required this.onChanged, required this.onMark});
  final int all, unread;
  final bool unreadOnly;
  final ValueChanged<bool> onChanged;
  final VoidCallback? onMark;

  @override
  State<_Filters> createState() => _FiltersState();
}

class _FiltersState extends State<_Filters> {
  @override
  Widget build(BuildContext context) => DrawnFor(
    of: [widget.all, widget.unread, widget.unreadOnly, widget.onMark != null, context.tokens],
    builder: _controls,
  );

  // A new message can change which cards these actions affect without
  // changing the counts. Dispatch to the latest callbacks on each press.
  Widget _controls(BuildContext context) {
    final t = context.tokens;
    final all = widget.all, unread = widget.unread;
    return LayoutBuilder(builder: (context, box) => Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(child: GlacierSegmentedControl(
          size: GlacierSegmentedSize.sm,
          value: widget.unreadOnly ? 'unread' : 'all',
          onValueChange: (value) => widget.onChanged(value == 'unread'),
          options: [
            GlacierSegmentedOption(value: 'all', label: Text('${'All'.t}  $all', maxLines: 1, overflow: TextOverflow.ellipsis)),
            GlacierSegmentedOption(value: 'unread', label: Text.rich(TextSpan(children: [
              TextSpan(text: '${'Unread'.t}  '),
              TextSpan(text: '$unread', style: TextStyle(color: _accent(t, TldrKind.circle))),
            ]), maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
        )),
        if (unread > 0) ...[
          const SizedBox(width: 4),
          ConstrainedBox(constraints: BoxConstraints(maxWidth: math.max(40, box.maxWidth * .38)),
            child: _Action(key: const ValueKey('tldr-mark-all'), icon: Lucide.checkCheck, words: 'Mark all read'.t,
              iconOnly: box.maxWidth < MediaQuery.textScalerOf(context).scale(310),
              onPressed: widget.onMark == null ? null : () => widget.onMark?.call())),
        ],
      ],
    ));
  }
}

/// A compact thread preview. Selecting the row changes the spotlight without opening the thread.
class TldrCardView extends StatelessWidget {
  const TldrCardView({super.key, required this.card, required this.selected, required this.onPick, required this.onMark,
    this.summary, this.draft, this.onContinue, this.showMention = false});
  final bool showMention;
  final VoidCallback? onContinue;
  final TldrCard card;
  final String? summary, draft;
  final bool selected;
  final VoidCallback onPick;
  final VoidCallback? onMark;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = card;
    final accent = _accent(t, TldrKind.circle);
    final badge = c.mentioned ? _accent(t, TldrKind.chat) : accent;
    final muted = t.color('app-ink-3');
    final newest = showMention ? c.mention ?? c.replyLines.last : c.replyLines.last;
    final preview = showMention && c.mention != null ? _line(newest)
        : draft?.isNotEmpty == true ? "${'Draft'.t} · $draft" : summary ?? (newest.mine || c.kind != TldrKind.dm ? _line(newest) : newest.text);
    final kind = switch (c.kind) {
      TldrKind.circle => 'Circle'.t,
      TldrKind.dm => 'DM'.t,
      TldrKind.chat => 'Chat'.t,
    };
    final label = [
      c.title, kind, ?c.where, _messages(c.count),
      if (c.mentioned) 'Mentioned you'.t,
      if (c.missed) 'Missed'.t else 'Also in the last 24 hours'.t,
      if (c.missed) '{n} unread'.tf({'n': c.unread}),
      preview,
    ].join(', ');
    final radius = BorderRadius.circular(lookCorner(t, '0.75rem'));
    // The mark-read button in it handles its own presses. The card keeps the pointer's ground while that is over the
    // button: it is the one thing pointed at.
    return HoverTarget(whole: true, cursor: MouseCursor.defer, child: Container(
      margin: const EdgeInsets.only(bottom: 2),
      decoration: BoxDecoration(color: selected ? accent.withValues(alpha: .10) : null, borderRadius: radius),
      // The mark at the row's end stands inside the pressable, so the wash of a hover or a press reaches as far as the
      // selected one does.
      child: GlacierPressable(
        key: ValueKey('tldr-card-${c.key}'),
        onPressed: onPick, selected: selected, semanticLabel: label,
        onLongPress: () => _cardMenu(context, c, onMark, core.spaceNonempty(draft ?? '') != null ? onContinue : null),
        builder: (context, state) => HoverShape.none(child: Builder(builder: (context) => Container(
          // The ring is the row's own: not while the focus is on the button in it.
          foregroundDecoration: state.focused && Focus.of(context).hasPrimaryFocus ? BoxDecoration(border: Border.all(color: accent), borderRadius: radius) : null,
          decoration: BoxDecoration(color: state.pressed ? t.color('app-ink').withValues(alpha: .05) : null, borderRadius: radius),
          padding: EdgeInsetsDirectional.only(start: t.space(3)),
          child: Row(children: [
            Expanded(child: ExcludeSemantics(child: Row(children: [
              _Face(card: c, size: 35),
              const SizedBox(width: 10),
              Expanded(child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: EdgeInsets.symmetric(vertical: (showMention ? 6 : 0) + (_WidgetStyle.of(context).options.spacing / 2)),
                foregroundDecoration: selected ? null : BoxDecoration(border: Border(bottom: BorderSide(color: t.color('app-rule')))),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  LayoutBuilder(builder: (context, box) => Row(children: [
                    Expanded(child: Row(children: [
                      Flexible(child: Text(ownWords(c.title), maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: pageText(t, t.fontSize('sm') + 1, weight: c.missed ? 'semibold' : 'medium', tracking: -.25, color: selected ? accent : t.color('app-ink')))),
                      if (c.missed) ...[
                        SizedBox(width: t.space(2)),
                        UnreadBadge(key: ValueKey('tldr-unread-${c.key}'), count: c.unread, mentioned: c.mentioned, compact: true,
                            color: badge.withValues(alpha: .12), ink: badge),
                      ],
                    ])),
                    if (box.maxWidth >= MediaQuery.textScalerOf(context).scale(160)) ...[
                      SizedBox(width: t.space(2)),
                      Text(listWhen(showMention ? newest.at : c.last), style: pageText(t, t.fontSize('xs'), color: muted)),
                    ],
                  ])),
                  SizedBox(height: t.space(1)),
                  Text(ownWords(preview), key: summary != null ? ValueKey('tldr-summary-${c.key}') : null,
                      maxLines: showMention ? 2 : 1, overflow: TextOverflow.ellipsis,
                      style: pageText(t, t.fontSize('sm'), color: c.missed ? t.color('app-ink-2') : muted)),
                ]),
              )),
            ]))),
            SizedBox(width: t.space(2)),
            if (c.missed)
              _MarkThread(id: c.key, onMark: onMark)
            else
              _ReadMark(
                key: ValueKey('tldr-read-${c.key}'),
                fresh: context.getInheritedWidgetOfExactType<_ThreadRows>()?.ticked.contains(c.key) ?? false,
              ),
          ]),
        ))),
      ),
    ));
  }
}

// The button stays the same as the preview changes. Always mark the
// version of the thread currently on screen, including its newest message.
class _MarkThread extends StatefulWidget {
  const _MarkThread({required this.id, required this.onMark});
  final String id;
  final VoidCallback? onMark;

  @override
  State<_MarkThread> createState() => _MarkThreadState();
}

class _MarkThreadState extends State<_MarkThread> {
  @override
  Widget build(BuildContext context) => DrawnFor(
    of: [widget.id, widget.onMark != null],
    builder: (context) => IconTap(
      key: ValueKey('tldr-mark-${widget.id}'), icon: Lucide.circleCheck, label: 'Mark as read'.t, size: 17,
      color: context.tokens.color('app-ink-3'), onPressed: widget.onMark == null ? null : () => widget.onMark?.call(),
    ),
  );
}

/// The room of [_MarkThread] once the thread is read. One read just now ([fresh]) answers with a tick, which goes again.
class _ReadMark extends StatefulWidget {
  const _ReadMark({super.key, required this.fresh});
  final bool fresh;

  @override
  State<_ReadMark> createState() => _ReadMarkState();
}

class _ReadMarkState extends State<_ReadMark> {
  late bool _tick = widget.fresh;
  Timer? _over;

  @override
  void initState() {
    super.initState();
    if (_tick) _over = Timer(const Duration(seconds: 2), () => setState(() => _tick = false));
  }

  @override
  void dispose() {
    _over?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: context.tokens.lenOf('2.75rem'),
    child: _tick
        ? Center(child: AppIcon(Lucide.checkCheck, size: 17, wash: false, color: _accent(context.tokens, TldrKind.dm))
            .controlMotion(context, ControlEffect.markRead))
        : null,
  );
}

class _Action extends StatefulWidget {
  const _Action({super.key, required this.icon, required this.words, required this.onPressed, this.color, this.iconOnly = false});
  final LucideIcon icon;
  final String words;
  final VoidCallback? onPressed;
  final Color? color;
  final bool iconOnly;

  @override
  State<_Action> createState() => _ActionState();
}

class _ActionState extends State<_Action> {
  @override
  Widget build(BuildContext context) => DrawnFor(
    of: [widget.icon, widget.words, widget.color, widget.iconOnly, widget.onPressed != null, context.tokens],
    builder: _button,
  );

  Widget _button(BuildContext context) {
    final t = context.tokens;
    final ink = widget.color ?? t.color('app-ink-2');
    final icon = widget.icon, words = widget.words;
    final VoidCallback? onPressed = widget.onPressed == null ? null : () => widget.onPressed?.call();
    if (widget.iconOnly) return IconTap(icon: icon, box: 40, label: words, color: ink, onPressed: onPressed);
    return GlacierPressable(
      onPressed: onPressed,
      semanticLabel: words,
      builder: (context, state) => _actionLabel(context, state, icon, words, ink),
    );
  }
}

Widget _actionLabel(BuildContext context, PressState state, LucideIcon icon, String words, Color ink) {
  final t = context.tokens;
  return Container(
    constraints: const BoxConstraints(minHeight: 36),
    padding: EdgeInsets.symmetric(horizontal: t.space(2)),
    decoration: BoxDecoration(
      color: state.pressed || state.focused ? ink.withValues(alpha: .10) : null,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      AppIcon(icon, size: 16, color: ink, wash: false),
      Flexible(child: Padding(
        padding: const EdgeInsetsDirectional.only(start: 5),
        child: Text(words, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), weight: 'medium', color: ink)),
      )),
    ]),
  );
}

class _Pill extends StatefulWidget {
  const _Pill({super.key, required this.words, required this.ink, required this.primary, required this.onPressed, this.label});
  final String words;
  final String? label;
  final Color ink;
  final bool primary;
  final VoidCallback onPressed;

  @override
  State<_Pill> createState() => _PillState();
}

class _PillState extends State<_Pill> {
  @override
  Widget build(BuildContext context) => DrawnFor(
    of: [widget.words, widget.label, widget.ink, widget.primary, context.tokens],
    builder: _button,
  );

  Widget _button(BuildContext context) {
    final t = context.tokens;
    final words = widget.words, ink = widget.ink, primary = widget.primary;
    return GlacierPressable(
      onPressed: () => widget.onPressed(),
      semanticLabel: widget.label ?? words,
      builder: (context, state) {
        final hover = state.pressed || state.focused;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: ink.withValues(alpha: primary ? (hover ? .85 : 1) : (hover ? .15 : .07)),
            border: Border.all(color: hover ? ink : ink.withValues(alpha: .22)),
            borderRadius: BorderRadius.circular(t.radius('full')),
          ),
          child: Text(ownWords(words), maxLines: 2, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), weight: 'medium',
              color: primary ? (ink.computeLuminance() > .5 ? _night : _white) : ink)),
        );
      },
    );
  }
}


/// Nothing in the day.
class _Empty extends StatelessWidget {
  const _Empty({required this.day});
  final TldrDay day;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final excluded = core.tileSources(day.sources.map(day.shown).toList()).excluded;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: t.space(4)),
      child: Center(child: SingleChildScrollView(primary: false, child: Column(children: [
        AppIcon(excluded ? Lucide.listFilter : Lucide.checkCheck, size: 28, strokeWidth: 2, wash: false, color: t.color('app-ink-3')),
        SizedBox(height: t.space(3)),
        Text(excluded ? 'No sources selected'.t : 'Nothing in the last 24 hours'.t, textAlign: TextAlign.center,
            style: pageText(t, t.fontSize('md'), weight: 'semibold', color: t.color('app-ink-2'))),
        if (day.scope == null) ...[
          SizedBox(height: t.space(1)),
          Tr('What your circles, DMs and chats say will be summed up here.', textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
        ],
      ]))),
    );
  }
}

/// A card's face: the circle's, the space's with its kind's mark, the chat's with its network's, the people's.
class _Face extends StatelessWidget {
  const _Face({required this.card, required this.size});
  final TldrCard card;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final circle = card.circle;
    if (circle != null) {
      return DrawnFor(
        of: [circle, circle.hue, circle.picture, circle.icon, circle.name, size],
        builder: (_) => CircleRowFace(circle: circle, size: size),
      );
    }
    final network = card.network;
    final opens = card.opens;
    final Widget? badge = network != null
        ? inboxMark(network, size: 14, badge: true)
        : opens is VoiceChannel
            ? AppIcon(spaceKindIcon(opens.kind), size: 11, strokeWidth: 2.4, wash: false, color: t.color('app-ink-2'))
            : null;
    return SizedBox.square(dimension: size, child: Avatar(people: card.people, size: size, badge: badge, badgeRing: t.color('app-paper-2')));
  }
}

/// Opens what [c] is of, where it is read: the conversation, the chat on its network, or the space (a circle's in its
/// circle).
void openTldrCard(BuildContext context, TldrCard c, {String? write}) {
  final shell = AppShell.maybeOf(context);
  if (write != null && c.message == null) ComposerHandoff.put(c.replyKey, write);
  switch (c.opens) {
    case final Conversation conversation:
      shell?.openThread(conversation.id, conversation.people);
    case final InboxChat chat:
      final network = c.network;
      if (network == null) return;
      openInboxChat(context, network, chat, message: c.message?.id, root: c.message?.thread, response: write);
    case final VoiceChannel space:
      shell?.openSpace(space);
  }
}

String _summaryStatus(SummaryActivity activity) {
  if (activity.waitingForCpu) return 'Waiting for lower CPU use'.t;
  if (activity.resting) return 'Between summaries'.t;
  return 'Summarizing with {model}'.tf({'model': LocalAi.providerName});
}

String _taskName(ProfileTask? task) => switch (task) {
  ProfileTask.map || ProfileTask.prefetch => 'Chat map'.t,
  ProfileTask.week => 'Weekly catch-up'.t,
  ProfileTask.unread => 'Unread messages'.t,
  ProfileTask.dashboard => 'Daily brief'.t,
  ProfileTask.trial => 'Benchmark'.t,
  _ => 'Summarize'.t,
};

/// A live snapshot of the shared queue. Daily counts are conversations,
/// weekly counts are messages and the queue counts only submitted jobs.
class _SummaryStatus extends StatelessWidget {
  const _SummaryStatus({required this.day, required this.week});
  final TldrDay? day;
  final TldrWeek? week;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final activity = SummaryPacer.instance.activity;
    return ListenableBuilder(
      listenable: Listenable.merge([activity, day, week]),
      builder: (context, _) {
        final state = activity.value;
        final daily = day?.thinking;
        final scan = week;
        final lines = [
          if (state.task != null) _taskName(state.task),
          if (state.queued > 0) '{n} queued'.tf({'n': state.queued}),
        ];
        return Padding(
          padding: EdgeInsets.all(t.space(3)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(state.task == null ? LocalAi.providerName : _summaryStatus(state),
                style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink'))),
            for (final line in [
              if (lines.isNotEmpty) lines.join(' · '),
              if (daily != null) ['Daily brief'.t, '{n} of {total}'.tf({'n': daily.done, 'total': daily.of})].join(' · '),
              if (scan != null && scan.running) ['Weekly catch-up'.t, '{n} of {total}'.tf({'n': scan.summarized, 'total': scan.total})].join(' · '),
              if (SummaryPacer.instance.cpuDelay != null) 'Automatic summaries wait for low CPU use on this computer.'.t,
            ])
              Padding(padding: EdgeInsets.only(top: t.space(1)),
                  child: Text(line, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-2')))),
          ]),
        );
      },
    );
  }
}

/// The day counts conversations. A weekly scan can continue after the inspector
/// closes, and counts messages instead. Community dashboards only show the day.
class _SummaryProgress extends StatelessWidget {
  const _SummaryProgress({required this.day, required this.week, required this.onPressed});
  final TldrDay day;
  final TldrWeek? week;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final visible = TickerMode.valuesOf(context).enabled && Summaries.chosen(day.app);
    return ListenableBuilder(
      listenable: Listenable.merge(visible ? [week, SummaryPacer.instance.activity] : const []),
      builder: (context, _) {
        // The header already listens to the day. Keep the pressable mounted as
        // its content changes so keyboard focus stays on the same control.
        final thinking = visible ? day.thinking : null;
        final scan = week;
        String? words, count;
        double share = 0;
        final activity = SummaryPacer.instance.activity.value;
        final task = visible ? activity.task : null;
        if (task != null) words = _summaryStatus(activity);
        final source = core.tileSummarySource(
          task: task?.name, thinking: thinking != null, visible: visible, running: scan?.running ?? false,
        );
        if (source == 'task') {
          count = _taskName(task);
        } else if (source == 'day' && thinking != null) {
          words ??= 'Daily brief'.t;
          count = '{n} of {total}'.tf({'n': thinking.done + 1, 'total': thinking.of});
          share = thinking.done / thinking.of;
        } else if (source == 'week' && scan != null) {
          words ??= 'Weekly catch-up'.t;
          final total = scan.collecting ? 0 : scan.total;
          if (total > 0) {
            final done = scan.summarized;
            count = '{n} of {total}'.tf({'n': done, 'total': total});
            share = done / total;
          }
        }
        final label = words;
        final action = label == null ? 'Weekly catch-up'.t : 'View summary progress'.t;
        Widget face(BuildContext context, PressState state) {
          final ink = _accent(context.tokens, TldrKind.circle);
          if (label == null) return _actionLabel(context, state, Lucide.brain, action, ink);
          return TldrSummingCard(
            key: const ValueKey('tldr-ai-thinking'),
            words: label, count: count, share: share,
            highlighted: state.focused || state.pressed,
          );
        }

        if (onPressed == null) {
          return label == null ? const SizedBox.shrink() : face(context, const PressState());
        }
        return DrawnFor(
          of: [onPressed, action, label, count, share],
          builder: (_) => GlacierPressable(
            key: const ValueKey('tldr-week'),
            onPressed: onPressed,
            semanticLabel: action,
            builder: face,
          ),
        );
      },
    );
  }
}

/// A single sweep drives the button's rim, label and breathing brain icon.
class TldrSummingCard extends StatefulWidget {
  const TldrSummingCard({super.key, required this.words, this.count, required this.share, this.highlighted = false});
  final String words;
  final String? count;
  final double share;
  final bool highlighted;

  /// How long the light takes to cross the card once.
  static const sweep = Duration(milliseconds: 2400);

  @override
  State<TldrSummingCard> createState() => _TldrSummingCardState();
}

class _TldrSummingCardState extends State<TldrSummingCard> with SingleTickerProviderStateMixin {
  late final AnimationController _run = AnimationController(vsync: this, duration: TldrSummingCard.sweep);

  /// Two pulses per sweep.
  late final Animation<double> _breath = _run.drive(_Breath());

  /// Hold the light at the center when motion is disabled.
  bool _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context) || context.tokens.reducedMotion;
    if (_still) {
      _run
        ..stop()
        ..value = 0.5;
    } else if (!_run.isAnimating && !_run.isCompleted) {
      // Give one initial indication of activity. Subsequent progress changes
      // animate the bar without repainting the header between results.
      _run.forward();
    }
  }

  @override
  void dispose() {
    _run.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = _accent(t, TldrKind.circle);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    const corner = 6.0;
    final style = pageText(t, t.fontSize('xs'), weight: 'medium', color: ink);
    final count = widget.count;
    return Semantics(
      liveRegion: true,
      label: [widget.words, ?count].join(' · '),
      excludeSemantics: true,
      child: RepaintBoundary(
        child: CustomPaint(
          foregroundPainter: _Rim(run: _run, ink: ink, rule: t.color('app-rule'), corner: corner, rtl: rtl),
          child: Container(
            width: 320,
            constraints: const BoxConstraints(minHeight: 36),
            decoration: BoxDecoration(
              color: ink.withValues(alpha: widget.highlighted ? .16 : .08),
              borderRadius: BorderRadius.circular(corner),
            ),
            padding: EdgeInsets.fromLTRB(t.space(2) + 2, 6, t.space(2) + 2, 4),
            child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
              Row(children: [
                FadeTransition(
                  opacity: _breath.drive(Tween(begin: 0.65, end: 1.0)),
                  child: ScaleTransition(
                    scale: _breath.drive(Tween(begin: 0.9, end: 1.08)),
                    child: AppIcon(Lucide.brain, size: 16, wash: false, color: ink),
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: AnimatedBuilder(
                    animation: _run,
                    child: FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: Text(widget.words, maxLines: 1, style: style)),
                    builder: (context, child) => ShaderMask(
                      blendMode: BlendMode.srcIn,
                      shaderCallback: (box) => _light(box, _run.value, rtl, [ink, ink, t.color('app-ink'), ink, ink]),
                      child: child,
                    ),
                  ),
                ),
                if (count != null) ...[
                  SizedBox(width: t.space(2)),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 132),
                    child: FittedBox(fit: BoxFit.scaleDown, child: Text(count, maxLines: 1, style: style.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()], fontWeight: FontWeight.w600,
                    ))),
                  ),
                ],
              ]),
              const SizedBox(height: 4),
              ClipRRect(
                borderRadius: BorderRadius.circular(t.radius('full')),
                child: ColoredBox(
                  color: ink.withValues(alpha: .14),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: widget.share.clamp(0.0, 1.0)),
                      duration: _still ? Duration.zero : const Duration(milliseconds: 300),
                      builder: (context, v, _) => FractionallySizedBox(
                        widthFactor: v,
                        child: SizedBox(height: 2, child: ColoredBox(color: ink)),
                      ),
                    ),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// A band of [colors] across [box], at [at] of its way from the reading start to the end (a little before and after,
/// so it comes in and goes out whole).
Shader _light(Rect box, double at, bool rtl, List<Color> colors) {
  final band = box.width * 0.45 + 1;
  final x = -band + (box.width + 2 * band) * at;
  final from = rtl ? box.right - x : box.left + x;
  final to = rtl ? from - band : from + band;
  return LinearGradient(
    colors: [colors.first, ...colors, colors.last],
    stops: const [0, 0, 0.3, 0.5, 0.7, 1, 1],
  ).createShader(Rect.fromPoints(Offset(from < to ? from : to, box.top), Offset(from < to ? to : from, box.bottom)));
}

/// 0 at rest to 1 at its fullest and back, twice a sweep.
class _Breath extends Animatable<double> {
  @override
  double transform(double t) => 0.5 - 0.5 * math.cos(t * 4 * math.pi);
}

/// The card's rim: a hairline in the page's rule, and over it the light, a brighter band in the ink crossing it.
class _Rim extends CustomPainter {
  _Rim({required this.run, required this.ink, required this.rule, required this.corner, required this.rtl}) : super(repaint: run);
  final Animation<double> run;
  final Color ink, rule;
  final double corner;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius((Offset.zero & size).deflate(0.5), Radius.circular(corner));
    canvas.drawRRect(r, Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = rule);
    final faint = ink.withValues(alpha: 0);
    canvas.pourRRect(
      r.deflate(0.25),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..shader = _light(Offset.zero & size, run.value, rtl, [faint, ink.withValues(alpha: 0.35), ink, ink.withValues(alpha: 0.35), faint]),
    );
  }

  @override
  bool shouldRepaint(_Rim old) => old.ink != ink || old.rule != rule || old.corner != corner || old.rtl != rtl || old.run != run;
}

/// A conversation that isn't anyone's, for the cards drawn in bones while the day is read: its own number of lines, and
/// its words as long as the others' are.
TldrCard _standIn(int i) => TldrCard(
      key: 'reading-$i',
      kind: TldrKind.dm,
      title: boneWords(12, i),
      lines: [for (var l = 0; l < 3; l++) (who: boneWords(6, i + l), text: boneWords(30, i * 3 + l), at: DateTime(2026, 1, 1, 9, 41), mine: false)],
      count: 12,
      unread: i < 4 ? 2 : 0,
      last: DateTime(2026, 1, 1, 9, 41),
      opens: i,
      people: [Person(address: '', name: boneWords(8, i))],
    );
