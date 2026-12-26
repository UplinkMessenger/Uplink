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
    final code = addLinkReferral(value);
    if (code == null) return null;
    final net = Net.instance;
    final relay = addLinkRelay(value);
    if (relay == relayForLinks(net.hubUrl) || (relay != null && net.homes?.isHere(relay) == true)) return code;
    return null;
  }

  static Future<void> _save(String value) async {
    try {
      await PendingCircleLink.writePref(_key, value);
    } catch (_) {
      // The live link still works if storage isn't available.
    }
  }

  static Future<void> hold(String value) async {
    if (addLinkUsername(value) == null) return;
    _revision++;
    acceptedCode = null;
    link.value = value.trim();
    await _save(addLinkReferral(value) == null ? '' : value.trim());
  }

  static Future<void> prepare({required bool fresh}) async {
    final revision = _revision;
    try {
      final prefs = await PendingCircleLink.readPrefs();
      if (revision != _revision) return;
      final saved = prefs[_key];
      if (link.value == null && saved != null && addLinkReferral(saved) != null) link.value = saved;
      if (!fresh || PlatformInfo.isWeb) return;
      final clip = await PendingCircleLink.installInvite(prefs, fresh: link.value == null);
      if (clip == null || revision != _revision || link.value != null) return;
      if (clip.trim().startsWith('https://') && addLinkReferral(clip) != null) {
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
