/// One submission as the reviewer reads it: its package checked on this device (its SHA-256 worked out here, whether
/// it was sent canonical, every problem and warning), what it can do and what this version can do that the listed one
/// can't, the rules that
/// act on texts set apart so none hides among the phrases, Try it, the file itself and what changed since the version
/// listed and since the reviewer last asked, its listing (screenshots drawn in Dart, never by the platform's codecs),
/// who sent it, and the decision.
///
/// An approval is signed here, by this device's hub key, over the id and version the package itself says and the
/// SHA-256 worked out here: never over anything the relay said, so a relay can't have a different package approved.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';
import 'dart:convert';
import '../common/boned.dart';
import 'package:uplink_crypto/aside.dart';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../market/market_api.dart';
import '../../wallet/wallet.dart' show WalletError;
import '../../wallet/chains.dart' show shortAddress;
import '../../market/market_models.dart';
import '../../market/market_state.dart';
import '../../market/png_view.dart';
import '../../net/hub_carrier.dart' show NetSigner;
import '../../plugins/pack/pack.dart';
import '../../plugins/registry.dart' show AppStore;
import 'admin_sign_in.dart' show AdminSignIn;
import '../circles/new_circle.dart' show askCircleWords;
import '../common/common.dart';
import '../chat/skeleton.dart';
import '../dialup/bevel.dart' show isBevelChrome;
import '../plugins_page/plugin_art.dart';
import '../../app_version.dart' show appVersion;
import 'market_flows.dart' show packGrew;
import 'market_forms.dart';
import 'try_pack.dart';
import '../../l10n/words.dart';

// --- the file, written out for reading ------------------------------------------------------------------------------

/// [json] (a pack's decoded file) as the reviewer reads it: two spaces, keys sorted, the icon as `<icon: N bytes>`, and
/// inside a phrase every character outside U+0020 to U+007E as `\u{…}`, so a look-alike letter or an invisible one
/// shows for what it is.
String prettyPack(Object? json) => core.reviewPretty(utf8.encode(jsonEncode(json))) ?? '';
List<String>? lineDiff(List<String> a, List<String> b, {int most = 2000}) => core.reviewDiff(before: a, after: b, most: most);
List<String> diffShown(List<String> diff, {int context = 2}) => core.reviewShown(diff, context);

// --- what to look at closely ------------------------------------------------------------------------------------------

/// The parts of [pack] that act on texts or reach outside it, a line each with its path: every `from` a condition holds
/// for, every incoming rule and the toggle it waits for, every text a button writes or copies, its link, and every
/// phrase with no anchor. One rule that acts can't hide among two hundred phrases.
List<String> lookClosely(PluginPack pack) {
  if (pack.mcp case final module?) {
    return [
      'MCP images · ${module.endpoint} · ${module.tool}. Check ownership and the cost of generation.',
      'Images from ${module.domain} and its subdomains. Status tools · ${module.statusTools.join(', ')}',
      if (module.issuer.isNotEmpty) 'Verify the sign-in issuer ${module.issuer} and client IDs ${[module.codexClient, module.clientId].where((s) => s.isNotEmpty).join(', ')}.',
    ];
  }
  if (pack.core != null) {
    return [
      'rules.core enables ${pack.name}. Review the native implementation in the required app version. This package cannot read entries or run code.',
    ];
  }
  final out = <String>[];
  final rules = pack.rules;
  final root = pack.portable ? 'rules.messages' : 'rules';
  if (pack.tool case final tool?) {
    for (final (i, pad) in tool.pads.indexed) {
      out.add('rules.tool.pads[$i] · ${pad.label} · ${pad.stock ?? "${pad.samples} samples"}');
    }
    if (tool.music != null) out.add('rules.tool.music · Spotify queue${tool.music!.host ? " and desktop audio sharing" : ""}');
    for (final b in tool.buttons) {
      out.add('rules.tool.buttons.${b.label} · ${b.enqueue ? 'queues a track' : b.target == null ? 'copies a result' : 'updates ${b.target}'}');
    }
  }
  for (final name in rules.compute.keys) {
    out.add('rules.messages.compute.$name · reads ${rules.compute[name]!.reads.toSet().join(', ')}');
  }
  String label(String key) => marketSectionLabel(pack, key) ?? key;
  void from(PackWhen? w, String path) {
    if (w == null || w.from.isEmpty) return;
    // An entry with nothing to compare (no digit, no letter) holds for no one, and says so rather than showing blank.
    out.add('$path.from: only from ${[for (final f in w.from) f.isEmpty ? '(an entry that matches no one)' : f].join(', ')}');
  }

  for (final (i, r) in rules.tags.indexed) {
    from(r.when, '$root.tags[$i].when');
    for (final (key, phrases) in [('any', r.any), ('all', r.all), ('none', r.none)]) {
      for (final (j, p) in phrases.indexed) {
        if (p.anchorless) out.add('$root.tags[$i].$key[$j]: no anchor: "${p.source}"');
      }
    }
  }
  for (final (i, s) in rules.sections.indexed) {
    from(s.takes, '$root.sections[$i].takes');
  }
  for (final (i, a) in rules.actions.indexed) {
    from(a.when, '$root.actions[$i].when');
    if (a.verb == 'write' || a.verb == 'copy') out.add('$root.actions[$i] (${a.verb}, "${a.label}"): "${a.text ?? ''}"');
    if (a.verb == 'link') out.add('$root.actions[$i] (link, "${a.label}"): opens ${a.url ?? pack.links.firstOrNull ?? ''}');
  }
  for (final (i, r) in rules.incoming.indexed) {
    from(r.when, '$root.incoming[$i].when');
    out.add('$root.incoming[$i]: ${r.verbs.map((v) => v == 'markread' ? 'marks read' : 'silences').join(' and ')} ${label(r.section)} texts as they come, once "${r.setting}" is on');
  }
  for (final (i, l) in pack.links.indexed) {
    out.add('links[$i]: $l');
  }
  return out;
}

// --- the screen ---------------------------------------------------------------------------------------------------------

/// The review page for the submission [sid].
class ReviewItemScreen extends StatefulWidget {
  const ReviewItemScreen(this.sid, {super.key, this.api, this.ask});
  final String sid;

