import 'dart:async';
import 'dart:collection';
import 'dart:ffi';
import 'dart:io' show Directory;
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:uplink_core/uplink_core.dart' as rust;

import '../../platform_info.dart';
import 'node.dart';

/// The native/p2p handle and its Dart port. net::node in the Rust core owns
/// the ABI 2 commands, events, permissions and lifecycle on this side.
///
/// How the two ends hold together:
/// - **events come as messages, never as calls**: the library posts each node's events to a port of this isolate
///   (through the Dart VM's own `Dart_PostCObject`), so it never calls into Dart. When the isolate ends its port
///   closes, the next post fails without harm, and the library lets go of every node made for that port. A native
///   finalizer on each node lets it go as the isolate ends besides, so a node that would never have said anything
///   more (one with no link) does not stay up either: a hot restart, a test that forgets [IrohNode.dispose], an
///   isolate that exits, a second engine;
/// - **nothing of the library runs before the first start**: making a node opens the library and looks up its
///   functions, no more. The library's own node, its threads, and on Android the app's context (handed over by
///   Kotlin, P2pCore.kt, through the platform channel) all come with the first [IrohNode.start];
/// - the app is shown what it asked for at once: a node it stopped is off, with every stream ended, when [stop]
///   returns, while the library closes its links in its own time; a start it has since called off never shows as
///   up; a node it disallowed has no stream left with it when [disallow] returns, and nothing it does not allow is
///   handed up, whatever was already on its way;
/// - **taking**: the library counts every frame it has read until it is told the frame was handed on (TAKEN), and
///   reads no more for a stream whose frames are not being taken. So a frame is said to be taken as it reaches
///   whoever listens to [P2pStream.frames], and not while they are paused or nobody listens yet: a slow listener
///   slows the other device down instead of filling this one up. What was taken of one batch of events is said once;
/// - a stream nobody is there to take ([opened] has no listener) is closed at once.

/// The library, opened once for this isolate.
class _Core {
  _Core._(DynamicLibrary lib)
    : abi = lib.lookupFunction<Uint32 Function(), int Function()>('ghost_p2p_abi', isLeaf: true),
      ready = lib.lookupFunction<Int32 Function(), int Function()>('ghost_p2p_ready', isLeaf: true),
      make = lib.lookupFunction<Uint64 Function(Int64, Pointer<Void>, Int64), int Function(int, Pointer<Void>, int)>('ghost_p2p_new'),
      command = lib.lookupFunction<Int32 Function(Uint64, Pointer<Uint8>, Size), int Function(int, Pointer<Uint8>, int)>('ghost_p2p_command', isLeaf: true),
      drop = lib.lookupFunction<Void Function(Uint64), void Function(int)>('ghost_p2p_drop'),
      finalizer = NativeFinalizer(lib.lookup<NativeFinalizerFunction>('ghost_p2p_finalize'));

  /// The library's functions (native/p2p/README.md): its interface's number; whether Android's part is in place (1);
  /// a node made for a port; a command given to a node (0 where taken); a node let go.
  final int Function() abi;
  final int Function() ready;
  final int Function(int port, Pointer<Void> post, int dartApiMajor) make;
  final int Function(int node, Pointer<Uint8> command, int len) command;
  final void Function(int node) drop;

  /// Lets a node go as the isolate ends, should it not have been let go before.
  final NativeFinalizer finalizer;

  /// Whether this is the library this file was written against; asked once, at the first thing the library is asked
  /// to do (making a node opens it and runs nothing of it). Null where it is; else why not, in words to show.
  late final String? problem = abi() == IrohNode.abi ? null : 'The direct network\'s core in this build is not the version the app was made for.';

  /// Where every node of this isolate is told what happens to it: the library posts to it, and it runs each batch in
  /// its turn like anything else here. It keeps nothing alive: an isolate that is done is done, and as it ends the
  /// port closes, which the library takes as every node of it gone.
  static final RawReceivePort port = RawReceivePort(IrohNode._heard, 'ghost_p2p')..keepIsolateAlive = false;

  /// The library as [open] found it, and whether it has looked: it looks once, found or not.
  static _Core? _opened;
  static bool _tried = false;

  /// The library, or null where this build has none. Only its functions are looked up: nothing of it runs.
  static _Core? open() {
    if (_tried) return _opened;
    _tried = true;
    for (final lib in _found()) {
      try {
        return _opened = _Core._(lib);
      } catch (_) {
        // Something by that name that is not this library (it lacks one of the functions).
      }
    }
    return null;
  }

  /// Each thing that opens at one of the places the library may be ([IrohNode.libraryPlaces]), in their order; on an
  /// iPhone, the program itself where it holds the library's functions.
  static Iterable<DynamicLibrary> _found() => coreLibraries();

