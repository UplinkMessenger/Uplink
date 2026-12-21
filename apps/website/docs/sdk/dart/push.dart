import 'dart:io';

import 'package:uplink_sdk/uplink_sdk.dart';

Future<void> main() async {
  final keys = Keys.fromHex(Platform.environment['UPLINK_KEY'] ?? '');
  final space = Space.fromLink(Platform.environment['UPLINK_SPACE'] ?? '');
  final hub = await Hub.connect('wss://satellite.im/hub', keys, 'acme-phone');
  final chat = await SpaceChat.open(hub, space, 'Ada');
  final token = Platform.environment['DEVICE_TOKEN'] ?? ''; // from APNs or FCM, as your app was given it
  final data = <String, Object?>{}; // a push's data, as your app is handed it (RemoteMessage.data): u, s, h

  // #region register
  const wants = [PushKind.leaderPost, PushKind.replyToMe];
  await chat.registerPush(
    PushRegistration(platform: 'apns', token: token, wants: wants, app: 'com.acme.app', env: 'production'),
  );
  // On Android: platform 'fcm', and no env or app. Again whenever the token changes.
  // #endregion

  // #region open
  final chats = {chat.pushKeys.scope: chat}; // every chat this device registered, by scope
  final which = chats[data['s']];
  final h = data['h'];
  // Null unless sealed for that space and signed.
  final hint = which == null || h is! String ? null : openHintBase64(which.pushKeys, h);
  if (which != null && hint != null) {
    switch (hintShows(hint, me: hub.id, roster: which.roster, wants: wants)) {
      case PushKind.replyToMe:
        print('${hint.name} replied to you');
      case PushKind.leaderPost:
        print('${hint.name} posted');
      case null:
    }
    print('${hint.id} ${hint.thread}'); // open the chat at this message: its words are only there
  }
  // #endregion

  // #region unregister
  await chat.unregisterPush(); // this space
  await unregisterAllPush(hub); // signing out: every space, on this device
  // #endregion

  await chat.close();
  await hub.close();
}
