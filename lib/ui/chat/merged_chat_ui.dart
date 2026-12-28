import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/widgets.dart';
import '../../claude/claude_network.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../chat/hidden_chats.dart';
import '../../inbox/chat_links.dart';
import '../../inbox/inbox.dart';
import '../../inbox/merged_chats.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../me/me.dart' as me;
import '../../sms.dart';
import '../common/common.dart';
import '../account/computers.dart' show PairButton;
import 'text_select_gestures.dart';
import 'conversations.dart' show ConversationRow;
import '../inbox/inbox_ui.dart';
import '../people/me.dart' show NetworkMark;
import 'notes_screen.dart' show conversationPage;
import '../shell/shell.dart';

/// The screens of one person's chats put together (lib/inbox/merged_chats.dart): linking a chat to another from
/// either's menu, the dropdown over the composer, the mark of where each message came, and the merged chat's own
/// menu.

/// Inline service badge. Keep the glyph opaque against the translucent disc.
Widget viaMark(BuildContext context, String via, {double size = 18, double gap = 4, String? label}) {
  final t = context.tokens;
  final native = via == 'uplink' || via == 'sms';
  final index = core.chatPanelIndex(ids: [for (final n in me.networks) n.id], target: via, fallback: false);
  final known = index == null ? null : me.networks[index];
  final name = switch (via) {
    'uplink' => 'Uplink'.t,
    'sms' => 'Text message'.t,
    _ => known?.name ?? Inbox.instance.named(via)?.name ?? via,
  };
  final hue = switch (via) {
    'uplink' => t.color('app-accent'),
    'sms' => t.hueSwatch('green'),
    _ => NetworkMark.brandColor(via) ?? t.hueSwatch(known?.hue ?? 'blue'),
  };
  final ink = t.color('app-ink');
  final glyph = size * .56;
  return Padding(
    padding: EdgeInsets.symmetric(horizontal: gap),
    child: Semantics(
      label: label ?? name,
      excludeSemantics: true,
      child: Container(
        width: size, height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, color: hue.withValues(alpha: .5)),
        alignment: Alignment.center,
        child: native
            ? AppIcon(via == 'uplink' ? Lucide.userCheck : Lucide.messageSquare, size: glyph, wash: false, color: ink)
            : FittedBox(fit: BoxFit.scaleDown, child: NetworkMark(
                known ?? me.Network(via, name, 'blue', name.characters.firstOrNull?.toUpperCase() ?? '?', signIn: false),
                size: glyph, tint: ink,
              )),
      ),
    ),
  );
}

/// The active send destination beside a linked person's name.
Widget? mergedBadge(BuildContext context, String person, {LinkedDestination? held}) {
  if (held != null) {
    return viaMark(context, held.endpoint.place.network, label: 'Send on {place}'.tf({'place': linkedDestinationName(held)}));
  }
  final target = MergedChats.instance.target(person);
  return target == null ? null : viaMark(context, MergedChats.viaOf(target), label: 'Send on {place}'.tf({'place': MergedChats.placeName(target)}));
}

/// The address of [chat] for linking: a chat with one person on a network.
String chatAddressOf(InboxNetwork network, InboxChat chat) => ChatLinks.chat(network.id, chat.id);

/// Whether [chat] can be linked to others: a chat with one person, not a group or a network's own account.
bool linkable(InboxChat chat) => core.chatLinkable(group: chat.group, service: chat.service, merged: chat.network == MergedChats.networkId, assistant: ClaudeNetwork.isAssistant(chat.network));

/// The line of a chat's menu that links it to another of the same person's.
Choice combineChoice(BuildContext context, String address, String title) =>
    Choice('Same person as…', Lucide.link, () => showCombinePicker(context, address, title), hint: 'Show their chats as one conversation');

/// Asks which chat [address] (called [title]) is the same person's, among the one-person chats here, and links the two.
Future<void> showCombinePicker(BuildContext context, String address, String title) => push<void>(context, (_) => CombinePicker(address: address, title: title));