  /// Android's own part, before the first node is made: only Android's code can tell the library which DNS servers
  /// the phone uses, and that takes the app's context, which Kotlin hands over (P2pCore.kt) when it is asked here,
  /// and not before. The copy it hands it to is the one opened here (the library is named, so the system loads it
  /// once): asked afterwards, this copy says it has it. Null where all is in place; else why not.
  static Future<String?>? _platform;

  Future<String?> platformReady() {
    if (!PlatformInfo.isAndroid || rust.nodeInstall(ready: ready(), attempted: false) == rust.NodeInstall.ready) return Future<String?>.value();
    return _platform ??= () async {
      const failed = 'The direct network could not be given the phone\'s network settings.';
      try {
        final installed = await const MethodChannel('ghost_messaging/p2p').invokeMethod<bool>('install').timeout(Duration(milliseconds: rust.nodeInstallWait()));
        final next = rust.nodeInstall(ready: ready(), attempted: true, installed: installed);
        if (next == rust.NodeInstall.ready) return null;
        _platform = null;
        return next == rust.NodeInstall.another ? '$failed (They went to another copy of its core.)' : failed;
      } catch (_) {
        // No channel here (an isolate of the app's own making), or Kotlin could not: a later start asks again.
        _platform = null;
        return failed;
      }
    }();
  }

  /// One buffer that commands are written into for the library to read, the same each time: the library has read
  /// it by the time it returns, and this isolate runs one command at a time.
  static Pointer<Uint8> _scratch = nullptr;
  static int _room = 0;

  /// The command buffer, with room for [len] bytes at least. One that is outgrown is wiped before it is freed: it may
  /// have held a node key.
  static Pointer<Uint8> scratch(int len) {
    if (len > _room) {
      if (_room > 0) {
        _scratch.asTypedList(_room).fillRange(0, _room, 0);
        malloc.free(_scratch);
      }
      _room = len < 4096 ? 4096 : len;
      _scratch = malloc<Uint8>(_room);
    }
    return _scratch;
  }

  /// What the command buffer holds now: a test's look that nothing of a node key is left in it.
  static Uint8List get scratchNow => _room == 0 ? Uint8List(0) : Uint8List.fromList(_scratch.asTypedList(_room));
}

/// Why a stream closed, in words to show, by the number CLOSED gives.
const _closedBecause = [
  'The stream was closed.',
  'The other device closed the stream.',
  'The link to the other device was lost.',
  'The direct network was stopped.',
  'The other device is no longer allowed.',
  'More was sent than the stream holds waiting, so it was closed.',
  'The other device sent what is no frame.',
];

/// This device's node on the direct network, by the Rust core ([P2pNode] says what each member means).
class IrohNode implements P2pNode, Finalizable {
  IrohNode._(this._core);

  /// The number of the C interface this was written against (`ABI` in native/p2p/src/ffi.rs): a library that says
  /// another is not used.
  static const abi = 2;

  /// Whether this build has the library, and it is the one this file was written against. (Asks the library its
  /// number: for the tests, not for making a node.)
  static bool get available {
    final core = _Core.open();
    return core != null && core.problem == null;
  }

  /// A node, not started; null where this build has no library. Nothing of the library runs here: it is opened and
  /// its functions looked up, and the rest waits for the first [start].
  static IrohNode? make() {
    final core = _Core.open();
    if (core == null) return null;
    return IrohNode._(core);
  }

  /// Every node of this isolate that the library has made one for and that has not been let go of, by the library's
  /// number for it.
  static final _nodes = <int, IrohNode>{};

  /// Each place the library may be, in the order to try them: by name on Android (the APK's lib folder); inside the
  /// app on a Mac (Contents/Frameworks); beside the program on Windows; in its lib folder on Linux. In a debug or
  /// profile build also where GHOST_P2P_LIB names (first of all) and, on a Mac, the checkout's own build for
  /// `flutter run` and the tests: a release app opens the copy it carries and nothing else, whatever its process's
  /// environment or the folder it was started in. (On an iPhone the library would be in the program itself.)
  @visibleForTesting
  static List<String> libraryPlaces({required bool release, required String os, required String program, required String current, String? named}) =>
      rust.nodeLibraries(release: release, os: os, program: program, current: current, named: named);

  /// The command buffer's contents now, for a test.
  @visibleForTesting
  static Uint8List get debugCommandBuffer => _Core.scratchNow;

  /// How many batches of events this isolate has been handed, and how many TAKENs it has said: a test's look that a
  /// burst of frames costs a few of each, not one of each for every frame.
  @visibleForTesting
  static int debugBatches = 0, debugTakens = 0;

  /// Set, the making of a node's library half at its first start fails with these words (as on a phone whose
  /// context could not be handed over): a test's look at what a start that cannot be made comes to.
  @visibleForTesting
  static String? debugFailMaking;

