import 'dart:convert';
import 'dart:io';
import '../platform_info.dart';

import 'package:flutter/foundation.dart';

import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import '../sms.dart';
import '../standalone/chat_notice.dart';
import '../standalone/friend_directory.dart';
import '../standalone/overlay.dart';
import 'desk.dart' show restartApp;
import 'link/session.dart' show LinkDown;
import 'platform.dart';
import 'private_files.dart';
import 'remote.dart';

/// A computer paired with a phone, with friends and circles of its own.
///
/// Texts are the phone's, asked across the link ([LinkCalls], [inner]). Friends by username are this computer's: the
/// phone hands over its identity, its friends and its conversations with them once ([adopt], over the pairing's own
/// sealed link), and from then on this computer is on the relay server's hub as a device of that identity beside the
/// phone (services/relay/lib/hub.dart: a name's devices are each handed what is sent to it), so friends reach it with the phone
/// switched off. What is about an `@username` address, or a conversation kept here, is answered here, as on the phone
/// ([UsernameOverlay]); the routes' identity and the list of friends are this computer's too.
class DeskOwnCalls extends UsernameOverlay implements CapableCalls, OwnNetworkCalls {
  DeskOwnCalls(this.link, this.dir, {this.keychain = true}) : super(_PhoneTexts(link), File('${dir.path}/chats.json'));

  /// Where this computer keeps them: its own folder beside the pairing.
  final Directory dir;

  /// Whether the identity is kept in the Keychain (a release build) or in the folder (a test, a build of one's own).
  final bool keychain;

  /// The name the identity is kept under in the Keychain.
  static const _account = 'desk-own-identity';

  /// The identity taken on from the phone, once read; and this computer's friends by username, as JSON.
  NetKeys? _keys;
  String _buddyJson = '[]';

  /// The link to the phone, which answers everything this does not.
  final LinkCalls link;

  /// A friend's notification is this computer's to say, where it has any (a Mac: lib/desktop/notices.dart), and to
  /// take away once read. Asked of the link to the phone, as an Android phone asks its own side, both were refused
  /// ("That is done on the phone."), so a friend's message here came with nothing said.
  @override
  Future<void> sayNotice(Map<String, Object?> notice) async => ChatNotice.onComputer?.call(notice);

  @override
  Future<void> dropNotice(int thread) async => ChatNotice.offComputer?.call(thread);

  /// Opens the app again ('restartApp'): a new copy, as desk.dart does; false under a test, which sets its own.
  Future<bool> Function() restart = _restartHere;

  static Future<bool> _restartHere() async {
    if (PlatformInfo.environment.containsKey('FLUTTER_TEST')) return false;
    await restartApp();
    return true;
  }

  /// What an Uplink account asks of the install it is on (lib/account/account.dart, SmsAccountPort): answered here, on
  /// this computer, and never passed to the phone. Passed on, as every call this does not answer is, a sign-in here
  /// would have put the account's identity into the phone and its words in the phone's vault (2026-11-18, found as
  /// Matt asked for "a way to login on desktop just to claim a username").
  static final _identity = core.deskOwnIdentity();
  static final accountCalls = Set<String>.unmodifiable(_identity.calls);

  @override
  Set<String> get caps => link.caps;

  /// The files in [dir]: the friends' list, the identity where the Keychain does not hold it, a secret by its name
  /// (cut down to lower-case letters, digits and _), and what the phone said of its account.
  File get _buddyFile => File('${dir.path}/buddies.json');
  File get _keyFile => File('${dir.path}/identity.key');
  File get _phoneAccountFile => File('${dir.path}/phone_account.json');

  /// The Uplink account the phone is signed in to, as it last said in a handover: its address and username, so Settings
  /// › Me can ask this computer to sign in to the same one, and warn before another. Null where it is in none, or is a
  /// phone from before it said.
  ({String address, String username})? get phoneAccount {
    try {
      return core.deskPhoneAccount(_phoneAccountFile.readAsStringSync());
    } catch (_) {
      return null;
    }
  }

  /// What the phone said of its account in a handover ([handover]'s `account`), kept for [phoneAccount].
  void takePhoneAccount(Object? account) => keepPhoneAccount(dir, account);