/// One chat that could be linked: a network's, or a conversation kept with the phone's messages.
typedef _Candidate = ({String address, String title, String snippet, DateTime date, InboxNetwork? network, InboxChat? chat, Conversation? text});

/// The page that links a chat to another of the same person's: every other chat with one person, newest first, found
/// by name; a press links the two.
class CombinePicker extends StatefulWidget {
  const CombinePicker({super.key, required this.address, required this.title});

  /// The chat being linked, and its name.
  final String address;
  final String title;

  @override
  State<CombinePicker> createState() => _CombinePickerState();
}

class _CombinePickerState extends State<CombinePicker> {
  String _query = '';

  List<_Candidate> get _candidates {
    final links = ChatLinks.instance;
    final mine = links.personOf(widget.address);
    final out = <_Candidate>[
      for (final n in Inbox.instance.ready)
        for (final c in n.chats)
          if (linkable(c) && !HiddenChats.instance.hidesChat(n.id, c.id)) (address: chatAddressOf(n, c), title: c.title, snippet: c.snippet, date: c.date, network: n, chat: c, text: null),
      for (final c in MergedChats.instance.texts)
        if (!HiddenChats.instance.hidesText(c.id)) (address: ChatLinks.text(c.people.first.address), title: c.title, snippet: c.snippet, date: c.date, network: null, chat: null, text: c),
    ];
    final places = core.linkCandidates(
      address: widget.address, person: mine, title: widget.title, query: _query,
      candidates: [for (final c in out) (address: c.address, title: c.title, at: c.date.millisecondsSinceEpoch, person: links.personOf(c.address))],
    );
    return [for (final i in places) out[i]];
  }

  void _preview(_Candidate c) {
    showChoices(context, title: c.title, choices: [
      Choice('Open chat', Lucide.messageSquare, () {
        if (c.chat != null) return openInboxChat(context, c.network!, c.chat!);
        final text = c.text!;
        push<void>(context, (_) => conversationPage(thread: text.id, people: text.people));
      }),
    ]);
  }

