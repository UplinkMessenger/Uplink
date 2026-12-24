// The loop Teams' and Google Chat's helper programs run: a request a line on standard input, answers and what changed
// on standard output, both as JSON. The app's side of it is lib/inbox/office_bridge.dart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ghost_messaging/inbox/office_runtime.dart';
import 'package:ghost_messaging/inbox/office_wire.dart';

Future<void> runAdapter(InboxNetwork Function(Map) create) async {
  InboxNetwork? provider;
  void emit(Map m) => stdout.writeln(jsonEncode(m));
  // Only send changed timelines. There is no inbox-wide content subscription.
  final sent = <String, List<InboxMessage>>{};
  List<InboxChat>? chats;
  void snapshot() {
    final n = provider!;
    if (n.state != InboxState.ready) sent.clear();
    final changes = <String, Object>{};
    for (final c in n.chats) {
      final messages = n.messagesOf(c.id);
      if (identical(sent[c.id], messages) || messages.isEmpty && !sent.containsKey(c.id)) continue;
      sent[c.id] = messages;
      changes[c.id] = messages.map(OfficeWire.encode).toList();
    }
    final faces = <String, String>{};
    for (final chat in changes.keys) {
      for (final m in n.messagesOf(chat)) {
        final url = n.faceOf(m.senderId);
        if (url != null) faces[m.senderId] = url;
      }
    }
    final code = n.code;
    emit({
      'state': n.state.name,
      'step': n.step.name,
      'account': n.account,
      'identity': n.portableAccountId,
      'error': n.error,
      if (code != null) 'code': {'user': code.user, 'page': code.page, 'until': code.until.millisecondsSinceEpoch},
      if (!identical(chats, n.chats)) 'chats': n.chats.map(OfficeWire.chat).toList(),
      if (faces.isNotEmpty) 'faces': faces,
      if (changes.isNotEmpty) 'messages': changes,
    });
    if (!identical(chats, n.chats)) {
      chats = n.chats;
      final live = n.chats.map((c) => c.id).toSet();
      sent.removeWhere((key, _) => !live.contains(key));
    }
  }

  Future<Object?> dispatch(Map request) async {
    final op = request['op'];
    if (op == 'start' && provider == null && request['version'] == OfficeWire.version) {
      final n = provider = create(request);
      if (n.id != request['provider']) throw const FormatException();
      n.changed = snapshot;
      final store = AdapterSession(n.id, request['session'], (s) => emit({'session': s}));
      PacedTimer.update(request['visible']);
      await n.clearLeft(store);
      await n.start(store);
      snapshot();
      return OfficeWire.version;
    }
    final n = provider!;
    final String chat = request['chat'] ?? '', message = request['message'] ?? '';
    if (request['hidden'] != null) n.hiddenFromDirectory = Set<String>.from(request['hidden']);
    switch (op) {
      case 'visible':
        PacedTimer.update(request['visible']);
      case 'watch':
        n.watching = request['chat'];
      case 'begin':
        final answer = await n.begin();
        return answer is String ? answer : null;
      case 'cancel':
        n.cancel();
      case 'signOut':
        await n.signOut();
      case 'load':
        await n.load(chat, older: request['older']);
      case 'read':
        await n.markRead(chat);
      case 'send':
        await n.send(chat, request['text']);
      case 'reply':
        await n.reply(chat, message, request['text']);
      case 'delete':
        await n.deleteMessage(chat, message, forEveryone: request['everyone']);
      case 'react':
        await n.react(chat, message, request['emoji'], remove: request['remove']);
      case 'file':
        return n.fileOf(request['file']);
      case 'find':
        return (await n.findPeople(request['query'])).map(OfficeWire.contact).toList();
      case 'lookup':
        return (await n.lookupPeople(request['query'])).map(OfficeWire.contact).toList();
      case 'chat':
        return n.chatWith(OfficeWire.person(n.id, request['contact']));
      default:
        throw const FormatException();
    }
    return null;
  }

  Future<void> answer(Map request) async {
    try {
      var failed = false;
      final result = await runZoned(
        () => dispatch(request),
        zoneValues: {
          #failure: () {
            failed = true;
          },
        },
      );
      emit({'reply': request['id'], 'result': result, if (failed) 'failed': true});
    } on LookupPermission catch (e) {
      emit({'reply': request['id'], 'permission': e.message});
    } catch (_) {
      emit({'reply': request['id'], 'failed': true});
    }
  }

  await for (final line in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    unawaited(answer(jsonDecode(line) as Map));
  }
  provider?.dispose();
}
