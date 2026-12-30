part of 'me.dart';

/// Binds the account on this device to its profile. The core owns the directory and
/// profile state. A turn supplies the phone, browser or chain reply it asked for.
class _ProfileCore {
  _ProfileCore(this.me, this.engine);
  final Me me;
  final core.Core engine;
  final _listening = <StreamSubscription<Object?>>[];
  final _pending = <int, Completer<String>>{};
  final _open = <int, Future<bool> Function(String)>{};
  final choices = <String, List<core.WornChoice>>{};
  final verdicts = <String, NameOnChain>{};
  core.ProfileNow? profile;
  core.ProfilePhotos? pictures;
  core.ProfileHeld? held;
  bool chosen = false;
  late final core.CorePart _part;
  int _serial = 0, _run = 0;

  Future<void> begin(MeStore app) async {
    final names = core.profileKeys(app.choice('acct_address', ''), app.choice('me_username', ''));
    _listening.addAll([
      engine.profileNow().listen((now) {
        if (now == null) return;
        if (profile?.mode != now.mode) Net.instance.setMode(now.mode);
        profile = now;
        me._changed();
      }),
      engine.profilePhotos().listen((now) {
        pictures = now;
        me._changed();
      }),
      engine.profileHeld().listen((now) {
        held = now;
        me._changed();
      }),
      engine.handlesNow().listen((now) {
        chosen = now.chosen;
        me
          ..ways = (jsonDecode(now.ways) as Map).cast<String, String>()
          ..links = (jsonDecode(now.links) as Map).cast<String, String>()
          ..syncV2 = now.numbers
          ..ready = now.ready
          ..listed = now.listed
          ..phoneSaid = now.phoneSaid == 'phone' ? "Your phone can't reach the relay server right now." : now.phoneSaid
          .._changed();
      }),
      engine.profileTasks().listen((tasks) {
        for (final task in tasks) {
          unawaited(_runTask(task));
        }
      }),
      engine.handleRows().listen(_handles),
      for (final kind in CosmeticKind.worn)
        engine.profileChoices(kind.wire).listen((items) {
          choices[kind.wire] = items;
          me._changed();
        }),
    ]);
    final all = Completer<void>();
    engine.add(
      _part = core.CorePart(
        kept: {for (final key in names) key: app.choice(key, ''), for (final stem in _under) ...app.withPrefix(stem)},
        under: _under,
        keep: app.set,
        begin: (it) {
          _reset();
          final signer = me._hubNow?.call()?.signer;
          final opening = it.profileBegin(key: signer?.publicKey ?? Uint8List(0), device: 0, devices: 1, paired: me._standIn || (Sms.followsPhone && me._asking == null));
          unawaited(it.profileHub(me._hubNow?.call()?.link));
          if (me._woken) unawaited(it.profileWake());
          if (!all.isCompleted) all.complete(opening);
        },
      ),
    );
    await all.future;
  }

  static const _under = ['me_callsign_', 'me_at_callsign_', 'me_choice_'];

  // The core sends only new rows and slices of the previous view to reuse.
  void _handles(core.HandleRows rows) {
    if (rows.watch case final watch?) {
      me.watch = [
        for (final one in watch.front) Watched(one.network, one.handle),
        for (final span in watch.keep) ...me.watch.getRange(span.start, span.end),
      ];
    }
    if (rows.joined case final joined?) {
      Joined mark(Joined one) => Joined(one.network, one.handle, one.at, seen: true);
      Iterable<Joined> reuse(core.HandleSpan span) {
        final old = me.joined.getRange(span.start, span.end);
        return joined.markSeen ? old.map(mark) : old;
      }
      me.joined = [
        for (final one in joined.front) Joined(one.who.network, one.who.handle, DateTime.fromMillisecondsSinceEpoch(one.at), seen: one.seen),
        for (final span in joined.keep) ...reuse(span),
      ];
    }
    me._unseen = rows.unseen;
    me._changed();
  }

  void _reset() {
    _run++;
    for (final done in _pending.values) {
      done.completeError(MeError.unheard('The relay connection changed.'));
    }
    _pending.clear();
    _open.clear();
    verdicts.clear();
  }

  void end() {
    _reset();
    for (final sub in _listening) {
      unawaited(sub.cancel());
    }
    engine.remove(_part);
    unawaited(engine.profileEnd());
  }

  void _result(core.ProfileTask task) {
    final reply = _pending.remove(task.number);
    if (reply == null) return;
    final error = task.other;
    if (error == null) {
      reply.complete(task.value);
      return;
    }
    final problem = core.profileProblem(error, task.value);
    final words = problem.detail ?? switch (error) {
      'connection' => 'The relay connection changed.',
      'timeout' => 'The relay server did not answer.',
      'unreachable' => 'The relay server is unavailable.',
      'busy' => 'A request of this kind is already pending.',
      'login_timeout' => 'The sign-in took too long. Try again.',
      'not_linked' => 'Link that account first.',
      'unfit' => "That username isn't allowed. Choose another.",
      'taken' => 'That username is taken.',
      _ => 'That did not work.',
    };
    reply.completeError(MeError._(words, problem.code, problem.unheard));
  }