  void _pick(_Candidate c) {
    // Said as it is: nothing kept is no link (GMFB-176), where the toast had said the chats were one all the same.
    if (!ChatLinks.instance.keeps) {
      toast(context, 'Couldn\'t link these chats on this device'.t, tone: GlacierToastTone.danger);
      return;
    }
    ChatLinks.instance.link(widget.address, c.address);
    toast(context, 'Their chats are one conversation now'.t);
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final list = _candidates;
    return GhostPage(
      title: 'Same person as…',
      back: true,
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(t.space(4), 0, t.space(4), t.space(2)),
          child: Text('Pick another chat with this person. Their messages are shown together, and you choose where each reply goes.'.t,
              style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
        ),
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(t.space(4), 0, t.space(4), t.space(2)),
          child: GlacierSearchField(placeholder: 'Search chats'.t, size: GlacierFieldSize.md, onValueChange: (v) => setState(() => _query = v)),
        ),
        Expanded(
          child: list.isEmpty
              ? Center(child: Text('No other chats with one person'.t, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))))
              : ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (context, i) {
                    final c = list[i];
                    if (c.chat != null) return InboxChatRow(key: ValueKey('combine-${c.address}'), chat: c.chat!, onPress: () => _pick(c), onLongPress: () => _preview(c));
                    return ConversationRow(
                      key: ValueKey('combine-${c.address}'),
                      conversation: c.text!,
                      badge: viaMark(context, MergedChats.viaOf(c.address), size: 16, gap: 0),
                      onPress: () => _pick(c),
                      onLongPress: () => _preview(c),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}

String linkedService(LinkedDestination to) => switch (to.endpoint.place.network) {
  'sms' => 'Text message'.t,
  'uplink' => 'Uplink'.t,
  final id => to.network?.name ?? id,
};

String linkedDestinationName(LinkedDestination to) =>
    [linkedService(to), if (to.label?.isNotEmpty == true) to.label!].join(' · ');

void chooseLinkedSource(BuildContext context, Iterable<LinkedDestination> accounts, LinkedDestination? source,
    ValueChanged<LinkedDestination?> choose) {
  showChoices(context, title: 'Filter by app'.t, choices: [
    Choice('All apps'.t, Lucide.listFilter, () => choose(null), selected: source == null),
    for (final account in accounts)
      Choice(linkedService(account), Lucide.messageSquare, () => choose(account),
          selected: source == account, hint: account.label,
          mark: viaMark(context, account.endpoint.place.network, gap: 0)),
  ]);
}

/// The live draft owns this choice. In particular an offline address stays
/// visible even after its service disappears from the list of candidates.
class SendOnBar extends StatelessWidget {
  const SendOnBar({
    super.key, required this.person, required this.to, required this.delivery,
    required this.saved, this.onChoose, this.onRetry, this.hasDraft = false,
  });
  final String person;
  final LinkedDestination? to;
  final core.LinkedDelivery? delivery;
  final Iterable<LinkedDestination> saved;
  final ValueChanged<LinkedDestination>? onChoose;
  final VoidCallback? onRetry;
  final bool hasDraft;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final target = to;
    final offline = delivery == core.LinkedDelivery.offline, changed = delivery == core.LinkedDelivery.changed;
    final name = target == null ? 'Choose an app'.t : linkedService(target);
    final label = target?.label;
    final explanation = changed ? 'Account changed. Your draft stays with the original account.'.t
        : offline ? 'Offline. Your draft stays here.'.t : null;
    final ink = t.color('app-ink-2');
    return Padding(
      padding: EdgeInsetsDirectional.only(start: t.space(1), bottom: t.space(1)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        Text(delivery == core.LinkedDelivery.edit ? 'Editing on'.t : 'Send on'.t, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
        SizedBox(width: t.space(1)),
        Flexible(child: GlacierPressable(
          key: const ValueKey('send-on'),
          semanticLabel: 'Send on {place}'.tf({'place': target == null ? name : linkedDestinationName(target)}),
          onPressed: onChoose == null ? null : () => showSendOn(context, person, to: target,
              saved: saved, onChoose: onChoose!, hasDraft: hasDraft),
          builder: (context, state) => Container(
            padding: EdgeInsetsDirectional.fromSTEB(t.space(2), 3, t.space(1) + 2, 3),
            decoration: BoxDecoration(
              color: t.color(state.pressed ? 'app-paper-3' : 'app-paper-2'),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (target != null) viaMark(context, target.endpoint.place.network),
              Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: ink))),
              if (onChoose != null) ...[
                SizedBox(width: t.space(1)),
                AppIcon(Lucide.chevronDown, size: 12, wash: false, color: ink),
              ],
            ]),
          ),
        )),
        if (label != null && label.isNotEmpty) ...[
          SizedBox(width: t.space(1)),
          Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: ink))),
        ],
      ]),
      if (explanation != null) Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: t.space(2), children: [
        Text(explanation, style: pageText(t, t.fontSize('xs'), color: ink)),
        if (offline && target?.network != null && onRetry != null)
          GlacierPressable(
            onPressed: onRetry, semanticLabel: 'Retry on {place}'.tf({'place': name}),
            builder: (_, _) => Text('Retry on {place}'.tf({'place': name}),
                style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-accent'))),
          ),
      ]),
      ]),
    );
  }
}

/// The choice of where [person]'s next messages go: each of their chats, with its mark and its name there.
Future<void> showSendOn(BuildContext context, String person, {
  required LinkedDestination? to, required Iterable<LinkedDestination> saved,
  required ValueChanged<LinkedDestination> onChoose, required bool hasDraft,
}) {
  final merged = MergedChats.instance;
  final t = context.tokens;
  return showChoices(context, title: 'Send on', header: !hasDraft ? null : Text(
    to == null ? 'Choose where to send this draft.'.t
        : 'Text, replies and files stay on {place}. Nothing is copied.'.tf({'place': linkedDestinationName(to)}),
    style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2')),
  ), choices: [
    for (final m in merged.membersOf(person))
      if (merged.destination(person, address: m.address) case final next?)
      Choice(
        linkedService(next),
        Lucide.messageSquare,
        () => onChoose(next),
        mark: viaMark(context, MergedChats.viaOf(m.address), size: 20, gap: 0),
        selected: to == next,
        hint: [m.text?.title ?? m.chat!.title, if (next.label?.isNotEmpty == true) next.label!,
          if (to == next) 'Now'.t else if (saved.contains(next)) 'Resume draft'.t else if (hasDraft) 'Start empty'.t].join(' · '),
      ),
  ]);
}