  /// Leaves this node to be let go only by its port's closing, as its isolate ends, and not by its finalizer: a
  /// test's look at what the library does when a post to a port that is gone fails.
  @visibleForTesting
  void debugLeaveToPort() => _core.finalizer.detach(this);

  final _Core _core;

  /// The library's number for this node: none until the first start has made it.
  int? _number;

  /// The first start's making of the library's node, while it is under way; and the STARTs and STOPs asked of the
  /// library meanwhile, given it in order once it is made.
  Future<void>? _making;
  final _waiting = <Uint8List>[];
  bool _gone = false;

  // What [P2pNode]'s members answer from; then each node's path as last said, the streams open by the library's
  // number for them, the opens under way by the number each was asked with, and that number's next.
  final _state = ValueNotifier<P2pState>(P2pState.off);
  final _whereabouts = ValueNotifier<Whereabouts?>(null);
  final _opened = StreamController<P2pStream>.broadcast();
  final _paths = StreamController<P2pPath>.broadcast();
  final _pathNow = <String, P2pPath>{};
  final _streams = <int, _IrohStream>{};
  final _opening = <int, _Opening>{};
  int _nextRequest = 1;
  String? _nodeId, _problem;

  rust.NodeAccess _access = (grants: const [], publicChannels: Uint8List(0));

  /// What the app last asked for: the config to be up with, or null to be off. [state] follows it at once; the
  /// library follows in its own time.
  P2pConfig? _wanted;

  /// What the library was last told to be: the config of the last START it was given, or null (it was never
  /// started, it was stopped, or it said it could not start).
  P2pConfig? _told;

  /// The STARTs and STOPs the library was given and has not answered, oldest first. It answers each in the order it
  /// was given them (a START with UP or DOWN, a STOP with OFF), so an answer is always the oldest one's.
  final _asked = Queue<_Asked>();

  /// The start the app is waiting on, for when it asks for the same again.
  Future<void>? _starting;

  /// Counts what the app asks. Whoever listens to [state] may ask for something else from inside a change of it:
  /// what they asked then stands, and the rest of the change they interrupted is left unsaid.
  int _asks = 0;

  /// While a batch of events is handled: what was taken of each stream, and the streams whose end was handled, said
  /// to the library once at the batch's end.
  List<rust.NodeCredit>? _takenNow;
  List<int>? _doneNow;

  @override
  String? get nodeId => _nodeId;

  @override
  ValueListenable<P2pState> get state => _state;

  @override
  String? get problem => _problem;

  @override
  ValueListenable<Whereabouts?> get whereabouts => _whereabouts;

  @override
  Stream<P2pStream> get opened => _opened.stream;

  @override
  Stream<P2pPath> get paths => _paths.stream;

  @override
  P2pPath? pathTo(String nodeId) => _pathNow[nodeId];

  @override
  Future<String> idOf(Uint8List secret) async => _idOf(secret);

  String _idOf(Uint8List secret) {
    final id = rust.directNodeId(secret);
    if (id == null) throw P2pError('A node key is 32 bytes; this one is ${secret.length}.');
    final problem = _core.problem;
    if (problem != null) throw P2pError(problem);
    return id;
  }

  /// A future that has failed, for whoever awaits it; not an error with nobody to hear it for whoever does not.
  Future<T> _fails<T>(String why) {
    final failed = Future<T>.error(P2pError(why));
    failed.ignore();
    return failed;
  }

  /// Gives the library a START or a STOP, and puts it in the line of those it has yet to answer. False where it
  /// would not take it: there is then nothing to wait for.
  bool _give(_Asked asked, Uint8List command, Duration patience, void Function() unanswered) {
    if (_command(command, queue: true) != 0) return false;
    _asked.add(asked);
    // The library always answers. The wait is only so that a bug there is a node that is down, not one this side
    // waits on for ever; what was asked keeps its place in the line, so an answer that comes late is still its own.
    asked.guard = Timer(patience, unanswered);
    return true;
  }

  /// Whoever waits on a start the library has not answered yet is told nothing more is coming of it: something
  /// else was asked for since.
  void _callOff() {
    for (final asked in _asked) {
      if (asked.config != null) asked.say(null);
    }
  }

  /// The library never answered [start].
  void _neverStarted(_Asked start) {
    const why = 'The direct network did not start.';
    if (rust.nodeStartLate(
      done: start.said.isCompleted,
      last: _asked.isNotEmpty && identical(_asked.last, start),
      wanted: _wanted == start.config,
      starting: _state.value == P2pState.starting,
    )) {
      _problem = why;
      _state.value = P2pState.down;
    }
    start.say(why);
  }

