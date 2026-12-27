import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox_network.dart';
import 'package:ghost_messaging/inbox/linked_account.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:uplink_core/uplink_core.dart';

/// A stand-in for an account's helper that speaks in maps. [lines] is it as the app speaks to it.
mixin MapHelper {
  Stream<Map<String, Object?>> get heard;
  void say(Map<String, Object?> line);
  Future<void> close();

  late final HelperLink lines = _Lines(this);
}

/// A helper that answers requests by id. Tests can delay a reply by returning a future, or refuse it
/// with a [StateError]. Only the answer ever crosses the JSON link.
abstract class ReplyHelper with MapHelper {
  final asked = <Map<String, Object?>>[];
  final _out = StreamController<Map<String, Object?>>.broadcast();
  FutureOr<Object?> Function(Map<String, Object?> request) answer = (_) => null;

  Map<String, Object?> get status;

  @override
  Stream<Map<String, Object?>> get heard => _out.stream;
  void event(Map<String, Object?> line) => _out.add(line);

  @override
  void say(Map<String, Object?> line) {
    asked.add(line);
    unawaited(_reply(line));
  }

  Future<void> _reply(Map<String, Object?> line) async {
    final id = line['id'];
    try {
      final result = await (line['op'] == 'status' ? status : answer(line));
      answered(line);
      event({'id': id, 'ok': true, 'result': result});
    } on StateError catch (e) {
      event({'id': id, 'ok': false, 'error': e.message});
    } on String catch (reason) {
      event({'id': id, 'ok': false, 'error': reason});
    }
  }

  /// What the helper does before it reports success, such as writing a downloaded file.
  void answered(Map<String, Object?> request) {}

  @override
  Future<void> close() async {}
}

class _Lines implements HelperLink {
  _Lines(this._helper);
  final MapHelper _helper;

  @override
  Stream<String> get heard => _Here(_helper.heard.map(jsonEncode));
  @override
  void say(String line) => _helper.say(jsonDecode(line) as Map<String, Object?>);
  @override
  Future<void> close() => _helper.close();
}

/// What is said is heard in the zone it is said in, not in the one the app began to listen in: a widget test starts an
/// account outside its own time and speaks for its helper within it.
class _Here extends StreamView<String> {
  const _Here(super.stream);

  @override
  StreamSubscription<String> listen(void Function(String)? onData, {Function? onError, void Function()? onDone, bool? cancelOnError}) => Zone.current
      .fork(specification: ZoneSpecification(runUnary: <R, T>(_, _, _, f, T said) => f(said)))
      .run(() => super.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError));
}

/// Opens the database [app]'s core keeps everything in, in [folder].
Future<void> openChats(AppState app, Directory folder) =>
    UsernameChats(buddies: () => const [], seat: AppCore.of(app)).open(file: '${folder.path}/chats.db');

extension KeptNow on LinkedAccount {
  /// Writes the account as an older version of the app keeps it, which in a test is all that is kept.
  Future<void> flush() async {
    if (app case final app?) await AppCore.of(app).running.linkedKeepOldForm(0);
  }

  /// What is held of [chat], once the core has given it.
  Future<List<InboxMessage>> opened(String chat) {
    messagesOf(chat);
    return heldMessages(chat);
  }
}
