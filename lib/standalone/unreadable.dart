import 'package:flutter/widgets.dart';

import '../ui/common/app_scale.dart';
import 'chats.dart';

/// What an iPhone or a computer of its own shows in the app's place where what it keeps couldn't be read as it started
/// (StandaloneCalls.loadAgain): said, and nothing started, so nothing is written over what is there. Drawn with no
/// stylesheet, since it stands before anything is loaded.
class StoreUnreadableNotice extends StatelessWidget {
  const StoreUnreadableNotice({super.key, required this.device, this.keychain = false, this.title, this.detail});

  /// For what stopped the start, [why]. Where it was too little room it is said how much there has to be.
  factory StoreUnreadableNotice.of(Object? why, {required String device}) => why is! NoRoom
      ? StoreUnreadableNotice(device: device)
      : StoreUnreadableNotice(
          device: device,
          title: 'Uplink needs more free space on this $device.',
          detail:
              'It has a new way to keep your conversations, and needs about ${why.megabytes} MB free to move them. Nothing was changed. Free up some space, then open Uplink again.',
        );

  /// What this is called in the words: 'iPhone', 'computer'.
  final String device;
  final bool keychain;
  final String? title;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFFFFFFFF), soft = Color(0xFFB8B8B8);
    const face = TextStyle(fontFamily: 'Inter Variable', decoration: TextDecoration.none, color: ink);
    return AppScale(child: Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: const Color(0xFF000000),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(title ?? (keychain ? (device != 'iPhone' ? 'Uplink couldn’t access your login keychain.' : 'Uplink couldn’t access secure storage.') : 'Uplink couldn\'t read what it keeps on this $device just now.'), textAlign: TextAlign.center, style: face.copyWith(fontSize: 20, height: 1.35, fontWeight: FontWeight.w600)),
                const SizedBox(height: 10),
                Text(detail ?? (keychain ? (device == 'iPhone' ? 'Unlock your iPhone, then reopen Uplink. Uplink won’t replace your saved keys.' : 'Unlock your keyring and reopen Uplink. Uplink won’t replace your saved keys. On Linux, enable a Secret Service keyring such as GNOME Keyring or KWallet.') : 'Nothing was changed. Quit it and open it again; if this keeps happening, the $device may be short of space.'), textAlign: TextAlign.center, style: face.copyWith(fontSize: 15, height: 1.45, color: soft)),
              ]),
            ),
          ),
        ),
      ),
    ));
  }
}