  Future<void> _runTask(core.ProfileTask task) async {
    final run = _run;
    bool? yes;
    String? said;
    core.ProfileReply? reply;
    try {
      switch (task.kind) {
        case 'initial':
          if (!me._firstSync.isCompleted) me._firstSync.complete();
          return;
        case 'shop':
          me._shopFrame(jsonDecode(task.value) as Map<String, dynamic>);
          return;
        case 'spent':
          me.stardustSpent.add(jsonDecode(task.value) as Map<String, dynamic>);
          return;
        case 'lists':
          await KeptLists.instance.pull();
          yes = true;
        case 'links':
          await KeptLists.instance.syncLinks();
          yes = true;
        case 'plugins':
          await PluginSync.instance.sync();
          yes = true;
        case 'telegram':
          TelegramApproval.instance?.read();
          yes = true;
        case 'curl':
          await CurlSync.instance.pull();
          yes = true;
        case 'portable':
          me.onPortableSync?.call();
          return;
        case 'choices':
          me.onSharedChoices?.call();
          return;
        case 'changed':
          me._ownChanged.add(task.value);
          return;
        case 'connect':
          me._needHub?.call(true);
          return;
        case 'number':
          if (!kIsWeb && PlatformInfo.isAndroid && !Sms.remote) await Sms.instance.setOwnNumber(task.value);
          return;
        case 'done':
          _result(task);
          return;
        case 'shared':
          yes = await me.readShared?.call() ?? true;
        case 'open':
          yes = await _open.remove(task.number)?.call(task.value) ?? false;
        case 'phone':
          final ask = me.asking ?? Sms.instance.me;
          final what = (jsonDecode(task.value) as Map).cast<String, Object?>();
          said = me._standIn && what['dir'] == 'state' ? me._standInState : jsonEncode(await ask(what));
        case 'sign':
          if (NameChain.contract == null) break;
          final signature = await me.nameSigner?.sign(base64Decode(task.value));
          if (signature != null) said = base64Encode(signature);
        case 'rpc':
          if (NameChain.contract == null) break;
          final response = await ChainRpc.straight(Uri.parse(task.value), task.other!);
          reply = (status: response.status, body: response.body);
      }
    } catch (e) {
      if (task.kind == 'phone') said = core.profilePhoneError(text: '$e', known: e is MeError, code: e is MeError ? e.code : null);
    }
    if (run == _run && task.ticket != 0) await engine.profileAnswer(ticket: task.ticket, yes: yes, said: said, reply: reply);
  }

  Future<String> request(
    String op, {
    String network = '',
    String handle = '',
    String code = '',
    Future<bool> Function(String)? open,
    List<String>? ids,
    List<String>? names,
  }) async {
    if (me._standIn && (op == 'claim' || op == 'release')) await _standInDirectory();
    return send(
      (n) => ids == null ? engine.handleRequest(number: n, op: op, network: network, handle: handle, code: code) : engine.handleBadges(number: n, ids: ids, names: names!),
      op: op,
      open: open,
    );
  }

  Future<void> _standInDirectory() async {
    await engine.changed(_part, 'me_username', me._app!.choice('me_username', ''));
    await engine.profileStandIn(key: me.nameSigner?.publicKey ?? Uint8List(0), every: me.chainLook.inMilliseconds, tries: me.chainLooks);
  }

  Future<void> checkChain() async {
    if (NameChain.contract == null) return;
    if (me._standIn) await _standInDirectory();
    await send(engine.profileChain);
  }

  Future<String> send(Future<void> Function(int) submit, {String op = '', Future<bool> Function(String)? open}) async {
    final n = ++_serial, wait = _pending[n] = Completer<String>();
    if (open != null) _open[n] = open;
    final sent = submit(n);
    unawaited(
      sent.catchError((Object problem) {
        _pending.remove(n)?.completeError(problem);
      }),
    );
    try {
      return await wait.future;
    } on MeError catch (e) {
      if (core.profileCancelled(op: op, unheard: e.unheard, code: e.code)) return '';
      rethrow;
    } finally {
      _open.remove(n);
    }
  }

  Future<Map<String, dynamic>> ask(
    String op, {
    String network = '',
    String handle = '',
    String code = '',
    Future<bool> Function(String)? open,
    List<String>? ids,
    List<String>? names,
  }) async {
    final text = await request(op, network: network, handle: handle, code: code, open: open, ids: ids, names: names);
    return text.isEmpty ? {} : jsonDecode(text) as Map<String, dynamic>;
  }

  Future<({String id, String key})?> whois(String name) async {
    final text = await request('whois', handle: name);
    final verdict = await engine.profileVerdict(name).first;
    if (verdict != null) {
      final holder = verdict.holder;
      verdicts[name] = (
        stands: core.NameStands.values.byName(verdict.verdict),
        holder: holder == null ? null : (id: holder.id, key: base64Decode(holder.key), since: verdict.since),
      );
    }
    if (text.isEmpty) return null;
    final got = jsonDecode(text) as Map;
    return (id: got['id'] as String, key: got['key'] as String);
  }
}
