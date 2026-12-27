import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart';

import '../circles/pending_link.dart';
import '../net/net.dart';
import '../platform_info.dart';
import 'add_link.dart';

/// An explicit link wins over a saved invite or a download's clipboard handoff.
/// Signup can read the code without consuming the separate friend request.
class PendingAddLink {
  static const _key = 'pending_friend_invite';
  static final link = ValueNotifier<String?>(null);
  static String? acceptedCode;
  static int _revision = 0;

  /// Codes are local to the sender's relay. Never switch relays on the
  /// recipient's behalf or send a private relay's code to another directory.
  static String? localCode(String? value) {
    if (value == null) return null;
    final net = Net.instance;
    return localReferral(link: value, hub: net.hubUrl, here: net.homes?.inUse);
  }

  static Future<void> _save(String value) async {
    try {
      await PendingCircleLink.writePref(_key, value);
    } catch (_) {
      // The live link still works if storage isn't available.
    }
  }

  static Future<void> hold(String value) async {
    final to = openText(value, OpenFrom.phone);
    if (to.place != OpenPlace.add) return;
    _revision++;
    acceptedCode = null;
    link.value = to.target;
    await _save(to.pending ?? '');
  }

  static Future<void> prepare({required bool fresh}) async {
    final revision = _revision;
    try {
      final prefs = await PendingCircleLink.readPrefs();
      if (revision != _revision) return;
      final plan = installInvite(saved: prefs[_key] ?? '', checked: false, fresh: fresh, heldAdd: link.value != null, heldCircle: false);
      if (plan.saved case final saved?) link.value = saved;
      if (!fresh || PlatformInfo.isWeb) return;
      final clip = await PendingCircleLink.installInvite(prefs, fresh: link.value == null);
      if (clip == null || revision != _revision || link.value != null) return;
      if (openText(clip, OpenFrom.clipboard).place == OpenPlace.add) {
        await hold(clip);
      } else {
        await PendingCircleLink.hold(clip);
      }
    } catch (_) {
      // Missing preferences or paste permission must never block signup.
    }
  }

  static String? take() {
    _revision++;
    final held = link.value;
    link.value = null;
    acceptedCode = null;
    if (held != null && addLinkReferral(held) != null) unawaited(_save(''));
    return held;
  }
}
