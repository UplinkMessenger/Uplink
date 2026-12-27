import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../inbox/code_on_computer.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../app/native_client.dart';
import '../../net/pair_room.dart';
import '../../platform_info.dart';
import '../../sms.dart';
import '../common/common.dart';

/// A phone cannot scan its own linking code. The person's own computer draws it once they press for it here
/// ([onComputer]), or a companion page does, at a link they share. Either shows the current code while this screen stays
/// open.
class InboxLinkCode {
  InboxLinkCode(PairRoom? pairing, this.current, {String? service}) : _room = pairing ?? (PlatformInfo.isAndroid ? PairRoom() : null) {
    final codes = CodeOnComputer.instance;
    if (service != null && codes != null && NativeClient.current == NativeClient.android) computer = CodeForComputer(codes, service);
  }

  final PairRoom? _room;
  final String? Function() current;

  /// The code on the person's computer; null on a computer.
  CodeForComputer? computer;
  bool _sharing = false;
  bool _closed = false;

  bool get available => _room != null;
  String? get link => _room?.link;

  core.LoginShare _plan({bool code = false, bool linked = false}) => core.loginShare(
    closed: _closed,
    code: code,
    asking: computer?.asking ?? false,
    sharing: _sharing,
    open: _room?.open ?? false,
    linked: linked,
  );

  void refresh() {
    if (_closed) return;
    final code = current();
    if (code == null) return;
    computer?.refresh(code);
    if (_plan(code: true).refresh) _room?.showCode(code);
  }

  /// Puts the code on the person's computer, and says so where none is there to take it.
  Future<void> onComputer(BuildContext context) async {
    final computer = this.computer, code = current();
    if (computer == null || code == null || !_plan(code: true).computer) return;
    final ok = await computer.show(code);
    if (ok || _closed || !context.mounted) return;
    toast(context, 'No computer of yours answered. Open Uplink on it, signed in to your account and up to date, or show the code another way.'.t);
  }

  /// The row that does it, on a phone. [name] is the service's, whose code may not be there yet.
  Widget? computerRow(BuildContext context, String name) {
    final computer = this.computer;
    if (computer == null) return null;
    return ListenableBuilder(
      listenable: computer,
      builder: (context, _) {
        final code = current();
        final enabled = _plan(code: code != null).computer;
        return SettingRow(
          key: const ValueKey('link-on-computer'),
          icon: const AppIcon(Lucide.laptop, size: 18),
          label: code == null ? 'Asking {name} for a code…'.tf({'name': name}) : computer.asking ? 'Asking your computer…' : 'Show it on my computer',
          hint: const Tr('Uplink on your computer draws the code by itself, where it is open and signed in to your account.'),
          disabled: !enabled,
          onPress: enabled ? () => unawaited(onComputer(context)) : null,
        );
      },
    );
  }

  Future<void> share(BuildContext context, String service) async {
    final room = _room;
    if (room == null || !_plan().share) return;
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
    final done = _plan(linked: linked).done;
    _closed = true;
    computer?.dispose();
    computer = null;
    final room = _room;
    if (room == null) return;
    if (done) room.done();
    room.close();
  }
}