  /// Done when the node is up with [config]. Throws [P2pError] where it could not start: [state] is then
  /// [P2pState.down] and [problem] says why. A start that a later [stop] or [start] calls off is done without a
  /// word, and no node is left up for it. Asked for again while it is under way, it is the same start.
  @override
  Future<void> start(P2pConfig config) {
    try {
      return _start(config);
    } catch (e) {
      return _fails('The direct network could not start: $e');
    }
  }

  Future<void> _start(P2pConfig config) {
    final last = _asked.lastOrNull;
    final plan = rust.nodeStart((
      secret: config.secret,
      helpers: config.helpers,
      only: config.helpersOnly,
      problem: _core.problem,
      gone: _gone,
      wanted: _wanted == config,
      up: _state.value == P2pState.up,
      starting: _state.value == P2pState.starting,
      waiting: _starting != null,
      configured: _told != null,
      same: _told == config,
      last: last?.config == config,
    ));
    switch (plan.action) {
      case rust.NodeStartAction.gone:
        return _fails('This node was let go.');
      case rust.NodeStartAction.ready:
        return Future<void>.value();
      case rust.NodeStartAction.waiting:
        return _starting!;
      case rust.NodeStartAction.resume:
      case rust.NodeStartAction.begin:
        break;
    }
    final asks = ++_asks;
    var wrong = plan.wrong;
    _callOff();
    _Asked? mine;
    final wait = Duration(milliseconds: plan.waitMs);
    if (plan.action == rust.NodeStartAction.resume) {
      mine = last!
        ..said = Completer<String?>()
        ..guard = Timer(wait, () => _neverStarted(last));
    } else {
      if (plan.stop) _sendStop(rust.nodeStop(gone: _gone, configured: true, pending: false));
      if (wrong == null && !rust.nodeStartRoom(_asked.length)) {
        plan.command.fillRange(0, plan.command.length, 0);
        wrong = 'The direct network is not answering.';
      }
      if (wrong == null) {
        final start = _Asked(config);
        if (_give(start, plan.command, wait, () => _neverStarted(start))) {
          mine = start;
          _told = config;
        } else {
          wrong = 'The direct network did not take the start.';
        }
      }
    }
    _wanted = mine == null ? null : config;
    Future<void>? done;
    if (mine != null) {
      done = mine.said.future.then<void>((problem) {
        if (problem != null) throw P2pError(problem);
      });
      // Failed for whoever awaits it; not an error with nobody to hear it for whoever does not.
      done.ignore();
    }
    _starting = done;

    // Then what the app sees, at once: what was up is off, and this is starting (or could not).
    if (plan.showOff && !_showOff(asks)) return done ?? _fails(wrong!);
    if (done == null) {
      _problem = wrong;
      _state.value = P2pState.down;
      return _fails(wrong!);
    }
    _nodeId = plan.node;
    _problem = null;
    _state.value = P2pState.starting;
    return done;
  }

  /// Off at once, as far as the app can see: when this returns [state] is [P2pState.off], [whereabouts] is null,
  /// every stream has ended and nothing is handed up any more. Done when the library has closed everything (every
  /// link, the sockets). A start that was under way is called off: the library answers it, then the stop behind it,
  /// and no node is left up.
  @override
  Future<void> stop() {
    try {
      return _stop();
    } catch (e) {
      return _fails('The direct network could not stop: $e');
    }
  }

  Future<void> _sendStop(rust.NodeStopPlan plan) {
    final mine = _Asked(null);
    _told = null;
    if (_give(mine, plan.command, Duration(milliseconds: plan.waitMs), () => mine.say(null))) return mine.said.future.then<void>((_) {});
    return Future<void>.value();
  }

  Future<void> _stop() {
    final plan = rust.nodeStop(gone: _gone, configured: _told != null, pending: _asked.isNotEmpty && _asked.last.config == null);
    if (plan.action == rust.NodeStopAction.gone) return Future<void>.value();
    final asks = ++_asks;
    _wanted = null;
    _starting = null;
    _callOff();
    final done = switch (plan.action) {
      rust.NodeStopAction.send => _sendStop(plan),
      rust.NodeStopAction.awaiting => _asked.last.said.future.then<void>((_) {}),
      _ => Future<void>.value(),
    };
    if (_state.value != P2pState.off) _showOff(asks);
    return done;
  }

  /// Shows the app a node that is off: nowhere to be found, every stream ended, every open failed. False where a
  /// listener asked for something else meanwhile, which then stands.
  bool _showOff(int asks) {
    _problem = null;
    _whereabouts.value = null;
    if (asks != _asks) return false;
    _endEverything('The direct network was stopped.');
    _state.value = P2pState.off;
    return asks == _asks;
  }

