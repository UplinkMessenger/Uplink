import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:uplink_sdk/uplink_sdk.dart';

Future<void> main() async {
  final keys = Keys.fromHex(Platform.environment['UPLINK_KEY'] ?? '');
  // As the space's owner kept it.
  final kept = jsonDecode(File('acme-pro.json').readAsStringSync()) as Map<String, Object?>;
  final space = Space.fromInviteJson(kept['space'])!;
  final subscribed = <String>[]; // public keys of who paid since the last run
  final lapsed = <String>{}; // public keys of whose subscription ran out

  // #region open
  final hub = await Hub.connect('wss://satellite.im/hub', keys, 'backend');
  final chat = await SpaceChat.open(
    hub,
    space,
    'Admin',
    members: MembersState.fromJson(kept['members'], space.owner, space.chatRoom),
  );
  // After every change: it holds the space's keys.
  void save() =>
      File('acme-pro.json').writeAsStringSync(jsonEncode({'space': kept['space'], 'members': chat.membersState}));
  // #endregion

  // #region renewals
  if (subscribed.isNotEmpty) chat.addMembers(subscribed); // one signed update; each gets an invite
  final out = [
    for (final m in chat.members ?? <Member>[])
      if (lapsed.contains(m.key)) m.id,
  ];
  for (var i = 0; i < out.length; i += 1000) {
    chat.removeMembers(out.sublist(i, i + 1000 < out.length ? i + 1000 : out.length)); // 1,000 an update
  }
  save();
  // #endregion

  // #region tick
  chat.setHistoryPolicy(HistoryPolicy.lastDays(30));
  Timer.periodic(const Duration(hours: 1), (_) {
    if (chat.tick(DateTime.now().millisecondsSinceEpoch)) save(); // under lastDays, a new key once a day
  });
  // #endregion
}
