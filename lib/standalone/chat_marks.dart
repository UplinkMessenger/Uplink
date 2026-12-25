/// What the person said of each conversation with a friend by username: pinned, muted, archived, or none of them, and
/// when. The conversations themselves have the same as they are now ([ChatThread]); this is the person's own word, which
/// the account's other devices are told (lib/account/shared_parts.dart). It is kept by the friend's address, so a word
/// said on the phone waits here for a conversation this device doesn't have yet.
library;

import 'dart:convert';
import 'dart:math' as math;

import '../app_state.dart';

enum ChatMark { pinned, muted, archived }

class ChatMarks {
  static const key = 'chat_marks';
  static const _most = 1500;
  AppState? _app;

  /// ms since 1970 by the mark and the address (`pinned:@maya`): above 0 said on, below 0 said off.
  final Map<String, int> _said = {};

  /// The words said on this device since the app was opened, and by no other device after.
  final Set<String> _here = {};

  /// Told as a word is said on this device.
  void Function()? onSaid;

  /// Keeps them with [app]'s choices from now on, joined with those kept before.
  void start(AppState app) {
    _app = app;
    try {
      for (final e in (jsonDecode(app.choice(key, '{}')) as Map).entries) {
        if (e.value is int) _newer('${e.key}', e.value as int);
      }
    } catch (_) {}
  }

  Map<String, int> get said => Map.unmodifiable(_said);

  static String nameOf(ChatMark mark, String address) => '${mark.name}:${address.toLowerCase()}';

  /// When [mark] was last said of [address], below 0 where it was taken off; null where nobody said.
  int? of(ChatMark mark, String address) => _said[nameOf(mark, address)];

  /// The person set [mark] on or off, now, or no earlier than [from]: a friend's clock may run ahead of this one's, and
  /// an archive is told from what they wrote after it by the time.
  void say(ChatMark mark, String address, bool on, {int from = 0}) {
    final name = nameOf(mark, address);
    final at = [DateTime.now().millisecondsSinceEpoch, from, (_said[name]?.abs() ?? 0) + 1].reduce(math.max);
    _said[name] = on ? at : -at;
    _here.add(name);
    _keep();
    onSaid?.call();
  }

  /// Whether the word on [mark] of [address] is this device's own, said since the app was opened.
  bool saidHere(ChatMark mark, String address) => _here.contains(nameOf(mark, address));

  /// Notes what was so before anybody counted ([at] is then the least there is), where there is no word yet.
  void found(ChatMark mark, String address, bool on, {int at = 1}) {
    final name = nameOf(mark, address);
    if (_said.containsKey(name)) return;
    _said[name] = on ? math.max(at, 1) : -math.max(at, 1);
    _keep();
  }

  /// Another device's word: true where it is newer than the one here.
  bool take(String name, int said) {
    if (!_newer(name, said)) return false;
    _keep();
    return true;
  }

  bool _newer(String name, int said) {
    final had = _said[name];
    if (said == 0 || (had != null && had.abs() >= said.abs())) return false;
    _said[name] = said;
    _here.remove(name);
    return true;
  }

  void _keep() {
    if (_said.length > _most) {
      // What says only that nothing is on goes first, the oldest before the rest.
      final names = _said.keys.toList()
        ..sort((a, b) {
          final off = (_said[a]! > 0 ? 1 : 0) - (_said[b]! > 0 ? 1 : 0);
          return off != 0 ? off : _said[a]!.abs().compareTo(_said[b]!.abs());
        });
      names.take(_said.length - _most).forEach(_said.remove);
    }
    _app?.keep(key, jsonEncode(_said));
  }
}