  /// The same without a [DeskOwnCalls] made yet: written into [dir], or deleted where the phone says it is in none.
  /// Anything that is not the phone's answer leaves what was kept.
  static void keepPhoneAccount(Directory dir, Object? account) {
    try {
      _storePhoneAccount(dir, account is Map ? jsonEncode(account) : null);
    } catch (_) {}
  }

  static void _storePhoneAccount(Directory dir, String? record) {
    if (record == null) return;
    try {
      final f = File('${dir.path}/phone_account.json');
      String? was;
      try {
        was = f.readAsStringSync();
      } catch (_) {}
      final plan = core.deskAccountWrite(record, was);
      if (plan.text case final text?) {
        f.writeAsStringSync(text);
      } else if (plan.clear && f.existsSync()) {
        // The phone answered, and is in no account now.
        f.deleteSync();
      }
    } catch (_) {}
  }

  /// The phone's identity let go of here ('identityForget', signing out of an account on this computer): the next
  /// start finds nothing adopted, and the handover takes the phone's identity on again, so a computer signed out goes
  /// back to being the same you as its phone rather than someone new beside it.
  Future<void> _forgetIdentity() async {
    if (keychain) await MacPlatform.keyDelete(_account);
    for (final name in _identity.clear) {
      final f = File('${dir.path}/$name');
      if (f.existsSync()) f.deleteSync();
    }
    // A write of the key cut short leaves it in the writer's own temporary file (PrivateFileWriter:
    // `<file>.<pid>.<count>.<random>.tmp`), the secret in it as it is.
    if (dir.existsSync()) {
      for (final f in dir.listSync().whereType<File>()) {
        if (core.deskIdentityTemp(f.uri.pathSegments.last)) f.deleteSync();
      }
    }
    chats.friends.forgetPeers();
    _keys = null;
  }

  /// Whether the phone's identity has been taken on here: only then is this used (lib/desktop/main.dart).
  static bool adoptedIn(Directory dir) => File('${dir.path}/adopted.json').existsSync();

  @override
  Future<bool> load() async {
    if (!await super.load()) return false;
    try {
      _buddyJson = await _buddyFile.readAsString();
    } catch (_) {
      _buddyJson = '[]';
    }
    keepBuddies(_buddyJson);
    final kept = (await VaultFiles.read(_keyFile, _account, vault: keychain))?.trim();
    if (kept != null && kept.length == _identity.digits) {
      try {
        _keys = NetKeys.fromScalar(NetCrypto.unhex(kept));
      } catch (_) {}
    }
    return true;
  }

  /// Takes on what the phone handed over ([handover]): its identity, its friends by username and its conversations
  /// with them. The identity is kept as the phone keeps it, in the Keychain (or this folder, for a build of one's own).
  static Future<void> adopt(Directory dir, Map<String, Object?> handover, {bool keychain = true}) async {
    dir.createSync(recursive: true);
    final chats = File('${dir.path}/chats.json');
    final plan = core.deskAdoption(jsonEncode(handover), chats.existsSync());
    if (plan == null) throw const FormatException('Invalid phone handover');
    final keys = NetKeys.fromScalar(NetCrypto.unhex(plan.scalar));
    for (final step in plan.writes) {
      switch (step) {
        case core.DeskAdoptWrite.vault:
          await VaultFiles.keep(File('${dir.path}/identity.key'), _account, plan.scalar, vault: keychain);
        case core.DeskAdoptWrite.account:
          _storePhoneAccount(dir, plan.account);
        case core.DeskAdoptWrite.buddies:
          File('${dir.path}/buddies.json').writeAsStringSync(plan.buddies);
        case core.DeskAdoptWrite.history:
          // A concurrent first chat may have created the file during the vault write.
          if (!chats.existsSync()) chats.writeAsStringSync(plan.chats!);
        case core.DeskAdoptWrite.marker:
          File('${dir.path}/adopted.json').writeAsStringSync(core.deskAdopted(keys.id, DateTime.now().millisecondsSinceEpoch));
      }
    }
  }

  /// This computer's list, for the phone to take in.
  String get buddyJson => _buddyJson;

  /// Takes a new list of friends: held, written to its file, and the screens told the choices changed, unless [quiet]
  /// (Sms.buddiesKeep).
  void _keepBuddyJson(String json, {bool quiet = false}) {
    _buddyJson = json;
    keepBuddies(json);
    try {
      _buddyFile.writeAsStringSync(json);
    } catch (_) {}
    if (!quiet) Sms.instance.prefsChanged.add(null);
  }

