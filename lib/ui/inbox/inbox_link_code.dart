import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../net/pair_room.dart';
import '../../platform_info.dart';
import '../../sms.dart';
import '../common/common.dart';

/// A phone cannot scan its own linking code. A companion page can display
/// the current code while this screen stays open.
class InboxLinkCode {
  InboxLinkCode(PairRoom? pairing, this.current) : _room = pairing ?? (PlatformInfo.isAndroid ? PairRoom() : null);

  final PairRoom? _room;
  final String? Function() current;
  bool _sharing = false;
  bool _closed = false;

  bool get available => _room != null;
  String? get link => _room?.link;

  void refresh() {
    final room = _room;
    if (_closed || room == null || !room.open) return;
    final code = current();
    if (code != null) room.showCode(code);
  }

  Future<void> share(BuildContext context, String service) async {
    final room = _room;
    if (room == null || _sharing || _closed) return;
    _sharing = true;
    try {
      if (!room.open && !await room.openRoom(onCame: refresh)) {
        if (!_closed && context.mounted) {
          toast(
            context,
            "Uplink's relay can't be reached right now, so the code can't go to another screen. Check Settings › Network.",
            tone: GlacierToastTone.danger,
          );
        }
        return;
      }
      if (_closed || !context.mounted || current() == null) return;
      refresh();
      final url = room.link;
      if (url != null) await Sms.instance.shareText('Link $service to Uplink', url);
    } catch (_) {
      if (!_closed && context.mounted) {
        toast(context, "Couldn't share the link. Try again.", tone: GlacierToastTone.danger);
      }
    } finally {
      _sharing = false;
    }
  }

  void close({bool linked = false}) {
    if (_closed) return;
    _closed = true;
    final room = _room;
    if (room == null) return;
    if (linked && room.open) room.done();
    room.close();
  }
}