  /// The Marketplace: MarketState.instance.api where null, which is Uplink's own (MarketApi.live) in the app.
  final MarketApi? api;

  /// For a test: the relay's answers to the admin sign-in, in place of Me.admin.
  final Future<Map<String, dynamic>> Function(Map<String, Object?> what)? ask;

  @override
  State<ReviewItemScreen> createState() => _ReviewItemScreenState();
}

class _ReviewItemScreenState extends State<ReviewItemScreen> {
  late final MarketApi _api = widget.api ?? MarketState.instance.api;
  ReviewItem? _item;
  int _readVersion = 0;
  int _pictureVersion = 0;
  MarketError? _error;

  /// The package as sent and what this device makes of it.
  Uint8List _bytes = Uint8List(0);
  String _sha = '';
  core.ReviewAudit? _audit;
  bool _canonical = false;
  List<String> _shotShas = const [];
  PackParse? _parse;
  PluginPack? _previous;
  String? _pretty;
  List<String>? _diff, _diffAsked;
  bool _diffTooBig = false, _diffAskedTooBig = false, _diffing = false;

  /// The screenshots the package names, by their place in its `shots`, decoded in Dart: an image, or null where it
  /// can't be shown here; why one isn't the picture the package names (its bytes are another picture's); and those
  /// that couldn't be fetched at all (a dropped connection, a timeout, a busy relay), which Refresh asks for again. An
  /// approval covers the package's own list, which every user's page draws, so these are its pictures, never the ones
  /// the relay's row names (review, 2026-11-20).
  final Map<int, ui.Image?> _shots = {};
  final Set<int> _shotsAsked = {};
  final Map<int, String> _shotsWrong = {};
  final Set<int> _shotsFailed = {};

  /// Its icon, decoded in Dart as its screenshots are, and the bytes it was decoded from: its head draws its symbol
  /// until then, or where it can't be decoded here.
  ui.Image? _icon;
  Uint8List? _iconFrom;

  /// The SHA-256 of the version before, worked out here from the package the relay sent with it, where that is the
  /// hash the relay says and the package is this plugin's: the only hash "Withdraw it too" signs. Null where they
  /// don't agree, and then it can't be withdrawn from this page.
  String? _previousSha;

  final _note = TextEditingController();
  bool _revokePrevious = false;
  String? _deciding;
  ReviewDecision? _held;
  bool _heldUnreachable = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  @override
  void dispose() {
    _note.dispose();
    _clearPictures();
    super.dispose();
  }

  void _clearPictures() {
    _pictureVersion++;
    for (final image in _shots.values) {
      image?.dispose();
    }
    _shots.clear();
    _shotsAsked.clear();
    _shotsWrong.clear();
    _shotsFailed.clear();
    _icon?.dispose();
    _icon = null;
    _iconFrom = null;
  }

  PluginPack? get _pack => _parse?.pack;
  ReviewRow? get _row => _item?.submission;

  static Uint8List _decode(String b64) {
    try {
      return base64Decode(b64);
    } catch (_) {
      return Uint8List(0);
    }
  }

  static PluginPack? _parsed(String? b64) => b64 == null ? null : parsePack(_decode(b64), appVersion: appVersion, checkMinApp: false).pack;

  /// Reads the submission and checks its package here: parsed, hashed, compared with its canonical form and with the
  /// version listed before it; then the diffs, the screenshots and the icon, each in its own time.
  Future<void> _read() async {
    final version = ++_readVersion;
    final ReviewItem item;
    try {
      item = await _api.reviewItem(widget.sid);
    } on MarketError catch (e) {
      if (mounted && version == _readVersion) setState(() => _error = e);
      return;
    }
    if (!mounted || version != _readVersion) return;
    final bytes = _decode(item.package);
    final parse = parsePack(bytes, appVersion: appVersion, submission: true);
    final previous = item.previous;
    final previousBytes = previous == null ? null : _decode(previous.package);
    final previousPack = _parsed(previous?.package);
    final view = item.submission.view;
    final audit = core.reviewAudit(
      bytes: bytes, app: appVersion, previous: previousBytes, advertised: previous?.sha256,
      row: (plugin: view.plugin, version: view.version, sha256: view.sha256, developer: view.developer, shots: view.shots, status: view.status),
    );
    final revision = core.reviewRevision(
      seen: _item == null ? null : (hash: _sha, shots: _shotShas, revoke: _revokePrevious),
      hash: audit.sha256,
      previous: audit.previousSha,
      parsed: parse.pack?.shots,
      listed: view.shots,
    );
    setState(() {
      if (revision.reset) {
        // Images, review decisions and notes belong to one revision only.
        _clearPictures();
        _held = null;
        _heldUnreachable = false;
        _note.clear();
      }
      _diff = _diffAsked = null;
      _diffing = _diffTooBig = _diffAskedTooBig = false;
      _error = null;
      _item = item;
      _bytes = bytes;
      _sha = audit.sha256;
      _shotShas = revision.shots;
      _parse = parse;
      _audit = audit;
      _canonical = audit.canonical;
      _previous = previousPack;
      // Nothing of the relay's is signed as it says: the hash of the bytes it sent, where that is the hash it named and
      // the package is this plugin's. A relay broken into could otherwise have the reviewer withdraw another plugin
      // altogether with one switch (review, 2026-11-20).
      _previousSha = audit.previousSha;
      _revokePrevious = revision.revoke;
      _pretty = _prettyOf(bytes);
    });
    unawaited(_diffs(item));
    unawaited(_pictures(item, _shotShas));
    unawaited(_iconOf(parse.pack?.icon));
  }

  /// The icon [png], decoded in Dart: it is a stranger's bytes on the one device that holds the review key and the
  /// admin session, as every submission's screenshot is, so it never reaches the platform's codecs here (D.10, G.5).
  Future<void> _iconOf(Uint8List? png) async {
    if (png == null || listEquals(png, _iconFrom)) return;
    _iconFrom = png;
    ui.Image? image;
    try {
      image = await decodePngInDart(png, most: PackLimits.iconMax);
    } catch (_) {}
    if (!mounted || !identical(_iconFrom, png)) {
      image?.dispose();
      return;
    }
    setState(() => _icon = image);
  }

