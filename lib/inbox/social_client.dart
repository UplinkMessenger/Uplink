import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:uplink_core/uplink_core.dart' as core;

import '../app/app_seen.dart';
import '../app_core.dart';
import '../app_state.dart';
import 'inbox_network.dart';
import 'office_wire.dart';

/// Flutter owns the HTTP and timer handles, settings and the current display.
/// These clients use the same office protocol in process, without a helper.
abstract class SocialClient extends InboxNetwork {
  SocialClient({required this.id, required this.name, required this.options, this.client, this.soon = false});

  @override
  final String id;
  @override
  final String name;
  @override
  final bool soon;
  final Map<String, String> options;
  final HttpClient? client;

  late final _plan = core.officePlan(id: id, client: '', temp: '');
  late final _view = OfficeView()..show(id, jsonDecode(_plan.initial!));
  Set<String> _older = const {};
  OfficeLoop? _loop;

  @override
  InboxState get state => _view.state;
  @override
  InboxStep get step => _view.step;
  @override
  String? get error => _view.fault;
  @override
  String? get account => _view.account;
  @override
  List<InboxChat> get chats => _view.chats;
  @override
  List<InboxMessage> messagesOf(String chatId) => _view.messages[chatId] ?? const [];
  bool hasOlder(String chatId) => _older.contains(chatId);

  @override
  Future<void> start(AppState app) async {
    _disconnect();
    AppSeen.follow();
    _loop = OfficeLoop(AppCore.of(app).running, client, (frame) {
      if (frame['session'] case final String saved) {
        app.set(_plan.key, saved);
      } else {
        _view.show(id, frame);
        _older = Set<String>.from(frame['older']);
        notifyListeners();
      }
    }, _disconnect);
    AppSeen.now.addListener(_visibility);
    final boot = core.officeBoot((
      id: id, client: '', session: app.choice(_plan.key, ''), secret: null, visible: AppSeen.now.value, folder: null, options: jsonEncode(options),
    ));
    await request('start', jsonDecode(boot) as Map<String, Object?>);
  }

  void _visibility() => request('visible', {'visible': AppSeen.now.value}).ignore();

  Future<Object?> request(String op, [Map<String, Object?> args = const {}]) async {
    try {
      return await _loop?.channel.send(op, args);
    } on StateError {
      // Sign-out, another sign-in or disposal cancelled a pending turn.
      return null;
    } on TimeoutException {
      return null;
    }
  }

  @override
  set watching(String? chatId) => request('watch', {'chat': chatId}).ignore();

  Future<void> refresh() async {
    await request('refresh');
  }

  @override
  Future<void> load(String chatId, {bool older = false}) async {
    await request('load', {'chat': chatId, 'older': older});
  }

  @override
  Future<void> send(String chatId, String text) async {
    if (await request('send', {'chat': chatId, 'text': text}) != true) sendFailed();
  }

  @override
  Future<void> markRead(String chatId) async {
    await request('read', {'chat': chatId});
  }

  @override
  Future<void> deleteChat(String chatId) async {
    await request('delete', {'chat': chatId});
  }

  @override
  bool canDeleteForEveryone(String chatId, InboxMessage message) => core.socialDelete(id, message.mine);

  @override
  Future<void> deleteMessage(String chatId, String messageId, {bool forEveryone = false}) async {
    final action = await request('delete', {'chat': chatId, 'message': messageId, 'everyone': forEveryone});
    if (action == 'local') await super.deleteMessage(chatId, messageId);
  }

  @override
  Future<void> signOut() async {
    await request('signOut');
  }

  void _disconnect() {
    AppSeen.now.removeListener(_visibility);
    _loop?.dispose();
    _loop = null;
  }

  @override
  void dispose() {
    _disconnect();
    super.dispose();
  }
}
