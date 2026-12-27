part of 'tldr_dashboard.dart';

/// One read of the day supplies all the message panels. Moving a panel or
/// editing a reply leaves that read in place. Only the options, the source
/// list and the clock of a time-limited panel affect the result.
class _ProjectionCache {
  static const kinds = {
    TldrWidget.needsReply, TldrWidget.feed, TldrWidget.trending,
    TldrWidget.followUps, TldrWidget.media, TldrWidget.linkEchoes,
    TldrWidget.replyBranches, TldrWidget.topicTides,
  };

  List<TldrCard>? _cards;
  String? _options;
  Future<_PanelRows>? _future;

  Future<_PanelRows> read(List<TldrCard> cards, TldrLayout layout, DateTime now) {
    final slots = [for (final slot in layout.slots) if (kinds.contains(slot.id)) slot];
    final options = jsonEncode([
      for (final slot in slots) [
        slot.key, slot.options,
        if (slot.options.hours > 0 || slot.id == TldrWidget.topicTides) now.millisecondsSinceEpoch,
      ],
    ]);
    if (identical(_cards, cards) && _options == options && _future != null) return _future!;
    _cards = cards;
    _options = options;
    return _future = _PanelRows.read(cards, layout, slots, now);
  }
}

/// The core returns the positions of events in their original cards. The app
/// holds the objects that open the conversation, attachments and message.
class _PanelRows {
  _PanelRows(this._rows, this._messages);
  final Map<String, dynamic> _rows;
  final Map<String, List<DashboardMessage>> _messages;

  static Future<_PanelRows> read(List<TldrCard> cards, TldrLayout layout, List<TldrSlot> slots, DateTime now) async {
    final messages = <String,List<DashboardMessage>>{};
    final input = <Map<String, Object?>>[];
    for (final (i, card) in cards.indexed) {
      final c = card.inCore();
      // Keep the source available to the filter even if several threads
      // from the same conversation are on the page.
      messages['${c.source}:thread:$i'] = [for (final e in card.messages) (card: card, event: e)];
      input.add({
        'source': c.source, 'thread': i.toString(), 'kind': c.kind, 'title': c.title, 'network': c.network,
        'last': c.at, 'unread': c.unread, 'count': c.count, 'mentioned': c.mentioned, 'pinned': c.pinned,
        'lines': [for (final e in c.lines) {
          'id': e.id, 'at': e.at, 'mine': e.mine, 'who': e.who, 'text': e.text, 'bare': e.bare,
          'tagged': e.tagged, 'replyTo': e.reply, 'thread': e.thread,
          if (e.room != null) 'space': [e.room, e.space],
          'files': [for (final f in e.files) {'kind': f.kind, 'name': f.name, 'drawn': f.drawn}],
        }],
      });
    }
    final result = await core.dashboardPanels(
      data: jsonEncode({'day': input}),
      layout: layout.encode(),
      slots: [for (final slot in slots) slot.key],
      now: now.millisecondsSinceEpoch,
    );
    return _PanelRows(result == null ? const {} : jsonDecode(result) as Map<String,dynamic>, messages);
  }

  DashboardMessage _message(dynamic ref) => _messages[ref[0]]![ref[1] as int];
  List<DashboardMessage> _list(dynamic refs) => [for (final ref in refs as List) _message(ref)];
  List _of(TldrSlot slot) => (_rows[slot.key] as List?) ?? const [];

  List<DashboardMessage> messages(TldrSlot slot) => _list(_of(slot));

  List<DashboardTopic> topics(TldrSlot slot) => [
    for (final group in _of(slot))
      (name: group[0] as String, count: (group[1] as List).length, messages: _list(group[1])),
  ];

  List<MessageGroup> links(TldrSlot slot) => [
    for (final group in _of(slot)) (name: group[0] as String, items: _list(group[1])),
  ];

  List<ReplyTree> trees(TldrSlot slot) => [
    for (final tree in _of(slot))
      (root: _message(tree['root']), branches: [for (final branch in tree['branches'] as List) _list(branch)]),
  ];

  List<Tide> tides(TldrSlot slot) => [
    for (final tide in _of(slot))
      (name: tide[0] as String, buckets: [for (final bucket in tide[1] as List) _list(bucket)]),
  ];
}