  /// Every stream ends and every open under way fails: the node is not up to carry them.
  void _endEverything(String why) {
    for (final stream in _streams.values.toList()) {
      stream._ended(why);
    }
    _streams.clear();
    for (final opening in _opening.values.toList()) {
      opening.fail(why);
    }
    _opening.clear();
    for (final path in _pathNow.values.toList()) {
      if (!_paths.isClosed) _paths.add(P2pPath(path.nodeId, P2pPathKind.none));
    }
    _pathNow.clear();
  }

  @override
  void networkChanged() {
    if (_number != null) _command(rust.nodeNetworkChanged());
  }

  @override
  void allow(String nodeId, Set<int> channels) => _change(rust.NodeChange.allow, nodeId, channels);

  @override
  void disallow(String nodeId) => _change(rust.NodeChange.disallow, nodeId, const {});

  @override
  void openToAll(Set<int> channels) => _change(rust.NodeChange.public, '', channels);

  void _change(rust.NodeChange change, String nodeId, Set<int> channels) {
    if (_gone) return;
    final result = rust.nodeChange(
      access: _access,
      change: change,
      node: nodeId,
      channels: channels.toList(),
      lines: [for (final line in _streams.values) (id: line._id, node: line.nodeId, channel: line.channel, incoming: line.incoming)],
    );
    if (result == null) return;
    _access = result.access;
    for (final id in result.close) {
      _streams.remove(id)?._ended(_closedBecause[4]);
    }
    if (result.cancel case final node?) {
      final opens = [for (final e in _opening.entries) (request: e.key, node: e.value.nodeId)];
      for (final request in rust.nodeWithdraw(node, opens)) {
        _opening.remove(request)?.fail('This device no longer allows it.');
      }
    }
    if (_number != null) _command(result.command);
  }

  @override
  Future<P2pStream> open(String nodeId, int channel, {Whereabouts? hint, Duration? timeout}) {
    try {
      return _openStream(nodeId, channel, hint, timeout ?? Duration(milliseconds: rust.directRules().waitMs));
    } catch (e) {
      return _fails('The stream could not be opened: $e');
    }
  }

  Future<P2pStream> _openStream(String nodeId, int channel, Whereabouts? hint, Duration timeout) {
    final request = _nextRequest;
    final dial = rust.nodeDial(
      node: nodeId,
      channel: channel,
      request: request,
      timeout: timeout.inMilliseconds,
      helper: hint?.helper,
      addresses: hint?.addresses ?? const [],
      up: rust.nodeDialReady(gone: _gone, state: _state.value.name, handle: _number != null),
    );
    if (dial.wrong case final why?) return _fails(why);
    _nextRequest = dial.next;
    final opening = _Opening(nodeId, channel);
    _opening[request] = opening;
    if (_command(dial.command) != 0) {
      _opening.remove(request);
      return _fails('The direct network is not up.');
    }
    // The open ends by its timeout, whether or not the library has answered: it fails, and a stream that turns up after
    // all is closed.
    opening.late = Timer(Duration(milliseconds: dial.waitMs), () {
      if (_opening.remove(request) != null) opening.fail('It did not answer in time.');
    });
    // Failed for whoever awaits it; not an error with nobody to hear it for whoever has stopped waiting.
    return opening.done.future..ignore();
  }

  /// Stops the node and lets go of it: nothing can be asked of it again. (Not part of [P2pNode]: the app keeps its
  /// node for as long as it runs; a test lets go of the ones it made. One that is never let go of is let go as its
  /// isolate ends.)
  void dispose() {
    if (_gone) return;
    _gone = true;
    final number = _number;
    if (number != null) {
      _nodes.remove(number);
      _core.finalizer.detach(this);
      // Once this returns the library posts nothing more of this node.
      _core.drop(number);
    }
    _wipeWaiting();
    _asks++;
    _wanted = null;
    _told = null;
    _starting = null;
    for (final asked in _asked) {
      asked.say(null);
    }
    _asked.clear();
    _problem = null;
    _whereabouts.value = null;
    _endEverything('The direct network was stopped.');
    _state.value = P2pState.off;
    _opened.close();
    _paths.close();
  }