/// Opens one of a person's chats on its own: its network's page, or the conversation of texts.
void openMember(BuildContext context, String address) {
  final list = MergedChats.instance.membersOf(ChatLinks.instance.personOf(address) ?? '').toList();
  final index = core.chatPanelIndex(ids: [for (final m in list) m.address], target: address, fallback: false);
  final m = index == null ? null : list[index];
  if (m == null) return;
  if (m.network != null) return openInboxChat(context, m.network!, m.chat!);
  final c = m.text!;
  final shell = AppShell.maybeOf(context);
  if (shell != null) return shell.openThread(c.id, c.people);
  push<void>(context, (_) => conversationPage(thread: c.id, people: c.people));
}

/// The merged chat's menu, from its name or its row: each chat on its own, another linked, one let go, all let go.
Future<void> showMergedMenu(BuildContext context, String person, {
  String? title, ValueChanged<String>? jump, MergedReading? reading,
}) {
  final merged = MergedChats.instance;
  final members = merged.membersOf(person);
  final name = title ?? merged.chatOf(person)?.title ?? '';
  Future<void> browse({bool unread = false}) async {
    final since = unread ? reading ?? merged.reading(person) : null;
    final message = await push<InboxMessage>(context, (_) => LinkedSharedPage(person: person, reading: since));
    if (!context.mounted || message == null) return;
    final from = merged.originOf(message);
    if (from == null || !merged.sharedRows(person, {from}).any((m) => m.id == message.id)) {
      toast(context, 'This message is unavailable.'.t);
      return;
    }
    if (jump != null) {
      jump(message.id);
    } else if (merged.chatOf(person) case final chat?) {
      openInboxChat(context, merged, chat, message: message.id);
    }
  }

  return showChoices(context, title: name, choices: [
    Choice('Shared files and links'.t, Lucide.folder, browse),
    Choice('Since you last read'.t, Lucide.bookOpen, () => browse(unread: true)),
    for (final m in members)
      Choice('Open on {place}'.tf({'place': MergedChats.placeName(m.address)}), Lucide.messageSquare, () => openMember(context, m.address),
          mark: viaMark(context, MergedChats.viaOf(m.address), size: 20, gap: 0), hint: m.text?.title ?? m.chat!.title),
    if (members.isNotEmpty) combineChoice(context, members.first.address, name),
    for (final m in members)
      Choice('Separate {place}'.tf({'place': MergedChats.placeName(m.address)}), Lucide.unlink, () {
        ChatLinks.instance.unlink(m.address);
        toast(context, 'Separated'.t);
      }),
    Choice('Separate all', Lucide.unlink, () {
      ChatLinks.instance.separate(person);
      toast(context, 'Their chats are apart again'.t);
    }, danger: true),
  ]);
}

/// On touch the normal long press belongs to the message menu. Make the
/// service's own text selectable in a read-only field, never a translation.
class LinkedExcerptPage extends StatefulWidget {
  const LinkedExcerptPage({super.key, required this.person, required this.message});
  final String person;
  final InboxMessage message;

  @override
  State<LinkedExcerptPage> createState() => _LinkedExcerptPageState();
}