  @override
  Future<Object?> answerOwn(String method, Map a) async {
    final keys = _keys;
    switch (core.deskOwnMethod(method, keys != null)) {
      // Who this computer is on the routes: the phone's identity, taken on.
      case core.DeskOwnMethod.identity:
        final local = keys!;
        return {'id': local.id, 'key': base64Encode(local.public)};
      case core.DeskOwnMethod.sign:
        return NetCrypto.sign(keys!, (a['message'] as List).cast<int>());
      case core.DeskOwnMethod.peers:
        return chats.friends.peers(keys!);
      // An Uplink account on this computer ([accountCalls]): its identity, the account's words and password key kept
      // beside it (the Keychain, or this folder in a build of one's own, as the standalone computer keeps them), and a
      // clean start. None of these reaches the phone.
      case core.DeskOwnMethod.exportIdentity:
        if (keys == null) throw StateError('This computer has not taken on an identity yet');
        return keys.scalar;
      case core.DeskOwnMethod.importIdentity:
        final made = NetKeys.fromScalar((a['scalar'] as List).cast<int>());
        final hex = NetCrypto.hex(made.scalar);
        // The Keychain, or Windows' or Linux's vault; a key left in the folder from before is not read in its place.
        await VaultFiles.keep(_keyFile, _account, hex, vault: keychain);
        chats.friends.forgetPeers();
        _keys = made;
        return null;
      case core.DeskOwnMethod.forgetIdentity:
        await _forgetIdentity();
        return true;
      case core.DeskOwnMethod.keepSecret:
        final name = '${a['name']}', value = '${a['value'] ?? ''}';
        final secret = core.deskOwnSecret(name, value.length);
        final file = File('${dir.path}/${secret.file}');
        if (secret.remove) {
          await VaultFiles.forget(file, secret.slot, vault: keychain);
          return null;
        }
        await VaultFiles.keep(file, secret.slot, value, vault: keychain);
        return null;
      case core.DeskOwnMethod.readSecret:
        final name = '${a['name']}';
        final secret = core.deskOwnSecret(name, null);
        return VaultFiles.read(File('${dir.path}/${secret.file}'), secret.slot, vault: keychain);
      case core.DeskOwnMethod.restart:
        // What an account changes here (the identity, the friends' list) is written as it is changed, before this.
        return restart();
      // Friends by username, kept here.
      case core.DeskOwnMethod.keepBuddies:
        _keepBuddyJson((a['json'] as String?) ?? '[]', quiet: a['quiet'] == true);
        return null;
      case core.DeskOwnMethod.readBuddies:
        return _buddyJson;
      // Where encryption stands: the phone's for its numbers, these for friends by username.
      case core.DeskOwnMethod.encryption:
        List<Object?> phone;
        try {
          phone = FriendDirectory.phoneRecords(await inner.invokeMethod<List>('e2eList'));
        } catch (_) {
          phone = const [];
        }
        return [...phone, ...chats.friends.states()];
      // The computer has no texts route of its own: what a friend is sent goes by the hub.
      case core.DeskOwnMethod.unavailable:
        return false;
      case core.DeskOwnMethod.drain:
        return const [];
      // A new message from a friend: told of on this computer, not by the phone.
      case core.DeskOwnMethod.ignore:
        return null;
      case core.DeskOwnMethod.reject:
        throw StateError('$method is this computer\'s, not the phone\'s');
      case core.DeskOwnMethod.pass:
        return UsernameOverlay.pass;
    }
  }

  @visibleForTesting
  NetKeys? get keys => _keys;
}

/// The link already returns cached texts when possible. Without a cache, an
/// offline phone contributes nothing to the lists the desktop can fill itself.
class _PhoneTexts implements SmsCalls {
  const _PhoneTexts(this.link);
  final LinkCalls link;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    try {
      return await link.invokeMethod<T>(method, arguments);
    } on LinkDown {
      if (method == 'conversations' || method == 'archivedCount') return null;
      if (method == 'conversationsPage' && (arguments?['offset'] ?? 0) == 0) return null;
      rethrow;
    }
  }
}
