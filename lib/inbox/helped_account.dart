import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart';

import '../app_state.dart';
import '../sms.dart';
import 'helper_start.dart';
import 'helper_store.dart';
import 'helper_watch.dart';
import 'inbox_network.dart';
import 'linked_account.dart';

export 'linked_account.dart' show HelperLink, LinkedAccount;

/// An account whose helper is a program of its own (native/bridges): run as a child process, and started again where it ends.
abstract class HelpedAccount extends LinkedAccount with HelperWatch {
  HelpedAccount({this.soon = false, super.link, super.folder});

  @override
  final bool soon;

  /// Whether the helper seals its session with a key it is given (lib/inbox/helper_start.dart).
  bool get isSealed => true;

  /// A start under way: asked again meanwhile (a synced sign-in switching the plugin on while the app's own start is
  /// still finding the helper), it waits for that one rather than start a second helper on the same folder.
  Future<void>? _starting;
  late bool Function() _wanted;

  HelperLife _life({bool wanted = true, bool same = true, bool talking = false, bool busy = false}) => helperLife((
    disposed: isDisposed, active: isUp, running: helper != null, wanted: wanted, soon: soon, starting: _starting != null,
    same: same, talking: talking, busy: busy,
  ));

  @override
  Future<void> start(AppState app) {
    final before = _starting;
    switch (_life(wanted: before == null || _wanted()).launch) {
      case .skip:
        return Future.value();
      case .join:
        return before!;
      case .start:
        break;
    }
    final wanted = _wanted = helperAsked();
    return _starting = _start(app, before, wanted).whenComplete(() {
      if (identical(_wanted, wanted)) _starting = null;
    });
  }

  Future<void> _start(AppState app, Future<void>? before, bool Function() wanted) async {
    // Enabled again while a cancelled start still owns the folder. Wait for it to close first.
    if (before != null) await before;
    if (gone case final closing?) await closing;
    if (!wanted()) return;
    await takeUp(app);
    if (!wanted()) return;
    final started = there == null ? null : await (link ?? startHelper)();
    if (!wanted()) {
      await started?.close();
      return;
    }
    if (started == null) {
      await putDown();
      if (!wanted()) return;
      state = InboxState.unavailable;
      error = HelperStore.instance.error(helperName!) ?? 'The $name helper isn\'t in this build.';
      notifyListeners();
      return;
    }
    // Started meanwhile by its own watch ([_startAgain]).
    if (helper != null) return unawaited(started.close());
    state = InboxState.signedOut;
    listen(started);
    notifyListeners();
    await untilItStands();
    if (wanted()) await _clearLeft();
  }

  @override
  void listen(HelperLink link) {
    helperUp();
    super.listen(link);
  }

  /// Its helper is ended, and started again as one that ended by itself is (lib/inbox/helper_watch.dart). Not while
  /// anything is on its way.
  @override
  Future<bool> reconnect() async {
    final link = helper;
    if (link == null || !_life(talking: isTalking).reconnect) return false;
    final busy = await core.linkedIsBusy(there!);
    if (!_life(talking: isTalking, busy: busy, same: identical(helper, link)).reconnect) return false;
    ended(link);
    await letEnd(link.close());
    return true;
  }

  /// Whether something goes on that would end with the helper, and the core doesn't know of.
  bool get isTalking => false;

  @override
  Future<void> releaseRuntime() async {
    final link = helper;
    if (link != null) ended(link);
    helperDone();
    state = InboxState.unavailable;
    notifyListeners();
    await putDown();
    if (link != null) await letEnd(link.close());
  }

  @override
  bool ended(HelperLink link) {
    if (!super.ended(link)) return false;
    _stopped();
    return true;
  }

  /// Its next start is asked for, and said where it has ended a few times in a row.
  void _stopped() {
    helperEnded(_startAgain);
    if (troubled) error = HelperStore.instance.error(helperName!) ?? keepsStopping;
    notifyListeners();
  }

  Future<void> _startAgain(bool Function() wanted) async {
    if (!_life().accept) return;
    final started = await (link ?? startHelper)();
    // Switched off meanwhile, or started by the person.
    if (!_life(wanted: wanted()).accept) return unawaited(started?.close());
    if (started == null) return _stopped();
    // Signed out of meanwhile.
    if (state == InboxState.unavailable) state = InboxState.signedOut;
    listen(started);
  }

  @override
  void stood(InboxState was, LinkedNews? had) {
    super.stood(was, had);
    if (helperRecovered(away: had?.standing == LinkedStanding.away, back: news!.standing != LinkedStanding.away, stopped: error == keepsStopping)) error = null;
  }

  @override
  bool get isThere => super.isThere || helperComing;

  @override
  Future<bool> keptHere(AppState app) async {
    final it = Directory(dir);
    return await it.exists() && !await it.list().isEmpty;
  }

  @override
  Future<void> clearLeft(AppState app) async {
    if (helperClearLeft(choice: app.choice(linkedSwitch(id, false).key, ''), signedOut: false, empty: false)) await clearLeftBehind(dir);
  }

  /// The helper says nobody is signed in: the files an earlier sign-out left here go. The core has let go of the rest.
  Future<void> _clearLeft() async {
    if (helperClearLeft(signedOut: state == InboxState.signedOut, empty: rows.isEmpty)) await clearLeftBehind(dir);
  }

  /// The key the helper's session file is sealed with, once it has been started.
  Uint8List? sealKey;

  /// The helper: beside the app on a computer where this copy carries it (Contents/Helpers on a Mac, the program's
  /// folder on Windows and Linux; and, in a build of one's own, where [helperPlace] says), else fetched and held to its pin
  /// (lib/inbox/helper_store.dart), as it always is on Android.
  @override
  Future<HelperLink?> startHelper() async {
    String? binary;
    final it = helperName!;
    if (HelperStore.here != null) {
      binary = await HelperStore.instance.locate(it, beside: [?helperPlace('$it-sidecar', env: 'GHOST_${it.toUpperCase()}SIDECAR')]);
    }
    if (binary == null || !File(binary).existsSync()) return null;
    await Directory(dir).create(recursive: true);
    try {
      sealKey = isSealed ? await HelperSeal.keyFor(id, dir) : null;
      return _Program(await HelperSeal.start(binary, dir, key: sealKey), there!, id);
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    helperDone();
    super.dispose();
  }
}

/// The helper as a child process: a line of JSON to its stdin for each thing said, a line from its stdout for each
/// thing heard, and its stderr as its log.
class _Program implements HelperLink {
  _Program(this._it, LinkedService network, String id) {
    _it.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(_in.add, onDone: () {
      // It says no more, so it has ended or is no use: those hearing it are told by the stream's own end.
      _it.kill();
      unawaited(_in.close());
    });
    // What was being written to it as it ended fails here, and is answered for by its end.
    unawaited(_it.stdin.done.then((_) {}, onError: (_) {}));
    // The helper's log (also beside its session): warnings and its own lines about requests go to the Developer log.
    // A helper's own lines name an op and a request number, never a message's words.
    _it.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
      final kept = helperLogLine(network, line);
      if (kept != null) Sms.instance.devLog(id, kept);
    });
  }

  final Process _it;
  final _in = StreamController<String>.broadcast();

  @override
  Stream<String> get heard => _in.stream;

  @override
  void say(String line) {
    try {
      _it.stdin.writeln(line);
    } catch (_) {}
  }

  @override
  Future<void> close() => endHelper(_it);
}