  /// The plugin's id as the package itself says, where it parses; else as its JSON says, for a package this app no
  /// longer reads but which was approved once.
  String? _idInPackage() => core.packId(_bytes);

  static String? _prettyOf(List<int> bytes) => core.reviewPretty(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));

  /// The file's changes since the version listed and since the reviewer asked, worked out on an isolate.
  Future<void> _diffs(ReviewItem item) async {
    final now = _pretty;
    if (now == null) return;
    final before = item.previous == null ? null : _prettyOf(_decode(item.previous!.package));
    final asked = item.asked == null ? null : _prettyOf(_decode(item.asked!.package));
    if (before == null && asked == null) return;
    setState(() => _diffing = true);
    final lines = now.split('\n');
    final a = before?.split('\n'), b = asked?.split('\n');
    try {
      final got = await _diffBoth(a, b, lines);
      if (!mounted || !identical(_item, item)) return;
      setState(() {
        _diff = got.$1;
        _diffTooBig = a != null && got.$1 == null;
        _diffAsked = got.$2;
        _diffAskedTooBig = b != null && got.$2 == null;
      });
    } catch (_) {
      // Left out: the file itself is there to read.
    } finally {
      if (mounted && identical(_item, item)) setState(() => _diffing = false);
    }
  }

  /// Both diffs on an isolate of their own. A static function, so the closure the isolate is sent holds the lines
  /// alone and never this screen's state.
  static Future<(List<String>?, List<String>?)> _diffBoth(List<String>? before, List<String>? asked, List<String> now) => runAside(() => (before == null ? null : lineDiff(before, now), asked == null ? null : lineDiff(asked, now)));

  /// The screenshots [shas] names (route 12, by their place), each held to its hash there and decoded in Dart: every one
  /// is a stranger's bytes, on the one device that holds the review key and the admin session, so none reaches the
  /// platform's codecs here.
  Future<void> _pictures(ReviewItem item, List<String> shas) async {
    final version = _pictureVersion;
    for (final (n, sha) in shas.indexed) {
      // Reuse a successful decode only within the same revision.
      if (!_shotsAsked.add(n)) continue;
      ui.Image? image;
      String? wrong;
      var failed = false;
      try {
        final bytes = await _api.submissionShot(item.submission.sid, n);
        if (sha256Hex(bytes) == sha) {
          image = await decodePngInDart(bytes);
        } else {
          wrong = 'Not the picture its file names';
        }
      } catch (_) {
        // Not fetched: nothing says the listing is wrong, only that this picture isn't seen yet. It was counted with
        // the mismatches, so a dropped connection read as a tampered listing, "Don't approve it" (review, 2026-11-20).
        failed = true;
      }
      if (!mounted || version != _pictureVersion) {
        image?.dispose();
        return;
      }
      setState(() {
        _shots[n] = image;
        if (wrong == null) {
          _shotsWrong.remove(n);
        } else {
          _shotsWrong[n] = wrong;
        }
        if (failed) {
          _shotsFailed.add(n);
        } else {
          _shotsFailed.remove(n);
        }
        if (wrong != null || failed) _shotsAsked.remove(n);
      });
    }
  }

  /// Why the store's listing of it isn't the one its package names, or null: the relay's list of screenshots or its
  /// developer isn't the package's, or a screenshot the package names came as another picture's bytes. One that
  /// couldn't be fetched at all is no sign of that, and holds Approve back on its own ([_approveWhy]). Users' pages
  /// draw the package's own (D.4), under "Reviewed by Uplink"; a relay that is wrong or broken into could show
  /// the reviewer other pictures and another "By @" (review, 2026-11-20).
  String? get _listingWrong {
    if (_pack == null) return null;
    return _audit?.mismatch == true || _shotsWrong.isNotEmpty ? "The store's listing isn't the one this package names. Don't approve it." : null;
  }

  String? get _approveWhy {
    final signer = _api.signer;
    final here = InstalledPlugins.instance;
    final audit = _audit;
    if (audit == null || _pack == null) return 'The plugin has problems.';
    final reason = core.reviewBlocked(audit, (
      identity: signer != null,
      trusted: _api.reviewer != null || (signer != null && isReviewKey(signer.publicKey, keys: here.reviewKeys, retired: here.retiredKeys)),
      wrong: _shotsWrong.isNotEmpty, failed: _shotsFailed.isNotEmpty,
      received: _shots.length, unreadable: _shots.values.any((image) => image == null),
    ));
    return switch (reason) {
      null => null,
      'identity' => 'This device has no Uplink identity of its own: review from your phone.',
      'trust' => "This build doesn't trust this device's key for reviews: its approvals wouldn't install.",
      'closed' => "It isn't waiting for a decision.",
      'listing' => _listingWrong,
      'failed' => "A screenshot couldn't be loaded. Refresh to try again.",
      'loading' => 'Its screenshots are still loading.',
      'picture' => "A screenshot can't be shown on this device, so it can't be checked: ask for changes.",
      _ => 'The plugin has problems.',
    };
  }

  /// The note as the Marketplace takes it, or null where it can't be sent, said in a toast: the relay answers a slip
  /// with "Something in that isn't right." alone (review, 2026-11-20).
  String? _noteFor(int most) {
    final note = core.marketCut(marketWords(_note.text), most);
    final problem = note.isEmpty ? null : marketWordsProblem(note, most);
    if (problem == null) return note;
    toast(context, 'The note: $problem', tone: GlacierToastTone.danger);
    return null;
  }

  Future<void> _approve() async {
    if (_approveWhy != null) return;
    final note = _noteFor(MarketMost.decisionNote);
    if (note == null) return;
    final pack = _pack!, signer = _api.signer!, item = _item!;
    if (_deciding != null) return;
    final reviewer = _api.reviewer;
    final sha = _sha;
    final previousSha = core.reviewPrevious(chosen: _revokePrevious, previous: item.previous != null, hash: _previousSha);
    setState(() => _deciding = 'signing');
    try {
      final approval = reviewer == null
          ? await signApproval(signer, plugin: pack.id, version: pack.version, sha256: sha)
          : await reviewer.approve(pack.id, pack.version, sha);
      if (!mounted || _item != item) return;
      final why = 'Replaced by ${pack.version}: update it from its page.';
      final revokes = <PackRevocation>[
        if (previousSha != null)
          reviewer == null
              ? await signRevocation(signer, plugin: pack.id, sha256: previousSha, why: why)
              : await reviewer.revoke(pack.id, previousSha, why),
      ];
      if (!mounted || _item != item) return;
      _deciding = null;
      await _decide(ReviewDecision('approve', note: note, approval: approval, revokes: revokes));
    } on WalletError catch (e) {
      if (mounted) toast(context, e.message, tone: GlacierToastTone.danger);
    } finally {
      if (mounted && _deciding == 'signing') setState(() => _deciding = null);
    }
  }

  Future<void> _ask(String decision) async {
    if (marketWords(_note.text).isEmpty) return toast(context, decision == 'changes' ? 'Say what to change in the note first.' : 'Say why in the note first.');
    final note = _noteFor(MarketMost.decisionNote);
    if (note == null) return;
    await _decide(ReviewDecision(decision, note: note));
  }

  /// Sends [d]. Refused for a sign-in (the relay restarted, or an approval wants one within the half hour) or
  /// unreachable, it is kept as it is, its note and its approval with it, and sent again after a sign-in or Try again.
  Future<void> _decide(ReviewDecision d) async {
    if (_deciding != null) return;
    setState(() {
      _deciding = d.decision;
      _heldUnreachable = false;
    });
    core.ReviewDelivery result(String? error) => core.reviewDelivery(decision: d.decision, delegated: _api.reviewer != null, error: error);
    try {
      final done = await _api.decide(widget.sid, d);
      final plan = result(null);
      _held = null;
      if (plan.refresh) unawaited(MarketState.instance.refresh(force: true));
      if (!mounted) return;
      toast(context, switch (d.decision) {
        'start' => 'Review started',
        // As the Marketplace answered: a version sent to be listed later, or of a plugin its developer took off the
        // Marketplace, stays off it once approved, whatever its list said (review, 2026-11-20).
        'approve' => done.view.listing == 'listed' ? 'Approved and listed' : 'Approved: it stays off the Marketplace until its developer lists it',
        'changes' => 'Changes asked for',
        _ => 'Rejected',
      }, tone: GlacierToastTone.success);
      if (plan.clearNote) _note.clear();
      unawaited(_read());
    } on MarketError catch (e) {
      if (!mounted) return;
      switch (result(e.code).retry) {
        case core.ReviewRecovery.signIn:
          _held = d;
          unawaited(_signInThen(d));
        case core.ReviewRecovery.manual:
          setState(() {
            _held = d;
            _heldUnreachable = true;
          });
        case null:
          toast(context, e.message, tone: GlacierToastTone.danger);
      }
    } finally {
      if (mounted) setState(() => _deciding = null);
    }
  }

  /// The admin sign-in on a page over this one, above the keyboard; signed in, [d] goes again as it was (a newly signed
  /// request, the same approval).
  Future<void> _signInThen(ReviewDecision d) => pushAdminSignIn(context, words: 'The Marketplace wants a fresh admin sign-in for that. Your note and decision are kept.', key: const ValueKey('market-review-signin-sheet'), ask: widget.ask, signedIn: () {
        if (mounted) unawaited(_decide(d));
      });

  /// Asks before something not lightly taken back: true only where [yes] was pressed and the page is still up.
  Future<bool> _confirm(String title, String words, String yes, {bool danger = false}) async {
    final t = context.tokens;
    var go = false;
    await showChoices(context, title: title, header: Padding(
      padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(2)),
      child: Text(words, style: pageText(t, t.fontSize('md'), height: 1.4, color: t.color('app-ink-2'))),
    ), choices: [
      Choice(yes, danger ? Lucide.ban : Lucide.check, () => go = true, danger: danger),
      Choice('Not now', Lucide.x, () {}),
    ]);
    return go && mounted;
  }

  Future<void> _setListed(bool listed) async {
    final row = _row;
    if (row == null) return;
    final name = row.name.ifEmpty(row.plugin);
    final note = _noteFor(MarketMost.listingNote);
    if (note == null) return;
    if (!await _confirm(listed ? 'List $name again?' : 'Unlist $name?', listed ? 'It goes back in the Marketplace for anyone to add.' : 'People who added it keep it. Nobody new can add it, and only review can list it again.', listed ? 'List again' : 'Unlist', danger: !listed)) return;
    await _act(() => _api.setListed(row.plugin, listed, note: note.isEmpty ? null : note), listed ? '$name is listed again' : '$name was unlisted');
  }

  /// Withdraws this version everywhere: asks why in one line, then [_revokeFor] confirms and signs it.
  void _revoke() {
    final row = _row;
    final signer = _api.signer;
    if (row == null || signer == null) return;
    final name = '${row.name.ifEmpty(row.plugin)} ${row.version}';
    askCircleWords(context, title: 'Why withdraw $name?', hint: 'One line, shown to everyone who has it: "It mutes texts it shouldn\'t".', then: (why) {
      // Asked over this page once the words' page has gone: it pops itself just after saying them.
      Timer.run(() {
        if (mounted) unawaited(_revokeFor(row, signer, name, core.authorText(why)));
      });
    });
  }

  /// Why this version can't be withdrawn from this page, or null: what is signed is the package shown here (its hash
  /// worked out here, its id its own), never a hash or an id the relay names alone.
  String? get _revokeWhy {
    final row = _row;
    final signer = _api.signer;
    final reason = core.reviewWithdraw(
      listed: row?.view.sha256, plugin: row?.plugin,
      identity: signer == null ? null : base64Encode(signer.publicKey),
      delegated: _api.reviewer != null, keys: InstalledPlugins.instance.reviewKeys,
      hash: _sha, package: row == null ? null : _idInPackage(),
    );
    return switch (reason) {
      null => null,
      'unread' => "It hasn't been read yet.",
      'identity' => 'This device has no Uplink identity of its own: review from your phone.',
      'trust' => "This build doesn't trust this device's key: no app would take its withdrawal.",
      _ => "This package isn't the one the store lists: it can't be withdrawn from here.",
    };
  }

  Future<void> _revokeFor(ReviewRow row, NetSigner signer, String name, String words) async {
    if (!core.reviewReason(words)) return toast(context, 'Say why in one line of up to 200 characters.', tone: GlacierToastTone.danger);
    // A refresh can replace the listing while either question is open.
    // A valid new package must never inherit consent to withdraw the old one.
    String? changed() => core.reviewSame(listed: row.view.sha256, plugin: row.plugin, hash: _sha, current: _row?.plugin)
        ? _revokeWhy
        : 'The package changed. Review it again before withdrawing it.';
    final why = changed();
    if (why != null) return toast(context, why, tone: GlacierToastTone.danger);
    if (!await _confirm('Withdraw $name?', 'It\'s switched off on every device that has it, with "$words" on its page. This can\'t be undone.', 'Withdraw this version', danger: true)) return;
    // The package as worked out here, in case it changed while the sheet was up.
    final plugin = _idInPackage(), sha = _sha;
    if (!mounted || plugin == null) return;
    final problem = changed();
    if (problem != null) return toast(context, problem, tone: GlacierToastTone.danger);
    await _act(() async {
      final reviewer = _api.reviewer;
      final r = reviewer == null ? await signRevocation(signer, plugin: plugin, sha256: sha, why: words) : await reviewer.revoke(plugin, sha, words);
      return _api.revoke(plugin, r);
    }, '$name was withdrawn');
  }

  /// Blocks the developer from submitting (with their plugins unlisted too, where chosen), or lets them submit again.
  Future<void> _block(DeveloperView dev, {required bool blocked}) async {
    final who = dev.username == null ? 'this developer' : '@${dev.username}';
    final note = _noteFor(MarketMost.listingNote);
    if (note == null) return;
    var unlist = false;
    var go = false;
    final t = context.tokens;
    await showChoices(context, title: blocked ? 'Block $who?' : 'Let $who submit again?', header: Padding(
      padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(2)),
      child: Text(blocked ? 'They can\'t submit plugins while blocked. Their plugins stay listed unless you unlist them too.' : 'They can submit plugins again. Unlisted plugins stay unlisted.', style: pageText(t, t.fontSize('md'), height: 1.4, color: t.color('app-ink-2'))),
    ), choices: [
      if (blocked) ...[
        Choice('Block $who', Lucide.ban, () => go = true, danger: true),
        Choice('Block $who, and unlist their plugins too', Lucide.eyeOff, () {
          go = true;
          unlist = true;
        }, danger: true),
      ] else
        Choice('Let $who submit again', Lucide.check, () => go = true),
      Choice('Not now', Lucide.x, () {}),
    ]);
    if (!go || !mounted) return;
    await _act(() => _api.block(dev.id, blocked: blocked, note: note.isEmpty ? null : note, unlist: unlist), blocked ? '$who is blocked' : '$who can submit again');
  }

  /// Runs an admin [call], says [done] and reads the page afresh; where the relay wants a fresh admin sign-in, signs in
  /// here and runs it again.
  Future<void> _act(Future<Object?> Function() call, String done) async {
    setState(() => _busy = true);
    try {
      await call();
      if (_api.reviewer != null) unawaited(MarketState.instance.refresh(force: true));
      if (!mounted) return;
      toast(context, done, tone: GlacierToastTone.success);
      unawaited(_read());
    } on WalletError catch (e) {
      if (mounted) toast(context, e.message, tone: GlacierToastTone.danger);
    } on MarketError catch (e) {
      if (!mounted) return;
      if (core.reviewRetry(e.code)) {
        await pushAdminSignIn(context, words: 'The Marketplace wants a fresh admin sign-in for that.', key: const ValueKey('market-review-act-signin'), ask: widget.ask, signedIn: () {
          if (mounted) unawaited(_act(call, done));
        });
      } else {
        toast(context, e.message, tone: GlacierToastTone.danger);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // --- drawing ----------------------------------------------------------------------------------------------------

  /// Its tile: its symbol on its hue, with its icon over it once decoded in Dart ([_iconOf]). Never PluginTile's own
  /// picture, which the platform's codecs decode.
  Widget _tile(Tokens t, PluginPack? pack, ReviewRow row, double size) {
    final face = pack == null ? MarketFace.of(row.view) : MarketFace(id: pack.registryId, name: pack.name, symbol: pack.symbol, hue: pack.hue);
    final icon = _icon;
    final bevel = isBevelChrome(t);
    final picture = icon == null ? null : RawImage(key: const ValueKey('market-review-icon'), image: icon, fit: BoxFit.cover, filterQuality: FilterQuality.medium);
    return SizedBox.square(
      dimension: size,
      child: Stack(fit: StackFit.expand, children: [
        PluginTile(plugin: face, size: size),
        if (picture != null)
          bevel ? Center(child: SizedBox.square(dimension: size * 0.7, child: picture)) : ClipRRect(borderRadius: BorderRadius.circular(pluginCorner(t, size * 0.28)), child: picture),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final item = _item;
    final error = _error;
    return GhostPage(
      key: ValueKey('market-review-item-${widget.sid}'),
      title: item == null ? 'Submission' : '${item.submission.name.ifEmpty(item.submission.plugin)} ${item.submission.version}',
      actions: [IconTap(icon: Lucide.refreshCw, label: 'Refresh', onPressed: () => unawaited(_read()))],
      body: item == null
          ? ListView(padding: EdgeInsets.all(t.space(4)), children: [
              if (core.reviewRetry(error?.code))
                KeyedSubtree(key: const ValueKey('market-review-signin'), child: AdminSignIn(ask: widget.ask, onDone: _read))
              else if (error?.code == 'unreachable')
                MarketUnreachable(onRetry: () => unawaited(_read()))
              else if (error != null)
                MarketBlock(words: error.message)
              else
                Boned(
                  label: 'Loading',
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    for (final (i, n) in const [3, 4, 2].indexed) ...[
                      if (i > 0) SizedBox(height: t.space(5)),
                      PaneSection(title: boneWords(12, i), children: BonedRow.many(n, icon: const AppIcon(Lucide.file, size: 18), label: 18, hint: 34)),
                    ],
                  ]),
                ),
            ])
          : SettingsPaneScope(finder: SettingsFinder(), child: _body(context, t, item)),
    );
  }

  Widget _body(BuildContext context, Tokens t, ReviewItem item) {
    final row = item.submission;
    final pack = _pack;
    final gap = SizedBox(height: t.space(5));
    final quiet = pageText(t, t.fontSize('sm'), height: 1.4, color: t.color('app-ink-2'));
    final body = pageText(t, t.fontSize('md'), height: 1.4, color: t.color('app-ink'));
    final mono = TextStyle(fontFamily: 'JetBrains Mono Variable', fontSize: t.fontSize('xs'), height: 1.45, color: t.color('app-ink-2'));
    final shaOk = _sha == row.view.sha256;
    final reviewer = _api.reviewer;
    final previous = _previous;
    // What it can do on a phone, where it does the most, wherever it is reviewed: a computer's words leave out the
    // silencing and the marking read as texts come that every phone runs (review, 2026-11-20).
    final grew = pack == null ? null : packGrew(pack, previous, here: 'phone');
    final listingWrong = _listingWrong;
    final shotShas = _shotShas;
    final closely = pack == null ? const <String>[] : lookClosely(pack);
    final closelyBefore = previous == null ? null : lookClosely(previous);
    final approveWhy = _approveWhy;
    final open = _audit?.open ?? false;
    final history = [row.view, ...item.history];
    final view = core.reviewHistoryView(
      listed: [for (final h in history) h.listing != null],
      notes: [for (final n in row.view.notes) n.by],
      previous: closelyBefore, current: closely,
    );
    final current = view.current == null ? null : history[view.current!];
    final developerNote = view.note == null ? null : row.view.notes[view.note!];
    final side = math.max(t.space(4), (MediaQuery.sizeOf(context).width - 760) / 2);
    Widget lines(List<String> ls, {TextStyle? style}) => SettingRowBox(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final l in ls) Padding(padding: EdgeInsets.only(bottom: t.space(1)), child: Text(l, style: style ?? quiet))]));
    Widget diffBox(List<String> diff) => SettingRowBox(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final l in diffShown(diff)) Text(l, style: mono.copyWith(color: l.startsWith('+ ') ? t.color('app-accent') : (l.startsWith('- ') ? t.danger : null))),
            ]),
          ),
        );
    return ListView(
      padding: EdgeInsetsDirectional.fromSTEB(side, t.space(2), side, t.space(8) + MediaQuery.paddingOf(context).bottom),
      children: [
        if (!shaOk)
          PaneSection(children: [SettingRow(key: const ValueKey('market-review-mismatch'), icon: AppIcon(Lucide.triangleAlert, size: 18, color: t.danger), label: 'This package isn\'t the one the store lists. Don\'t approve it.', labelColor: t.danger)]),
        if (!shaOk) gap,
        if (listingWrong != null) ...[
          PaneSection(children: [SettingRow(key: const ValueKey('market-review-listing-mismatch'), icon: AppIcon(Lucide.triangleAlert, size: 18, color: t.danger), label: listingWrong, labelColor: t.danger)]),
          gap,
        ],
        if (item.asked != null) ...[
          PaneSection(children: [
            SettingRow(key: const ValueKey('market-review-asked'), icon: const AppIcon(Lucide.messageSquare, size: 18), label: 'You asked: ${item.asked!.note}', hint: Text('Of ${item.asked!.version}, ${item.asked!.status == 'rejected' ? 'not accepted' : 'changes asked for'}.')),
          ]),
          gap,
        ],
        // The head: what it is, by whom, and where it stands.
        PaneSection(children: [
          SettingRow(
            key: const ValueKey('market-review-head'),
            icon: _tile(t, pack, row, t.lenOf('2.4rem')),
            label: '${pack?.name ?? row.name.ifEmpty(row.plugin)} ${pack?.version ?? row.version}',
            // By whom its file says: the "By @" every user's page draws.
            hint: Text([pack?.tagline ?? row.view.tagline, '@${pack?.developer ?? row.developer ?? '?'}', submissionStatusWords(row.view)].where((s) => s.isNotEmpty).join(' · ')),
          ),
          if (row.status == 'submitted')
            SettingRow(key: const ValueKey('market-review-start'), icon: const AppIcon(Lucide.play, size: 18), label: _deciding == 'start' ? 'Starting…' : 'Start review', hint: const Tr('Its developer sees it\'s being reviewed.'), disabled: _deciding != null, onPress: () => unawaited(_decide(const ReviewDecision.start()))),
        ]),
        gap,
        PaneSection(key: const ValueKey('market-review-what'), title: 'What it can do', description: packHere() == 'phone' ? null : const Tr('As on a phone, where it does the most.'), children: [
          if (pack == null)
            SettingRowBox(child: Tr('It doesn\'t load here, so what it can do can\'t be said: see Checks.', style: quiet))
          else ...[
            for (final r in packReaches(pack, here: 'phone')) SettingRow(icon: AppIcon(r.icon, size: 18), label: r.label, hint: r.hint == null ? null : Text(r.hint!)),
            for (final a in packAdds(pack, here: 'phone')) SettingRow(icon: const AppIcon(Lucide.plus, size: 18), label: a),
            if (previous != null && grew != null && grew.ask) ...[
              SettingRowBox(key: const ValueKey('market-review-new'), child: Text('New in this version:', style: pageText(t, t.fontSize('md'), weight: 'semibold', color: t.color('app-ink')))),
              for (final r in grew.reaches) SettingRow(icon: AppIcon(r.icon, size: 18), label: r.label, hint: r.hint == null ? null : Text(r.hint!)),
              for (final a in grew.adds) SettingRow(icon: const AppIcon(Lucide.plus, size: 18), label: a),
            ],
          ],
        ]),
        gap,
        PaneSection(
          key: const ValueKey('market-review-risky'),
          title: 'Look closely',
          description: const Tr('What acts on texts or reaches outside it, set apart from its phrases.'),
          children: [
            if (closely.isEmpty) SettingRowBox(child: Tr('Nothing: it only tags and sorts.', style: quiet)) else lines(closely, style: mono),
            if (closelyBefore != null) ...[
              SettingRowBox(child: Text('Since ${item.previous!.version}:', style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink-2')))),
              lines(view.differences.ifNone('No change among these.'), style: mono),
            ],
          ],
        ),
        gap,
        PaneSection(key: const ValueKey('market-review-checks'), title: 'Checks', children: [
          SettingRow(icon: AppIcon(shaOk ? Lucide.circleCheck : Lucide.circleX, size: 18), label: shaOk ? 'SHA-256 matches' : 'SHA-256 doesn\'t match', hint: Text(shaOk ? _sha : 'Worked out here: $_sha. The store says: ${row.view.sha256}.')),
          SettingRow(icon: AppIcon(_canonical ? Lucide.circleCheck : Lucide.circleX, size: 18), label: _canonical ? 'Sent canonical' : 'Not sent canonical'),
          if (pack != null && (pack.id != row.plugin || pack.version != row.version))
            SettingRow(icon: const AppIcon(Lucide.circleX, size: 18), label: 'Its file says ${pack.id} ${pack.version}, the submission ${row.plugin} ${row.version}'),
          if ((_parse?.issues ?? const []).isEmpty)
            SettingRow(icon: const AppIcon(Lucide.circleCheck, size: 18), label: 'No problems found')
          else
            lines(issueLines(_parse!.issues, (i) => '${i.isError ? 'error' : 'warning'} ${i.code}${i.path.isEmpty ? '' : ' at ${i.path}'}: ${i.message}'), style: mono),
        ]),
        if (pack != null) ...[
          gap,
          TryPackSection(pack, key: ValueKey('market-review-try-${widget.sid}'), keyPrefix: 'market-review-', store: AppStore(AppState.of(context))),
        ],
        gap,
        PaneSection(key: const ValueKey('market-review-manifest'), title: 'The file', children: [
          SettingRowBox(
            child: SizedBox(
              height: t.lenOf('22rem'),
              child: SingleChildScrollView(
                child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Text(_pretty ?? utf8.decode(_bytes, allowMalformed: true), style: mono)),
              ),
            ),
          ),
        ]),
        if (item.previous != null) ...[
          gap,
          PaneSection(key: const ValueKey('market-review-diff'), title: 'Changes since ${item.previous!.version}', children: [
            if (_diff != null) diffBox(_diff!) else _diffing && !_diffTooBig ? _comparing : SettingRowBox(child: Text(_diffTooBig ? 'Too different to compare here' : (_diffing ? '' : 'Couldn\'t compare them.'), style: quiet)),
          ]),
        ],
        if (item.asked != null) ...[
          gap,
          PaneSection(key: const ValueKey('market-review-diff-asked'), title: 'Changes since you asked', children: [
            if (_diffAsked != null) diffBox(_diffAsked!) else _diffing && !_diffAskedTooBig ? _comparing : SettingRowBox(child: Text(_diffAskedTooBig ? 'Too different to compare here' : (_diffing ? '' : 'Couldn\'t compare them.'), style: quiet)),
          ]),
        ],
        gap,
        PaneSection(
          key: const ValueKey('market-review-listing'),
          title: 'Its listing',
          footer: const Tr('Check the screenshots show no real person\'s texts or number.'),
          children: [
            if (shotShas.isNotEmpty)
              SettingRowBox(
                child: SizedBox(
                  height: t.lenOf('14rem'),
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: shotShas.length,
                    separatorBuilder: (context, _) => SizedBox(width: t.space(2)),
                    itemBuilder: (context, n) {
                      final height = t.lenOf('14rem');
                      final image = _shots[n];
                      if (!_shots.containsKey(n)) return SizedBox(width: height * 0.5, height: height, child: const SkeletonPicture());
                      if (image == null) {
                        return Container(key: ValueKey('market-review-shot-$n'), width: height * 0.6, height: height, alignment: Alignment.center, color: t.color('app-paper-3'), padding: EdgeInsets.all(t.space(2)), child: Text(_shotsFailed.contains(n) ? 'Couldn\'t load this picture. Refresh to try again.' : _shotsWrong[n] ?? 'Can\'t show this picture here', textAlign: TextAlign.center, style: quiet));
                      }
                      final width = height * image.width / math.max(1, image.height);
                      return SizedBox(key: ValueKey('market-review-shot-$n'), width: width, height: height, child: RawImage(image: image, fit: BoxFit.contain, filterQuality: FilterQuality.medium));
                    },
                  ),
                ),
              )
            else
              SettingRowBox(child: Tr('No screenshots.', style: quiet)),
            if ((pack?.whatsNew ?? '').isNotEmpty) SettingRow(icon: const AppIcon(Lucide.sparkles, size: 18), label: 'What\'s new', hint: Text(pack!.whatsNew!)),
            SettingRow(icon: const AppIcon(Lucide.mail, size: 18), label: 'Help link or email', hint: Text(pack?.support ?? row.view.support ?? 'None')),
            if (developerNote != null) SettingRow(icon: const AppIcon(Lucide.messageSquare, size: 18), label: 'The developer\'s notes', hint: Text(developerNote.text)),
          ],
        ),
        gap,
        PaneSection(title: 'The developer', children: [
          SettingRow(
            key: const ValueKey('market-review-developer'),
            icon: AppIcon(row.verified ? Lucide.userCheck : Lucide.userX, size: 18),
            label: ['@${item.developer.username ?? row.developer ?? '?'}', '${item.developer.plugins} ${item.developer.plugins == 1 ? 'plugin' : 'plugins'}', '${item.developer.submissions} ${item.developer.submissions == 1 ? 'submission' : 'submissions'}', if (item.developer.firstAt > 0) 'first ${marketDate(item.developer.firstAt)}'].join(' · '),
            hint: Text([row.verified ? 'Number verified' : 'Number not verified', if (item.developer.blocked) 'blocked'].join(' · ')),
          ),
          SettingRow(key: const ValueKey('market-review-block'), icon: AppIcon(item.developer.blocked ? Lucide.circleCheck : Lucide.ban, size: 18), label: item.developer.blocked ? 'Let them submit again' : 'Block this developer', labelColor: item.developer.blocked ? null : t.danger, disabled: _busy, onPress: () => unawaited(_block(item.developer, blocked: !item.developer.blocked))),
          for (final h in item.history.take(8)) SettingRow(icon: const AppIcon(Lucide.history, size: 18), label: '${h.version} · ${submissionStatusWords(h)}', hint: Text(marketDate(h.submittedAt))),
        ]),
        gap,
        PaneSection(
          title: 'The decision',
          footer: approveWhy == null || !open ? null : Text(approveWhy, key: const ValueKey('market-review-approve-why'), style: TextStyle(color: t.danger)),
          children: [
            if (_held != null && _heldUnreachable) ...[
              SettingRow(icon: const AppIcon(Lucide.globe, size: 18), label: marketUnreachableWords),
              SettingRow(key: const ValueKey('market-review-again'), icon: const AppIcon(Lucide.refreshCw, size: 18), label: 'Try again', disabled: _deciding != null, onPress: () => unawaited(_decide(_held!))),
            ],
            SettingRowBox(child: MarketTextArea(key: const ValueKey('market-review-note'), controller: _note, label: 'Note', placeholder: 'A note for the developer: what to change, or why not. Needed to ask for changes or to reject.'.t, most: 2000, minLines: 3, maxLines: 10)),
            if (item.previous != null && open && _previousSha != null)
              SettingRow(
                icon: const AppIcon(Lucide.undo2, size: 18),
                label: 'Withdraw ${item.previous!.version} too',
                hint: const Tr('Off: devices that haven\'t updated keep it. On: it\'s switched off on each of them.'),
                control: GlacierSwitch(key: const ValueKey('market-review-revoke-previous'), checked: _revokePrevious, onCheckedChange: (on) => setState(() => _revokePrevious = on), ariaLabel: 'Withdraw ${item.previous!.version} too'),
              )
            else if (item.previous != null && open)
              SettingRow(
                key: const ValueKey('market-review-revoke-previous-off'),
                icon: const AppIcon(Lucide.undo2, size: 18),
                label: 'Withdraw ${item.previous!.version} too',
                hint: const Tr('Can\'t from here: the copy of it the Marketplace sent doesn\'t check out on this device.'),
                disabled: true,
              ),
            SettingRow(
              key: const ValueKey('market-review-approve'),
              icon: const AppIcon(Lucide.circleCheck, size: 18),
              label: _deciding == 'signing' ? 'Signing…' : _deciding == 'approve' ? 'Approving…' : reviewer == null ? 'Approve and list' :
                  row.view.list == 'later' || current?.listing == 'unlisted' ? 'Sign approval' : 'Sign and publish',
              // A plugin whose current version is off the Marketplace stays off it where its developer took it off: the
              // relay keeps their choice, whatever this version's list says (C.6), and only review's own unlisting lists
              // again with an approval.
              hint: Text(reviewer != null
                  ? 'Sign ${row.version} with ${shortAddress(reviewer.address)}. ${row.view.list == 'later' ? 'The developer will publish it later.' : current?.listing == 'unlisted' ? 'The developer’s visibility choice stays in effect.' : 'This version will be public in the store.'}'
                  : row.view.list == 'later'
                  ? 'Its developer asked to list it themselves once it\'s approved.'
                  : current?.listing == 'unlisted'
                      ? 'Signed here with this device\'s key, and listed, unless its developer took it off the Marketplace.'
                      : 'Signed here with this device\'s key, and listed.'),
              disabled: approveWhy != null || _deciding != null,
              onPress: approveWhy != null ? null : () => unawaited(_approve()),
            ),
            SettingRow(key: const ValueKey('market-review-changes'), icon: const AppIcon(Lucide.pencil, size: 18), label: _deciding == 'changes' ? 'Asking…' : 'Ask for changes', disabled: !open || _deciding != null, onPress: !open ? null : () => unawaited(_ask('changes'))),
            SettingRow(key: const ValueKey('market-review-reject'), icon: AppIcon(Lucide.circleX, size: 18, color: t.danger), label: _deciding == 'reject' ? 'Rejecting…' : 'Reject', labelColor: t.danger, disabled: !(open || row.status == 'changes_requested') || _deciding != null, onPress: !(open || row.status == 'changes_requested') ? null : () => unawaited(_ask('reject'))),
          ],
        ),
        if (current != null) ...[
          gap,
          PaneSection(title: 'Its listing now', children: [
            if (current.listing == 'listed')
              SettingRow(key: const ValueKey('market-review-unlist'), icon: const AppIcon(Lucide.eyeOff, size: 18), label: 'Unlist', hint: Text('${current.version} is listed.'), disabled: _busy, onPress: () => unawaited(_setListed(false)))
            else
              SettingRow(key: const ValueKey('market-review-relist'), icon: const AppIcon(Lucide.store, size: 18), label: 'List again', hint: Text('${current.version} isn\'t listed.'), disabled: _busy, onPress: () => unawaited(_setListed(true))),
            if (row.status == 'approved' && row.view.revokedAt == null)
              SettingRow(
                key: const ValueKey('market-review-revoke'),
                icon: AppIcon(Lucide.ban, size: 18, color: t.danger),
                label: 'Withdraw this version',
                labelColor: t.danger,
                hint: Text(_revokeWhy ?? 'Switched off on every device that has it, with your reason.'),
                disabled: _busy || _revokeWhy != null,
                onPress: _revokeWhy != null ? null : _revoke,
              ),
          ]),
        ],
        if (row.view.revokedAt != null) ...[
          gap,
          PaneSection(children: [SettingRow(icon: AppIcon(Lucide.ban, size: 18, color: t.danger), label: 'Withdrawn by review: ${row.view.revokedWhy ?? ''}')]),
        ],
        SizedBox(height: t.space(2)),
        Text('Sent ${marketDate(row.view.submittedAt)}${row.view.list == 'later' ? ' · its developer lists it themselves' : ''}', style: body.copyWith(color: t.color('app-ink-3'), fontSize: t.fontSize('sm'))),
      ],
    );
  }
}

extension on List<String> {
  List<String> ifNone(String words) => isEmpty ? [words] : this;
}

/// A comparison being made: its lines, in bones.
final _comparing = SettingRowBox(
  child: Boned(
    label: 'Loading…',
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (var i = 0; i < 8; i++) Text(boneWords(36, i), maxLines: 1, style: const TextStyle(fontFamily: 'JetBrains Mono Variable', fontSize: 12, height: 1.45)),
    ]),
  ),
);