  /// Hands the library a command. Until the first start has made the library's node, a START or a STOP waits in line
  /// for it (and the first sets the making going), and who is allowed is told it once it is made; anything else
  /// cannot come before then. A START carries the node key: what held it is written over once it has been read.
  int _command(Uint8List bytes, {bool queue = false}) {
    if (_gone || bytes.isEmpty) return -1;
    final number = _number;
    if (number == null) {
      if (!queue) return 0;
      _waiting.add(bytes);
      _making ??= _make();
      return 0;
    }
    final at = _Core.scratch(bytes.length);
    final there = at.asTypedList(bytes.length);
    try {
      there.setAll(0, bytes);
      return _core.command(number, at, bytes.length);
    } finally {
      there.fillRange(0, bytes.length, 0);
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  /// The first start: the platform's part (Android's context), then the library's node, told who is allowed, then
  /// given what was asked of it meanwhile, in order. Where it cannot be made, each START waiting is answered as the
  /// library would answer one that could not start, and each STOP as one that has stopped; a later start tries again.
  Future<void> _make() async {
    // Once what asked for it is in the line of what the library is to answer (it is put there as this returns).
    await Future<void>.value();
    String? problem = _core.problem ?? debugFailMaking;
    if (problem == null) {
      try {
        problem = await _core.platformReady();
      } catch (e) {
        problem = 'The direct network could not start: $e';
      }
    }
    _making = null;
    if (_gone) return _wipeWaiting();
    if (problem == null) {
      final number = _core.make(_Core.port.sendPort.nativePort, NativeApi.postCObject.cast<Void>(), NativeApi.majorVersion);
      if (number == 0) {
        problem = 'The direct network\'s core could not make a node.';
      } else {
        _number = number;
        _nodes[number] = this;
        _core.finalizer.attach(this, Pointer<Void>.fromAddress(number), detach: this);
        for (final command in rust.nodeRestore(_access)) {
          _command(command);
        }
        final waiting = List.of(_waiting);
        _waiting.clear();
        for (final command in waiting) {
          _command(command);
        }
        return;
      }
    }
    final answers = [for (final command in _waiting) rust.nodeFailed(command, problem)];
    _wipeWaiting();
    for (final answer in answers) {
      _on(rust.nodeEvent(answer, false)!, null);
    }
  }

  /// Drops the commands that waited for the node to be made, each wiped first: a START holds the node key.
  void _wipeWaiting() {
    for (final command in _waiting) {
      command.fillRange(0, command.length, 0);
    }
    _waiting.clear();
  }

  /// SEND, written straight into what the library reads from: a frame of the most is copied once this side.
  rust.NodeSend _sendFrame(int stream, Uint8List frame) {
    final number = _number;
    if (_gone || number == null) return rust.NodeSend.closed;
    final header = rust.nodeSendHeader(stream, frame.length);
    if (header == null) return rust.NodeSend.tooLong;
    final len = header.length + frame.length;
    final at = _Core.scratch(len);
    at.asTypedList(len)
      ..setAll(0, header)
      ..setRange(header.length, len, frame);
    return rust.nodeSendResult(_core.command(number, at, len));
  }

  void _taken(rust.NodeCredit credit) {
    final now = _takenNow;
    if (now != null) return now.add(credit);
    _sayTaken([credit]);
  }

  void _sayTaken(List<rust.NodeCredit> taken) {
    for (final command in rust.nodeTaken(taken)) {
      debugTakens++;
      _command(command);
    }
  }

  void _close(int stream) => _command(rust.nodeClose(stream));

  void _done(int stream) {
    final now = _doneNow;
    if (now != null) return now.add(stream);
    _sayDone([stream]);
  }

  /// DONE: the streams whose CLOSED the app has handled; [_mostListed] to a command.
  void _sayDone(List<int> streams) {
    for (final command in rust.nodeDone(streams)) {
      _command(command);
    }
  }

  /// A batch of a node's events, as the library posted it: the node's number, then each event's bytes, with a
  /// frame's own bytes beside its event's (a list of its own, which is what a listener is handed).
  static void _heard(Object? message) {
    if (message is! List || message.length < 2) return;
    final number = message[0];
    if (number is! int) return;
    _nodes[number]?._batch(message);
  }

  /// Handles each event of a batch in order, and says once at its end what was taken and which streams are done.
  void _batch(List<Object?> message) {
    debugBatches++;
    final taken = _takenNow = <rust.NodeCredit>[];
    final done = _doneNow = <int>[];
    try {
      for (var i = 1; i < message.length && !_gone; i++) {
        final header = message[i];
        if (header is! Uint8List) continue;
        try {
          final payload = i + 1 < message.length ? message[i + 1] : null;
          final packet = rust.nodePacket(header: header, up: _state.value == P2pState.up, payload: payload is Uint8List);
          if (packet.consume) i++;
          if (packet.event case final event?) _on(event, packet.consume ? payload as Uint8List : null);
        } catch (error, stack) {
          // One event that could not be read does not stop the ones after it.
          FlutterError.reportError(
            FlutterErrorDetails(exception: error, stack: stack, library: 'the direct network', context: ErrorDescription('while reading what the core said')),
          );
        }
      }
    } finally {
      _takenNow = null;
      _doneNow = null;
      if (taken.isNotEmpty) _sayTaken(taken);
      if (done.isNotEmpty) _sayDone(done);
    }
  }

  void _on(rust.NodeEvent event, Uint8List? frame) {
    final id = event.id;
    switch (event.kind) {
      case rust.NodeEventKind.up:
      case rust.NodeEventKind.down:
      case rust.NodeEventKind.off:
        final first = _asked.firstOrNull;
        final answer = rust.nodeAnswer(kind: event.kind, pending: _asked.length, firstStart: first?.config != null, wanted: _wanted != null, same: _wanted == first?.config);
        final asked = answer.pop ? _asked.removeFirst() : null;
        if (answer.clear) _told = null;
        switch (answer.show) {
          case rust.NodeShow.none:
            break;
          case rust.NodeShow.lost:
            _problem = event.why;
            _whereabouts.value = null;
            _endEverything('The direct network is down.');
            _state.value = P2pState.down;
          case rust.NodeShow.up:
            _problem = null;
            _nodeId = event.node;
            _state.value = P2pState.up;
          case rust.NodeShow.down:
            _problem = event.why;
            _state.value = P2pState.down;
        }
        asked?.say(event.why);
      case rust.NodeEventKind.whereabouts:
        _whereabouts.value = Whereabouts(helper: event.helper, addresses: List.unmodifiable(event.addresses), at: DateTime.now().millisecondsSinceEpoch);
      case rust.NodeEventKind.path:
        final kind = P2pPathKind.values.byName(event.path.name);
        final path = P2pPath(event.node, kind, rttMs: event.rtt);
        if (!event.keepPath) {
          _pathNow.remove(event.node);
        } else {
          _pathNow[event.node] = path;
        }
        _paths.add(path);
      case rust.NodeEventKind.opened:
        final opening = _opening.remove(event.request);
        if (opening == null) {
          _close(id);
          _done(id);
          return;
        }
        final stream = _streams[id] = _IrohStream(this, id, opening.nodeId, opening.channel, incoming: false);
        opening.late?.cancel();
        opening.done.complete(stream);
      case rust.NodeEventKind.openFailed:
        _opening.remove(event.request)?.fail(event.why!);
      case rust.NodeEventKind.incoming:
        if (!rust.nodeAccept(access: _access, node: event.node, channel: event.channel, up: _state.value == P2pState.up, listening: _opened.hasListener)) {
          _close(id);
          return;
        }
        final stream = _streams[id] = _IrohStream(this, id, event.node, event.channel, incoming: true);
        _opened.add(stream);
      case rust.NodeEventKind.frame:
        final stream = _streams[id];
        if (stream == null) {
          _taken((id: id, frames: 1, bytes: frame!.length));
        } else {
          stream._frame(frame!);
        }
      case rust.NodeEventKind.sent:
        _streams[id]?._sent(event.written);
      case rust.NodeEventKind.closed:
        _streams.remove(id)?._ended(_closedBecause[event.reason]);
        _done(id);
    }
  }
}

/// A START or a STOP the library was given and has not answered.
class _Asked {
  _Asked(this.config);

  /// What a START asked to be up with; null for a STOP.
  final P2pConfig? config;

  /// How it went, for whoever asked: null where it went (or was called off), else why it did not.
  Completer<String?> said = Completer<String?>();

  /// Ends the waiting where the library never answers.
  Timer? guard;

  /// Answers whoever asked, once, and ends the wait.
  void say(String? problem) {
    guard?.cancel();
    guard = null;
    if (!said.isCompleted) said.complete(problem);
  }
}

/// An [IrohNode.open] under way.
class _Opening {
  _Opening(this.nodeId, this.channel);
  final String nodeId;
  final int channel;
  final done = Completer<P2pStream>();

  /// Ends the open at its timeout, whatever the library does.
  Timer? late;

  /// Fails the open for whoever awaits it, once.
  void fail(String why) {
    late?.cancel();
    if (!done.isCompleted) done.completeError(P2pError(why));
  }
}

/// One stream with another node, by the library's number for it: frames in as the library hands them up, frames out
/// as SENDs, each done when the library says it was written.
class _IrohStream implements P2pStream {
  _IrohStream(this._node, this._id, this.nodeId, this.channel, {required this.incoming});

  final IrohNode _node;
  final int _id;

  @override
  final String nodeId;
  @override
  final int channel;
  @override
  final bool incoming;

  /// Frames wait here until someone listens, and while whoever listens is paused: the library is told they were
  /// taken only as they go on from here, so it reads no more than a stream's worth ahead of a listener.
  late final StreamController<Uint8List> _frames = StreamController<Uint8List>(onListen: _flow, onResume: _flow, onCancel: _unheard);

  /// Frames that are in [_frames] and not yet said to be taken, and their bytes.
  rust.NodeCredit? _held;

  /// Cancelling the listener leaves the write side open. A local close
  /// waits for the native end once, including when called repeatedly.
  var _line = rust.nodeStream(rust.NodeStreamMode.open, rust.NodeStreamEvent.begin);
  String _why = 'The stream has closed.';
  Completer<void>? _closed;

  /// One for each frame queued and not yet written, oldest first; and how many the library has said it wrote.
  final _sending = Queue<Completer<void>>();
  int _written = 0;

  @override
  Stream<Uint8List> get frames => _frames.stream;

  /// Someone listens, or listens again: the frames that waited go on to them, and are said to be taken.
  void _flow() {
    final credit = _held;
    if (credit == null || _line.over) return;
    _held = null;
    _node._taken(credit);
  }

  /// The listener went away: what waited is said to be taken, so the library is not held back by a stream nobody reads.
  void _unheard() {
    _line = rust.nodeStream(_line.mode, rust.NodeStreamEvent.cancel);
    _flow();
  }

  /// A frame came: handed to whoever listens and said to be taken, or held (and not said) until someone does.
  void _frame(Uint8List frame) {
    final flow = rust.nodeFlow(id: _id, size: frame.length, held: _held, closed: _line.discard || _frames.isClosed, listening: _frames.hasListener, paused: _frames.isPaused);
    if (flow.deliver) _frames.add(frame);
    _held = flow.held;
    if (flow.taken case final credit?) _node._taken(credit);
  }

  /// The library has written [written] frames of this stream in all: the adds up to there are done.
  void _sent(int written) {
    final count = rust.nodeAcknowledge(previous: _written, written: written, waiting: _sending.length);
    for (var i = 0; i < count; i++) {
      _sending.removeFirst().complete();
      _written++;
    }
  }

  /// The stream is over, and [why]: what was not yet written fails, the frames end, and a [close] waiting is done.
  void _ended(String why) {
    _line = rust.nodeStream(_line.mode, rust.NodeStreamEvent.end);
    if (!_line.finish) return;
    if (_line.takeReason) _why = why;
    for (final waiting in _sending) {
      waiting.completeError(P2pError(_why));
    }
    _sending.clear();
    if (!_frames.isClosed) _frames.close();
    _closed?.complete();
  }

  Future<void> _no(String why) {
    // Failed for whoever awaits it; not an error with nobody to hear it for whoever does not.
    final failed = Future<void>.error(P2pError(why));
    failed.ignore();
    return failed;
  }

  /// Done when the frame has been written to the link (QUIC has it, in its turn after the ones before it), not when
  /// the other device has read it: a frame that is done can still be lost with the link, and one the other end is
  /// slow to take holds the next back. Fails where the stream has closed, or the frame is longer than a stream carries.
  @override
  Future<void> add(Uint8List frame) {
    if (!_line.send) return _no(_why);
    switch (_node._sendFrame(_id, frame)) {
      case rust.NodeSend.accepted:
        final written = Completer<void>();
        written.future.ignore();
        _sending.add(written);
        return written.future;
      case rust.NodeSend.overflow:
        _why = _closedBecause[5];
        return _no(_why);
      case rust.NodeSend.tooLong:
        return _no('A frame is ${P2pNode.maxFrame} bytes at most; this one is ${frame.length}.');
      case rust.NodeSend.closed:
        return _no(_why);
    }
  }

  /// Done when the other end has seen the end (or was given a few seconds to), after everything added before.
  @override
  Future<void> close() {
    _line = rust.nodeStream(_line.mode, rust.NodeStreamEvent.close);
    if (_line.over) return Future.value();
    if (_line.close) {
      _closed = Completer<void>();
      _node._close(_id);
      // What had come is still there for whoever listens; nothing more is.
      _frames.close();
    }
    return _closed!.future;
  }
}

/// Each thing that opens at one of the places the Rust core may be ([IrohNode.libraryPlaces]), in their order; on an
/// iPhone, the program itself where it holds the core's functions. The direct network's node and Tor
/// (lib/net/tunnel/tor_core_io.dart) each look up their own functions in what this finds; opening it runs nothing.
Iterable<DynamicLibrary> coreLibraries() sync* {
  final tries = IrohNode.libraryPlaces(
    release: kReleaseMode,
    os: PlatformInfo.operatingSystem,
    program: PlatformInfo.resolvedExecutable,
    current: Directory.current.path,
    named: PlatformInfo.environment['GHOST_P2P_LIB'],
  );
  for (final path in tries) {
    DynamicLibrary? lib;
    try {
      lib = DynamicLibrary.open(path);
    } catch (_) {}
    if (lib != null) yield lib;
  }
  if (PlatformInfo.isIOS) {
    final self = DynamicLibrary.process();
    if (self.providesSymbol('ghost_p2p_abi')) yield self;
  }
}