class _LinkedExcerptPageState extends State<LinkedExcerptPage> {
  final _focus = FocusNode();
  final _field = GlobalKey<EditableTextState>();
  late final _text = TextEditingController(text: core.wordsPlain(widget.message.shownText));

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final merged = MergedChats.instance;
    return ListenableBuilder(listenable: merged, builder: (context, _) {
      if (!merged.canQuote(widget.person, widget.message)) {
        return GhostPage(title: 'Reply to selection'.t, back: true,
            body: Center(child: Text('This message is unavailable.'.t, style: pageText(t, t.fontSize('sm')))));
      }
      final from = merged.originOf(widget.message)!;
      return GhostPage(title: 'Reply to selection'.t, back: true,
        body: Padding(
          padding: EdgeInsets.all(t.space(4)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Select the words to quote on {place}.'.tf({'place': linkedDestinationName(from)}),
                style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
            SizedBox(height: t.space(3)),
            Expanded(child: TextSelectGestures(editableKey: _field, child: EditableText(
              key: _field, controller: _text, focusNode: _focus, readOnly: true, rendererIgnoresPointer: true,
              maxLines: null, expands: true, style: pageText(t, t.fontSize('md')),
              cursorColor: t.color('app-accent'), backgroundCursorColor: t.color('app-ink-3'),
              selectionColor: t.textSelection, selectionControls: GlacierTextSelectionControls(color: t.color('app-accent')),
            ))),
          ]),
        ),
        footer: Padding(
          padding: EdgeInsets.all(t.space(4)),
          child: ValueListenableBuilder(valueListenable: _text, builder: (context, value, _) {
            final selection = value.selection;
            final excerpt = selection.isValid ? core.linkedExcerpt(widget.message.shownText, selection.textInside(value.text)) : null;
            return PairButton(key: const ValueKey('linked-quote-selection'), label: 'Quote selection'.t,
                icon: LucideMore.reply, onPressed: excerpt == null ? null : () => Navigator.of(context).pop(excerpt));
          }),
        ),
      );
    });
  }
}

/// A private view over the same merged rows. Selecting a result returns its
/// qualified id to the chat, preserving its scroll context and active draft.
class LinkedSharedPage extends StatefulWidget {
  const LinkedSharedPage({super.key, required this.person, this.reading});
  final String person;
  final MergedReading? reading;

  @override
  State<LinkedSharedPage> createState() => _LinkedSharedPageState();
}

class _LinkedSharedPageState extends State<LinkedSharedPage> {
  final _merged = MergedChats.instance;
  late final Set<LinkedDestination> _accounts;
  String _query = '';
  LinkedDestination? _source;
  String? _sender;
  core.LinkedMediaFilter _kind = core.LinkedMediaFilter.all;
  core.LinkedPeriod _period = core.LinkedPeriod.all;
  bool _loading = false, _failed = false;

  @override
  void initState() {
    super.initState();
    _accounts = widget.reading?.accounts ?? {
      for (final member in _merged.membersOf(widget.person)) ?_merged.destination(widget.person, address: member.address),
    };
    if (_merged.hasSharedHistory(widget.person)) {
      _capture();
    } else {
      _load();
    }
  }

