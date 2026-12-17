/// The versioned subset of the inbox model used by the two directory clients.
/// Chat and message IDs remain strings, even when a service returns digits.
library;

import 'inbox_models.dart';

abstract final class OfficeWire {
  static const version = 1;
  static Map<String, Object?> contact(InboxContact c) => {
    'id': c.id,
    'name': c.name,
    'avatar': c.avatar,
    'handle': c.handle,
    'lookup': c.fromLookup,
  };
  static InboxContact person(String service, Map c) =>
      InboxContact(network: service, id: c['id'], name: c['name'], avatar: c['avatar'], handle: c['handle'], fromLookup: c['lookup']);
  static Map<String, Object?> chat(InboxChat c) => {
    'id': c.id,
    'title': c.title,
    'avatar': c.avatar,
    'date': c.date.microsecondsSinceEpoch,
    'snippet': c.snippet,
    'unread': c.unread,
    'group': c.group,
    'mine': c.lastFromMe,
    'muted': c.muted,
    'service': c.service,
    'stranger': c.stranger,
    'cold': c.cold,
    'flag': c.flag,
    'pinned': c.pinned,
  };
  static InboxChat conversation(String service, Map c) => InboxChat(
    network: service,
    id: c['id'],
    title: c['title'],
    avatar: c['avatar'],
    date: DateTime.fromMicrosecondsSinceEpoch(c['date']),
    snippet: c['snippet'],
    unread: c['unread'],
    group: c['group'],
    lastFromMe: c['mine'],
    muted: c['muted'],
    service: c['service'],
    stranger: c['stranger'],
    cold: c['cold'],
    flag: c['flag'],
    pinned: c['pinned'],
  );
  static Map<String, Object?> encode(InboxMessage m) => {
    'id': m.id,
    'text': m.text,
    'date': m.date.microsecondsSinceEpoch,
    'mine': m.mine,
    'sender': m.sender,
    'senderId': m.senderId,
    'state': m.state,
    'replyTo': m.replyTo,
    'replyText': m.replyText,
    'replySender': m.replySender,
    'thread': m.thread,
    'event': m.event,
    'edited': m.edited,
    'versions': m.versions,
    'media': [
      for (final a in m.media) {'kind': a.kind, 'file': a.fileId, 'path': a.path, 'name': a.name},
    ],
    'reactions': [
      for (final r in m.reactions) {'emoji': r.emoji, 'mine': r.mine, 'count': r.count},
    ],
  };
  static InboxMessage decode(Map m) => InboxMessage(
    id: m['id'],
    text: m['text'],
    date: DateTime.fromMicrosecondsSinceEpoch(m['date']),
    mine: m['mine'],
    sender: m['sender'],
    senderId: m['senderId'],
    state: m['state'],
    replyTo: m['replyTo'],
    replyText: m['replyText'],
    replySender: m['replySender'],
    thread: m['thread'],
    event: m['event'],
    edited: m['edited'],
    versions: List<String>.from(m['versions']),
    media: [for (final a in m['media']) InboxMedia(kind: a['kind'], fileId: a['file'], path: a['path'], name: a['name'])],
    reactions: [for (final r in m['reactions']) InboxReaction(emoji: r['emoji'], mine: r['mine'], count: r['count'])],
  );
}