  void _capture() {
    widget.reading?.capture(_merged, _merged.shownMessages(widget.person));
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      await _merged.load(widget.person);
      if (mounted) _capture();
    } catch (_) {
      _failed = true;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _filter() {
    chooseLinkedSource(context, _accounts, _source, (source) {
      if (mounted) setState(() => _source = source);
    });
  }

  String _fileName(InboxMedia f) => f.name?.isNotEmpty == true ? f.name! : switch (f.kind) {
    'photo' => 'Photo'.t,
    'video' => 'Video'.t,
    'audio' => 'Audio'.t,
    _ => 'File'.t,
  };

  String _by(InboxMessage message) {
    if (message.mine) return 'You'.t;
    if (message.sender.isNotEmpty) return message.sender;
    final member = _merged.originOf(message);
    return member?.network?.chatById(member.endpoint.place.chat)?.title ??
        _merged.textOf(member?.endpoint.place.chat ?? '')?.title ?? 'Someone'.t;
  }

  int _day(DateTime when) {
    final d = when.toLocal();
    return DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
  }

  String _typeLabel(core.LinkedMediaFilter kind) => switch (kind) {
    .all => 'All types'.t,
    .files => 'Files'.t,
    .links => 'Links'.t,
    .pdf => 'PDF'.t,
    .photos => 'Photos'.t,
    .videos => 'Videos'.t,
    .audio => 'Audio'.t,
  };

  String _dateLabel(core.LinkedPeriod period) => switch (period) {
    .all => 'All dates'.t,
    .today => 'Today'.t,
    .week => 'Last 7 days'.t,
    .month => 'Last 30 days'.t,
  };

  void _choose<T>(String title, List<T> options, T current, String Function(T) label, ValueChanged<T> choose) {
    showChoices(context, title: title, choices: [
      for (final value in options)
        Choice(label(value), value == current ? Lucide.circleCheck : Lucide.circle, () {
          if (mounted) setState(() => choose(value));
        }, selected: value == current),
    ]);
  }

  Widget _control(String key, String label, LucideIcon icon, VoidCallback choose) {
    final t = context.tokens;
    return GlacierPressable(
      key: ValueKey('linked-shared-$key'), semanticLabel: label, onPressed: choose,
      builder: (_, state) => Container(
        padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.space(3)),
        color: state.pressed || state.hovered || state.focused ? t.color('app-paper-2') : null,
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .8),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          AppIcon(icon, size: 16, color: t.color('app-ink-2')),
          SizedBox(width: t.space(1)),
          Flexible(child: Text(label, style: pageText(t, t.fontSize('xs'), weight: 'semibold'),
              maxLines: 1, overflow: TextOverflow.ellipsis)),
          AppIcon(Lucide.chevronDown, size: 14, wash: false, color: t.color('app-ink-2')),
        ]),
      ),
    );
  }

  Widget _highlights(MergedReading reading, List<InboxMessage> messages) {
    final t = context.tokens;
    final entries = core.linkedHighlights([
      for (final m in messages) (
        address: _merged.originOf(m)!.endpoint.address, id: m.id, reply: m.replyTo, mine: m.mine,
        unread: reading.includes(m), text: _merged.sharedWords(m), files: [for (final file in m.media) _fileName(file)],
      ),
    ], _source?.endpoint.address);
    if (entries.isEmpty) {
      if (_loading) return const Center(child: GhostSpinner());
      return Center(child: Text('No unread questions, decisions or files here'.t, textAlign: TextAlign.center,
          style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))));
    }
    return ListView.builder(itemCount: entries.length, itemBuilder: (context, index) {
      final entry = entries[index], message = messages[entry.row];
      final from = _merged.originOf(message)!;
      final category = switch (entry.kind) {
        core.LinkedHighlightKind.question => 'Question'.t,
        core.LinkedHighlightKind.decision => 'Decision'.t,
        core.LinkedHighlightKind.file => 'File'.t,
      };
      final title = [if (entry.title.isNotEmpty) entry.title, ...entry.files].join(' · ');
      final details = [linkedDestinationName(from), _by(message), messageWhen(message.date)].join(' · ');
      return Row(children: [
        Expanded(child: GlacierPressable(
          key: ValueKey('highlight-${message.id}'),
          semanticLabel: '$category · $title · $details',
          onPressed: () => Navigator.of(context).pop(message),
          builder: (context, state) => Container(
            color: state.pressed || state.hovered || state.focused ? t.color('app-paper-2') : null,
            padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(3), 0, t.space(3)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                viaMark(context, from.endpoint.place.network, gap: 0),
                SizedBox(width: t.space(2)),
                Expanded(child: Text(category, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-ink-2')))),
              ]),
              SizedBox(height: t.space(1)),
              Text(title, maxLines: 3, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'))),
              Text(details, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
            ]),
          ),
        )),
        IconTap(key: ValueKey('dismiss-${message.id}'), icon: Lucide.x, label: 'Dismiss'.t, onPressed: () {
          setState(() => reading.dismiss(message.id));
          toast(context, 'Dismissed for you'.t, action: GlacierToastAction(label: 'Undo'.t, onPress: () {
            reading.restore(message.id);
            if (mounted) setState(() {});
          }));
        }),
        SizedBox(width: t.space(2)),
      ]);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final source = _source, reading = widget.reading;
    return GhostPage(title: reading == null ? 'Shared files and links'.t : 'Since you last read'.t, back: true, body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (reading == null) Padding(
          padding: EdgeInsetsDirectional.fromSTEB(t.space(4), 0, t.space(4), t.space(2)),
          child: GlacierSearchField(placeholder: 'Search files, links and senders'.t,
              size: GlacierFieldSize.md, onValueChange: (text) => setState(() => _query = text)),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(horizontal: t.space(2)),
          child: Row(children: [
            _control('filter', source == null ? 'All apps'.t : linkedDestinationName(source), Lucide.listFilter, _filter),
            if (reading == null) ...[
              _control('type', _typeLabel(_kind), Lucide.file, () =>
                  _choose('File type'.t, core.LinkedMediaFilter.values, _kind, _typeLabel, (kind) => _kind = kind)),
              _control('date', _dateLabel(_period), Lucide.calendarDays, () =>
                  _choose('Date'.t, core.LinkedPeriod.values, _period, _dateLabel, (period) => _period = period)),
              _control('sender', _sender ?? 'Anyone'.t, Lucide.userRound, () {
                final senders = _merged.sharedRows(widget.person, _accounts).map(_by).toSet().toList()..sort();
                _choose<String?>('Sender'.t, [null, ...senders], _sender, (name) => name ?? 'Anyone'.t, (name) => _sender = name);
              }),
            ],
          ]),
        ),
        if (_failed) GlacierPressable(
          semanticLabel: 'Retry'.t, onPressed: _load,
          builder: (_, _) => Text('Couldn’t load some chats. Retry'.t, textAlign: TextAlign.center,
              style: pageText(t, t.fontSize('sm'), color: t.color('app-accent'))),
        ),
        Expanded(child: ListenableBuilder(listenable: _merged, builder: (context, _) {
          final messages = _merged.sharedRows(widget.person, _accounts);
          if (reading != null) return _highlights(reading, messages);
          final items = core.linkedSharedItems(filter: (
            address: source?.endpoint.address, sender: _sender, media: _kind, period: _period, today: _day(DateTime.now()),
          ), search: _query, rows: [
            for (final m in messages) (
              address: _merged.originOf(m)!.endpoint.address,
              sender: _by(m),
              text: _merged.sharedWords(m),
              files: [for (final f in m.media) _fileName(f)],
              kinds: [for (final f in m.media) f.mime == 'application/pdf' ? 'pdf' : f.kind],
              day: _day(m.date),
            ),
          ]);
          if (items.isEmpty) {
            if (_loading) return const Center(child: GhostSpinner());
            final empty = _query.isEmpty ? 'No shared files or links here'.t : 'No matches'.t;
            return Center(child: Text(empty, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))));
          }
          return ListView.builder(itemCount: items.length, itemBuilder: (context, index) {
            final item = items[index], message = messages[item.row];
            final from = _merged.originOf(message)!;
            final details = [
              linkedDestinationName(from),
              _by(message),
              messageWhen(message.date),
            ].join(' · ');
            return GlacierPressable(
              semanticLabel: '${item.title} · $details',
              onPressed: () => Navigator.of(context).pop(message),
              builder: (context, state) => Container(
                padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(3)),
                color: state.pressed || state.hovered ? t.color('app-paper-2') : null,
                child: Row(children: [
                  AppIcon(item.file == null ? Lucide.link : Lucide.file, size: 20, color: t.color('app-ink-2')),
                  SizedBox(width: t.space(3)),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(item.title, style: pageText(t, t.fontSize('sm'), weight: 'semibold'),
                        maxLines: 2, overflow: TextOverflow.ellipsis),
                    Text(details, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')),
                        maxLines: 2, overflow: TextOverflow.ellipsis),
                  ])),
                  viaMark(context, from.endpoint.place.network),
                ]),
              ),
            );
          });
        })),
      ],
    ));
  }
}
