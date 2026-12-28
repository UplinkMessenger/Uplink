import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart';

import '../l10n/words.dart';
import '../plugins/workspace_access.dart';
import 'discord_voice.dart';
import 'helped_account.dart';
import 'inbox_network.dart';
import 'linked_account.dart';
import 'sign_in_page.dart';
import 'synced_sign_in.dart';
import 'workspaces.dart';

export 'helped_account.dart' show HelperLink;

part 'recap_history.dart';

/// One of the services reached by an account helper (native/bridges/ACCOUNT_HELPERS.md): what it is called, which helper
/// runs it, and how the person signs in (the cookies of a browser signed in to it).
@immutable
class HelperService {
  const HelperService({
    required this.network,
    required this.name,
    required this.library,
    required this.cookieSite,
    required this.copyFrom,
    this.also = '',
    this.androidApp,
    this.page,
  });

  // LinkedIn is kept only for removing what older builds left on this device.
  final LinkedService? network;
  static final _offers = <LinkedService?, HelperOffer>{};
  HelperOffer get _plan => _offers.putIfAbsent(network, () => linkedHelperOffer(network));
  LinkedOffer get _offer => _plan.offer;

  /// Signs in with a code its phone app scans, as its own login page does (native/bridges/discord/PROTOCOL.md): Discord's.
  /// The helper makes the session for itself, so it stays on this device ([AccountHelper.heldSignIn]). A browser's sign-in
  /// is still taken, as another way.
  bool get byCode => _offer.byCode;

  /// The service's own app on Android, which opens the code's link straight to its approval: how a phone signs in with a
  /// code, having no second screen to scan it from.
  final String? androidApp;

  /// Its own sign-in page, shown in the app where the app can ([SignInPage.here]): Messenger's, Instagram's, X's and
  /// Slack's. A browser's sign-in is still taken, as another way.
  final SignInPage? page;

  /// What its workspaces offer beyond their channels (lib/inbox/workspaces.dart): Slack's everything; Discord's servers
  /// their channels alone for now (native/bridges/discord/PROTOCOL.md, Servers).
  List<WorkspaceFeature> get workspaceFeatures => [
    for (final name in _offer.features) WorkspaceFeature.values.byName(name),
  ];

  /// Its helper can show the person online in the service while they are online in Uplink ([onlineInUplink];
  /// native/bridges/slack `active`): Slack's.
  bool get sharesPresence => _offer.presence;

  /// Its helper keeps several workspaces at once, and says each chat's (native/bridges/slack/PROTOCOL.md, Workspaces): Slack's.
  /// Each is a face on the navigation rail, opened as a circle is (lib/inbox/workspaces.dart).
  bool get workspaces => _offer.workspaces;

  /// The service keeps threads, and its helper says a reply in one as a message that quotes the thread's first message
  /// and nothing else as a quote (Slack's: native/bridges/slack/README.md, Threads). So here a message's quote is the thread
  /// it is in ([InboxMessage.thread]), and a reply that quotes a message goes into that message's thread.
  bool get threads => _offer.threads;

  /// Slack and Discord can search local rosters as the user types. Other
  /// directories are searched only in response to an explicit request.
  bool get people => _offer.workspaces;

  /// Its sign-in asks for a passcode beside the cookies: X's, which opens the keys of its encrypted chats (X Chat;
  /// native/bridges/twitter/README.md). Never kept: the helper keeps the keys it opens.
  bool get passcode => _offer.passcode;

  /// The network's id in the app ("messenger"), and its name as people know it.
  String get id => _offer.id;
  final String name;

  /// The helper's name: `<helper>-sidecar` beside the app on a computer, `lib<helper>sidecar.so` on the phone.
  String get helper => id;

  /// The open-source library the helper is built on, for the warning.
  final String library;

  /// Where the person signs in, in a private window, and the site whose cookies are copied.
  String get signInUrl => _offer.url;
  final String cookieSite;

  /// The cookies the helper cannot do without, and those it takes too where they are there.
  List<String> get needed => _offer.needed;
  List<String> get optional => _offer.optional;
  Set<String>? get taken => _plan.taken?.toSet();

  /// Which of the needed ones [cookies] hasn't got.
  List<String> missing(Map<String, String> cookies) => linkedMissing(network, cookies.keys.toList());

  /// Which request to copy in the browser's developer tools, in words.
  final String copyFrom;

  /// Something more this service's sign-in does that the person should know first, added to the warning.
  final String also;

  /// What the person is told before signing in, and in its Settings. None of these services allows other apps. [codeWarning]
  /// is the same for a sign-in with a code ([byCode]), whose session is no browser's, and [pageWarning] for one on the
  /// service's own page in the app ([page]).
  String get warning => _warns('the session of a browser signed in to your account');
  String get codeWarning => _warns('a session of its own that you approve on your phone');
  String get pageWarning => _warns('the sign-in you make on $name\'s own page');
  String _warns(String session) =>
      '$name doesn\'t support or allow other apps. Uplink signs in as you, with $session, through the open-source $library library, and behaves as the website does. $name may ask you to confirm it\'s you, sign that session out, or restrict accounts it finds using unofficial apps.${also.isEmpty ? '' : ' $also'}';
}

/// Facebook Messenger, Instagram and LinkedIn.
const messengerService = HelperService(
  network: LinkedService.messenger,
  name: 'Messenger',
  library: 'mautrix-meta',
  cookieSite: 'messenger.com or facebook.com',
  page: messengerPage,
  copyFrom: 'any request to www.messenger.com (or www.facebook.com)',
  also: 'To read end-to-end encrypted chats Uplink is added to your account as another device, which Messenger lists among your devices; encrypted messages from before you sign in stay in Messenger.',
);
const instagramService = HelperService(
  network: LinkedService.instagram,
  name: 'Instagram',
  library: 'mautrix-meta',
  cookieSite: 'instagram.com',
  page: instagramPage,
  copyFrom: 'any request to www.instagram.com',
);
const linkedInService = HelperService(
  network: null,
  name: 'LinkedIn',
  library: 'mautrix-linkedin',
  cookieSite: 'linkedin.com',
  copyFrom: 'any request to www.linkedin.com/voyager',
);

/// Discord, X and Slack: helpers on mautrix-discord's
/// discordgo, mautrix-twitter's twittermeow and mautrix-slack's Slack client (native/bridges/discord, native/bridges/twitter,
/// native/bridges/slack). Discord's and Slack's sign-in is a token, not only cookies: it rides in the cookies as `token`, read
/// from a pasted request by [tokenIn] (Discord's authorization header, Slack's xoxc- token) or synced by the extension.
const discordService = HelperService(
  network: LinkedService.discord,
  name: 'Discord',
  library: 'mautrix-discord (discordgo)',
  cookieSite: 'discord.com',
  copyFrom: 'any request to discord.com/api (the one with an authorization header)',
  also: 'Discord\'s terms forbid automating a user account, and Discord can disable an account it finds doing so.',
  androidApp: 'com.discord',
);
const xService = HelperService(
  network: LinkedService.twitter,
  name: 'X',
  library: 'mautrix-twitter',
  cookieSite: 'x.com',
  page: xPage,
  copyFrom: 'any request to x.com/i/api',
  also: 'X\'s messages are end-to-end encrypted (X Chat): Uplink asks for your 4-digit X Chat passcode once, to open their keys. X locks X Chat after a few wrong passcodes.',
);
const slackService = HelperService(
  network: LinkedService.slack,
  name: 'Slack',
  library: 'mautrix-slack',
  cookieSite: 'slack.com',
  page: slackPage,
  copyFrom: 'any request to your workspace\'s slack.com/api (one with a token in it)',
  also: 'Each workspace is signed in with its own token, and its admins may sign the session out.',
);

/// A sign-in with a code, as it stands ([AccountHelper.codeSignIn]): what its screen shows (lib/ui/inbox/inbox_signin_code.dart).
class CodeSignIn {
  const CodeSignIn({this.qr, this.who, this.approved = false, this.check, this.error, this.again = true});

  /// What to draw as the code, until it is scanned; null while the service is asked for one.
  final String? qr;

  /// Scanned, by a phone signed in to this account: its username ('' where the service did not say).
  final String? who;

  /// Approved on the phone.
  final bool approved;

  /// The page of the service's check that a person is there, to be opened in the person's browser.
  final String? check;

  /// Why it came to nothing; [again] is whether another code should be offered at once.
  final String? error;
  final bool again;
}

/// A network reached by an account helper: Messenger, Instagram, X, Slack or Discord, told apart by [service]. The helper
/// (native/bridges) speaks native/bridges/ACCOUNT_HELPERS.md.
///
/// Signing in is the cookies of a browser signed in to the account, pasted as a copied request ([signIn]), after the
/// warning ([HelperService.warning]) is agreed to.
class AccountHelper extends HelpedAccount implements InboxWorkspaces, WorkspaceSwitch, DiscordVoiceLink {
  AccountHelper(this.service, {super.soon, super.link, super.folder});

  final HelperService service;

  @override
  late final String id = service.id;
  @override
  String get name => service.name;
  @override
  late final String helperName = service.helper;
  @override
  LinkedService? get there => service.network;

  @override
  InboxStep get step => _controls(.inspect).credentials ? InboxStep.credentials : InboxStep.none;

  // --- the account in the core --------------------------------------------------------------------------------------

  @override
  Future<String?> beginIn(Core core) {
    _update(.begin);
    final begun = core.linkedBegin(
      network: there!,
      oldForm: '$dir/chats.json',
      off: _scope.off,
      hidden: _scope.hidden,
      leaving: signOutWaits,
    );
    if (service.sharesPresence) LinkedAccount.tell(core.linkedIsHere(there!, onlineInUplink.value));
    return begun;
  }

  @override
  void begun(String? chosen) => sources.restore(chosen == null ? null : jsonDecode(chosen), id);

  /// Tells the helper whether the person is online in Uplink ([HelperService.sharesPresence]).
  void _sayOnline() {
    if (isUp) LinkedAccount.tell(core.linkedIsHere(there!, onlineInUplink.value));
  }

  /// Deletes what a service no longer offered kept on this device: its helper's session and the chats kept here.
  static Future<void> forget(HelperService s, {String? folder}) async {
    try {
      final dir = Directory(folder ?? LinkedAccount.dirOf(s.id));
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  @override
  void listen(HelperLink link) {
    if (service.sharesPresence) {
      onlineInUplink.removeListener(_sayOnline);
      onlineInUplink.addListener(_sayOnline);
    }
    super.listen(link);
  }

  /// Not while a Discord voice channel is being heard, whose call would end with it, nor while a server is being cloned.
  @override
  bool get isTalking => linkedTalking(_voice.hasListener, _cloned == null ? null : DateTime.now().difference(_cloned!).inMilliseconds);

  /// When the Discord cloner last asked for something: it asks for a great deal, one thing after another.
  DateTime? _cloned;

  @override
  Future<void> releaseRuntime() {
    onlineInUplink.removeListener(_sayOnline);
    return super.releaseRuntime();
  }

  @override
  bool ended(HelperLink link) {
    if (!super.ended(link)) return false;
    _update(.end);
    sources.gap();
    return true;
  }

  /// The sign-in this device holds now, whole, as a synced entry carries it: read back from the helper's own session.json,
  /// so a sign-in made before sign-ins were shared, or whose sharing failed, still reaches the account's other devices
  /// (CurlSync.pull). Null where it is not signed in, or what the helper keeps lacks a cookie the service needs, or was made
  /// here with a code: another device signs in with a code of its own.
  Future<SyncedSignIn?> heldSignIn() async {
    if (!_controls(.inspect).session) return null;
    try {
      // A helper of several workspaces keeps a list of sign-ins, one each (Slack's sessions.json).
      final name = linkedHelperFiles(await File('$dir/sessions.json').exists());
      final it = File('$dir/$name');
      if (!await it.exists()) return null;
      final said = helperSignIn(network: there!, file: await it.readAsBytes(), name: name, key: sealKey);
      return said == null ? null : SyncedSignIn.read(jsonDecode(said));
    } catch (_) {
      return null;
    }
  }

  // --- signing in ---------------------------------------------------------------------------------------------------

  /// The cookies in what was pasted that this service's helper takes: the needed and the optional ones, or every
  /// cookie where the service names no optional ones (LinkedIn's helper is given the whole site's).
  Map<String, String> cookiesOf(String pasted) => {for (final c in linkedCookies(there, pasted)) c.name: c.value};

  /// Told of a sign-in the person made on this device (not one that came synced), so every device on the Uplink account is
  /// signed in too (CurlSync.share, which reads the rest of it by [heldSignIn]). Null in a test.
  static void Function(String serviceId, Map<String, String> cookies)? onShare;

  /// Signs in with the cookies in [pasted] (a copied request, a Cookie header, or the pairs; and [passcode], where the
  /// service asks for one): only after the person has agreed to the warning (lib/ui/inbox/inbox_signin_helper.dart). False,
  /// with [error] saying why, where it did not. [share] false: a sign-in that came synced from another device, not
  /// told on to [onShare] again.
  Future<bool> signIn(String pasted, {String? passcode, bool share = true}) => _signInWith(cookiesOf(pasted), passcode: passcode, share: share);

  /// Signs in with one made on another of the account's devices ([one]), as the browser it was made in; not its
  /// [SyncedSignIn.others]. Not told on to [onShare]: it came from there.
  Future<bool> signInSynced(SyncedSignIn one, {String? passcode}) => _signInWith(
        cookiesOf(jsonEncode(one.cookies)),
        passcode: passcode,
        share: false,
        agent: one.agent,
        site: one.site,
      );

  /// Signs in with what the service's own page ended with ([HelperService.page]). The helper then goes by the name of the
  /// browser the page was in. More than one workspace may have been signed in to on it, each with a token of its own: each
  /// is signed in here, and one that isn't taken doesn't stop the others.
  Future<bool> signInFromPage(PageSignIn got, {String? passcode}) async {
    final agent = got.agent, site = service.page?.from ?? '';
    final attempts = linkedHelperAttempts(
      network: there, values: got.values.values.toList(), passcode: passcode,
      cookies: [for (final entry in got.cookies.entries) (name: entry.key, value: entry.value)],
    );
    final results = <HelperPageResult>[];
    for (final attempt in attempts) {
      final cookies = {for (final cookie in attempt.cookies) cookie.name: cookie.value};
      final success = await _signInWith(cookies, passcode: attempt.passcode, agent: agent, site: site);
      results.add((success: success, issue: error));
    }
    final result = linkedHelperResults(results);
    if (result.issue case final issue?) {
      error = issue;
      notifyListeners();
    }
    return result.success;
  }

  /// The cookies are with the service, being checked.
  bool get signingIn => _isSigningIn;
  bool _isSigningIn = false;

  Future<bool> _signInWith(Map<String, String> cookies, {String? passcode, bool share = true, String agent = '', String site = ''}) async {
    if (helper == null) return false;
    final login = linkedLogin(network: there, names: cookies.keys.toList(), code: passcode ?? '', ready: state == InboxState.ready);
    error = switch (login.issue) {
      .passcode => 'Enter your 4-digit ${service.name} Chat passcode, the one ${service.name} asks for on its messages page.',
      .empty => 'No ${service.name} cookies in that. Copy ${service.copyFrom} as cURL, and paste all of it.',
      .missing => 'That is missing ${login.missing.join(', ')}. Make sure you\'re signed in, then copy ${service.copyFrom} again.',
      null => null,
    };
    if (error != null) {
      notifyListeners();
      return false;
    }
    _isSigningIn = true;
    // Another workspace is added beside those signed in (lib/inbox/workspaces.dart): they stay so meanwhile, and after a
    // failure.
    if (!login.keepOpen) state = InboxState.signingIn;
    notifyListeners();
    final given = [for (final MapEntry(:key, :value) in cookies.entries) (name: key, value: value)];
    final isBegun = await core.linkedSignIn(network: there!, cookies: given, passcode: login.code, agent: agent, site: site).catchError((_) => false);
    final isIn = isBegun && await untilSignedIn();
    _isSigningIn = false;
    final result = _controls(.login, success: isIn, share: share);
    state = InboxState.values.byName(result.state);
    if (result.missing) error = notThere;
    notifyListeners();
    if (result.share) onShare?.call(id, cookies);
    return isIn;
  }

  /// The sign-in with a code under way, or what became of it; null where none was begun ([beginCode]).
  CodeSignIn? get codeSignIn => _code;
  CodeSignIn? _code;

  /// Asks the helper for a code to sign in with ([codeSignIn]), in place of one under way: only after the person has agreed
  /// to the warning. What comes of it is told as it goes, and ends in [state] `ready` or [CodeSignIn.error].
  Future<void> beginCode() async {
    final result = _controls(.begin);
    _showCode(result);
    if (result.code != .start) return;
    await core.linkedSignInByCode(there!).catchError((_) {});
    _showCode(_controls(.update));
  }

  /// Leaving the screen does not cancel an approval that has already arrived.
  void endCode() => _showCode(_controls(.end));

  String get _codeStopped => 'The part of Uplink that signs in to {name} stopped. Try again.'.tf({'name': service.name});

  HelperResult _controls(HelperIntent intent, {InboxState? was, LinkedNews? previous, bool share = false, bool success = false}) => linkedHelperSession((
    intent: intent, state: state.name, was: was?.name, available: helper != null, disposed: isDisposed,
    hasCode: _code != null, failed: _code?.error != null, hasError: error != null,
    news: news != null, signing: news?.signing, previousSigning: previous?.signing != null,
    why: news?.why, own: news?.own == true, waits: _waitsForPasscode, share: share, success: success,
  ));

  void _showCode(HelperResult result) {
    switch (result.code) {
      case .keep:
        return;
      case .start:
        error = null;
        _code = const CodeSignIn();
        state = InboxState.values.byName(result.state);
      case .leave:
        _code = null;
        state = InboxState.values.byName(result.state);
        if (isUp) LinkedAccount.tell(core.linkedLeaveSigning(there!));
      case .clear:
        _code = null;
        return;
      case .show:
        _code = CodeSignIn(qr: result.link, who: result.who, approved: result.agreed, check: result.check);
        return;
      case .unavailable:
        _code = CodeSignIn(error: error!);
      case .stopped:
      case .refused:
        _code = CodeSignIn(error: result.code == .stopped ? _codeStopped : wordsOf(news?.why, news?.trouble), again: result.retry);
        error = null;
    }
    notifyListeners();
  }

  /// Signed in to on another of the account's devices, and only the passcode is missing here (X's, which is never kept, so
  /// it isn't handed on: CurlSync).
  bool get waitsForPasscode => _controls(.inspect).waits;
  bool _waitsForPasscode = false;
  set waitsForPasscode(bool waits) {
    if (_waitsForPasscode == waits) return;
    _waitsForPasscode = waits;
    notifyListeners();
  }

  /// Whether the session here is one of this device's own, made with a code: no browser's, and shared with no device.
  bool get ownSession => _controls(.inspect).own;

  /// Told of a service signed out of here, so that the account stops keeping its sign-in (CurlSync.unshare; Matt,
  /// 2026-12-11: signing out removes it from the relay's copy). Null in a test.
  static void Function(String serviceId)? onUnshare;

  /// [shared] false: this device is signed out of the Uplink account, not the person out of the service, so what the
  /// account keeps for its other devices stays.
  @override
  Future<void> signOut({bool shared = true}) {
    // The sign-in the account keeps is another one, where this device has its own or was only making one.
    if (_controls(.forget, share: shared).unshare) onUnshare?.call(id);
    _code = null;
    return super.signOut();
  }

  @override
  Future<void> letGo() {
    if (_update(.signOut).purge) sources.purge();
    _voiceChanged.clear();
    _voiceList.clear();
    return super.letGo();
  }

  // --- what the helper says -------------------------------------------------------------------------------------------

  @override
  void heard(String line) {
    if (!linkedHelperObserves(workspaces: service.workspaces, empty: sources.isEmpty, leaving: signOutWaits, active: isUp)) return super.heard(line);
    unawaited(passOn());
    final session = _session;
    LinkedAccount.tell(core.linkedFollowed(there!, line).then((changes) {
      if (!_current(session: session)) return;
      for (final c in changes) {
        if (c.purge) {
          sources.purge(chat: c.chat);
        } else {
          sources.observe(c.chat, c.message, account: c.account, team: c.team, allowed: c.allowed,
              change: SelectedChange.values.byName(c.change), revision: jsonDecode(c.revision));
        }
      }
    }));
  }

  /// What the helper said of a call, or of a server that is copied.
  @override
  void said(String ev, String line) {
    final m = (jsonDecode(line) as Map).cast<String, Object?>();
    final notice = linkedHelperEvent(ev, m['team']?.toString());
    if (notice.cloned) return _cloneHeard.add(m);
    if (notice.changed case final team?) _voiceRefresh(team, .change);
    if (!_voice.isClosed) _voice.add(m);
  }

  @override
  void stood(InboxState was, LinkedNews? had) {
    super.stood(was, had);
    final result = _controls(.refresh, was: was, previous: had);
    if (result.clearWait) _waitsForPasscode = false;
    _showCode(result);
    if (result.removed) {
      if (_update(.remove).purge) sources.purge();
      _endings.add(this);
    }
  }

  @override
  String? wordsOf(LinkedTrouble? why, String? words) => why == LinkedTrouble.removed
      ? words ?? '$name signed this session out. Sign in again to carry on.'
      : super.wordsOf(why, words);

  /// Each network whose service ended its session by itself, as it happens: said by the app's shell.
  static Stream<AccountHelper> get endings => _endings.stream;
  static final _endings = StreamController<AccountHelper>.broadcast();

  // --- messages the person saved or follows (lib/plugins/workspace_access.dart) ---------------------------------------

  late final WorkspaceVault sources = WorkspaceVault(() {
    if (isDisposed) return;
    if (isUp) LinkedAccount.tell(core.linkedKeepChosen(there!, sources.isEmpty ? null : jsonEncode(sources.encode())));
    notifyListeners();
  });

  // --- what the core shows --------------------------------------------------------------------------------------------

  /// Whether the core has just begun with the account.
  HelperRevision? _revision;

  HelperUpdate _update(HelperChange change, [LinkedNews? feed]) {
    final update = linkedHelperUpdate(
      previous: _revision, change: change, whole: feed?.whole == true, count: feed?.refresh.access.changes ?? 0, presence: feed?.presence.isNotEmpty == true,
    );
    _revision = update.revision;
    return update;
  }

  final _joined = <String, WorkspaceChannel>{};
  var _workspaces = <String, InboxWorkspace>{};
  var _listed = <String, Map<String, WorkspaceChannel>>{};
  var _presence = <String, String>{};

  /// The workspaces and the threads that the account lost while the app ran.
  var _lost = <String>{};

  /// Goes up each time the account may no longer see what it did: with a sign-out, a workspace or a thread that is lost, a
  /// helper that ended. A draft or an answer from before it is not gone by.
  int get accessEpoch => _revision?.access ?? 0;

  /// Goes up with each sign-out: what was asked before it is not taken.
  int get _session => _revision?.session ?? 0;

  @override
  void take(LinkedNews it) {
    final access = it.refresh.access;
    final update = _update(.feed, it);
    if (it.whole) {
      _joined.clear();
      _workspaces = {};
    }
    if (it.workspaces case final all?) _workspaces = {for (final team in all) team.id: _workspaceOf(team)};
    if (it.lost case final all?) _lost = all.toSet();
    if (it.listings case final all?) _listed = {for (final one in all) one.workspace: {for (final c in one.channels) c.chat: _channelOf(c)}};
    if (update.presence) _presence = {for (final one in it.presence) one.who: one.word};
    for (final LinkedRow(chat: LinkedChat(id: chat), :channel) in it.rows) {
      if (!it.whole && rows[chat]?.channel == channel) continue;
      channel == null ? _joined.remove(chat) : _joined[chat] = _channelOf(channel);
    }
    it.gone.forEach(_joined.remove);
    super.take(it);
    // Observers of the sources must see the new list.
    if (update.purge) sources.purge();
    for (final team in access.teams) {
      sources.purge(team: team);
    }
    for (final team in access.gaps) {
      sources.gap(team);
    }
    for (final chat in access.chats) {
      sources.purge(chat: chat);
    }
    if (it.whole) sources.chats.forEach(messagesOf);
    if (it.presence.isNotEmpty) memberPresenceChanges.changed();
  }

  // --- the chats and their messages, as the screens have them ---------------------------------------------------------

  /// The workspace a chat is of, by its id where it is no chat of the account's yet.
  String? _teamOf(String chat) => rows[chat]?.workspace ?? (there == null ? null : linkedWorkspaceOf(there!, chat));

  @override
  bool isOff(String chat) => _scope.off.contains(_teamOf(chat));

  InboxMessage? latestEvent(String chat) => switch (rows[chat]?.news) { null => null, final m => messageOf(chat, m) };

  /// The page of a message at the service, to be opened in a browser.
  String? originalUrl(String chat, String message) {
    return linkedHelperPage(page: rows[chat]?.page, id: message, ready: state == .ready, deleted: messageDeleted(chat, message));
  }

  /// The account's id in this workspace or direct conversation.
  String? selfFor(String chat) => linkedHelperSelf(network: there, member: workspaceOf(chat)?.me, me: news?.me);

  bool _current({int? session, int? epoch, bool ready = true, bool allowed = true}) => linkedHelperCurrent((
    disposed: isDisposed, session: _session == (session ?? _session), ready: ready, access: accessEpoch == (epoch ?? accessEpoch), allowed: allowed,
  ));

  @override
  Future<List<String>> Function()? reactorsOf(String chat, LinkedMessage m, LinkedReaction r) =>
      service.workspaces ? () => _reactors(chat, m.id, r.key, r.who) : null;

  Future<List<String>> _reactors(String chat, String message, String key, List<String> users) async {
    final session = _session;
    final end = await does((core, network, number) =>
        core.linkedReactors(network: network, number: number, chat: chat, message: message, key: key, users: users));
    if (!_current(session: session, allowed: !isOff(chat))) return const [];
    final me = selfFor(chat);
    return [for (final p in end.people) p.id == me ? 'You'.t : p.name];
  }

  void requestChatFace(String chat) {
    if (rows[chat]?.who case final who?) requestFace(who, chat: chat);
  }

  /// Someone is on screen whose picture isn't here.
  void requestFace(String who, {String? chat, String? workspace}) {
    if (!isUp) return;
    LinkedAccount.tell(core.linkedWantFaces(network: there!, who: [who], workspace: workspace ?? (chat == null ? null : _teamOf(chat))));
  }

  // --- people to start a chat with (GMFB-61) ----------------------------------------------------------------------

  RosterBook get _book => (
    network: there!, me: myServiceId, hidden: hiddenFromDirectory.toList(),
    teams: [for (final w in _workspaces.values) (id: w.id, me: w.me)],
    chats: [
      for (final LinkedRow(chat: LinkedChat(:id), :who, :workspace) in rows.values)
        if (who != null) (team: workspace, who: who, chat: id),
    ],
  );

  @override
  List<InboxContact> get directory {
    if (!linkedQueryAllowed(state, there != null)) return const [];
    return linkedHelperContacts([
      for (final r in rosterDirects(_book))
        if (r.chat != null ? chatById(r.chat!) : null case final c?)
          (id: r.who, team: r.team, title: c.title, avatar: c.avatar, name: nameOf(r.who), picture: faceOf(r.who), handle: people[r.who]?.handle),
    ]).map(_contact).toList();
  }

  InboxContact _contact(RosterContact p, {bool lookup = false}) => InboxContact(
    network: id, id: p.id, name: p.name, number: p.number, handle: p.handle,
    avatar: p.avatar ?? (lookup ? null : faceOf(p.id)), workspace: p.team, workspaceName: _workspaces[p.team]?.name,
    fromLookup: lookup,
  );

  @override
  String? get lookupHint => switch (service._plan.lookup) {
    .user => 'Name or @username',
    .person => 'Search for a person by name',
    .member when workspaces.isNotEmpty => 'Workspace member or full email address',
    .server when workspaces.isNotEmpty => 'Choose a synced server to search',
    _ => null,
  };

  @override
  Map<String, String> get lookupScopes => service.workspaces ? {for (final w in workspaces) w.id: w.name} : const {};

  @override
  Future<List<InboxContact>> lookupPeople(String query, {String? scope}) async {
    if (!linkedQueryAllowed(state, there != null)) return const [];
    DirectoryQuery? request() => rosterLookup(network: there!, query: query, scope: scope, synced: lookupScopes.keys.toList());
    final plan = request(), session = _session;
    if (plan == null) return const [];
    final rows = await askLine(plan.op, plan.args);
    if (!_current(session: session, ready: state == .ready, allowed: request() != null)) return const [];
    return [for (final p in rosterFound(_book, (team: plan.team, rows: rows))) _contact(p, lookup: true)];
  }

  @override
  Future<List<InboxContact>> findPeople(String query) async {
    if (!linkedQueryAllowed(state, there != null)) return const [];
    final requests = rosterQueries(network: there!, teams: [for (final w in workspaces) w.id], query: query);
    if (requests.isEmpty) return super.findPeople(query);
    final session = _session;
    Future<RosterPage> lookup(DirectoryQuery r) async =>
        (team: r.team, rows: await askLine(r.op, r.args).onError((_, _) => '[]'));
    final pages = await Future.wait(requests.map(lookup));
    if (!_current(session: session, ready: state == .ready)) return const [];
    final results = rosterMatches(
      book: _book, query: query, pages: pages,
      direct: [for (final c in directory) (id: c.id, team: c.workspace, name: c.name, handle: c.handle, avatar: c.avatar, number: c.number)],
    );
    return results.map(_contact).toList();
  }

  @override
  Future<String?> chatWith(InboxContact contact) async {
    if (there == null) return null;
    final choice = linkedHelperOpen((ready: state == .ready, service: contact.network, book: _book, team: contact.workspace, who: contact.id, lookup: contact.fromLookup));
    if (choice == null || choice.chat != null) return choice?.chat;
    return _open(contact.workspace, contact.id, contact.name, directory: true);
  }

  Future<String?> _open(String? team, String who, String name, {bool directory = false}) async {
    final session = _session;
    final end = await does((core, on, number) => core.linkedOpenDirect(network: on, number: number, workspace: team, who: who, name: name));
    final show = linkedHelperOpened(
      current: session == _session, refusal: end.refusal, directory: directory, ready: state == .ready, hidden: hiddenFromDirectory.contains(end.chat),
    );
    return show ? went(end).chat : null;
  }

  // --- sending ------------------------------------------------------------------------------------------------------

  @override
  Future<void> reply(String chatId, String messageId, String text) async {
    checkDestination(chatId, messageId);
    await super.reply(chatId, messageId, text);
  }

  /// Into the thread under [rootId]: a reply that quotes it, which is how a helper is told the thread
  /// (HelperService.threads).
  @override
  Future<void> replyInThread(String chatId, String rootId, String text) => reply(chatId, rootId, text);

  /// Whether words may still go to [chat], and answer [target] there; else an error that says so.
  void checkDestination(String chat, [String? target]) {
    // While its helper is started again the account shows as it was, and what is sent fails in its bubble.
    final refusal = linkedHelperDestination((
      disposed: isDisposed, ready: state == .ready, revoked: accessRevoked(chat),
      away: news?.standing != LinkedStanding.ready, writes: rows[chat]?.writes,
      target: target, deleted: target != null && messageDeleted(chat, target),
    ));
    if (refusal == LinkedRefusal.chatGone) throw StateError('The original conversation is unavailable');
    if (refusal != null) throw StateError('The original message is unavailable');
  }

  /// Take a Slack child's root at selection time, even in a linked conversation.
  String replyTarget(String chat, String message) =>
      linkedReplyTarget(threads: service.threads, message: message, root: heldIn(chat).where((m) => m.id == message).firstOrNull?.thread);

  bool messageDeleted(String chat, String message) => rows[chat]?.deleted.contains(message) ?? false;
  bool accessRevoked(String chat) => linkedHelperAccess(chat: chat, team: _teamOf(chat), lost: _lost.toList());

  @override
  bool get canSendFilesInThreads => service.threads;

  @override
  Future<void> sendFilesInThread(String chatId, String rootId, List<String> paths, {String caption = ''}) async {
    if (!canSendFilesInThreads) throw UnsupportedError('Files are unavailable in this thread');
    await sendFiles(chatId, paths, caption: caption, target: rootId);
  }

  Future<void> compose(
    String chat,
    String text, {
    String? target,
    List<Map<String, Object>> entities = const [],
    bool notify = false,
    bool broadcast = false,
  }) async {
    checkDestination(chat, target);
    if (!linkedComposition(known: conversationV2, mentions: entities.isNotEmpty, notify: notify, broadcast: broadcast)) {
      throw UnsupportedError('Update the helper to send this message');
    }
    if (broadcast && !linkedCanBroadcast(threads: service.threads, target: target, channel: channelOf(chat) != null)) {
      throw StateError('This thread cannot be shared to a channel');
    }
    await post(chat, LinkedAccount.wordsWith(text, target: target, mentions: entities, notify: notify, broadcast: broadcast));
  }

  @override
  Future<void> sendFiles(
    String chatId,
    List<String> paths, {
    String caption = '',
    bool voice = false,
    bool sticker = false,
    String? target,
    void Function()? verify,
    List<Map<String, Object>> entities = const [],
    bool notify = false,
    void Function()? acceptedFile,
  }) async {
    if (!linkedCanPost(state, null)) return sendFailed();
    final epoch = accessEpoch;
    HelperTransfer check([bool? accepted]) => linkedHelperTransfer(
      workspaces: workspaceMessaging, reply: target != null, current: _current(epoch: epoch), accepted: accepted,
    );
    if (check() == .unsupported) throw UnsupportedError('Files are unavailable for this reply');
    final root = target == null ? null : replyTarget(chatId, target);
    final words = LinkedAccount.wordsWith(caption, target: root, mentions: entities, notify: notify);
    for (final step in transfers(paths, words)) {
      verify?.call();
      final permission = check();
      if (permission == .changed) throw StateError('Account changed');
      if (!linkedComposition(known: conversationV2, mentions: entities.isNotEmpty, notify: notify, broadcast: false)) {
        throw UnsupportedError('Update the helper to send this attachment');
      }
      if (permission == .check) checkDestination(chatId, target);
      final end = await sendFile(chatId, step, sticker: sticker);
      try {
        went(end, unknown: 'Update the helper to send this attachment');
        acceptedFile?.call();
        final result = check(step.last);
        if (result == .incomplete) throw StateError('Account changed before all files were sent');
        if (result == .done) return;
        error = null;
      } catch (e) {
        // The helper's own words: "Instagram files can't be sent from here yet".
        error = LinkedAccount.saidBy(e);
        notifyListeners();
        rethrow;
      }
    }
    tellAside(notifyListeners);
  }

  @override
  bool canEdit(String chatId, InboxMessage m) => linkedCanEdit(workspaces: service.workspaces, mine: m.mine, id: m.id);

  @override
  Future<void> editMessage(String chatId, String messageId, String text, {List<Map<String, Object>> entities = const []}) async {
    if (workspaceMessaging) checkDestination(chatId, messageId);
    final mentions = LinkedAccount.mentionsOf(entities);
    went(
      await does((core, on, number) => core.linkedReword(network: on, number: number, chat: chatId, id: messageId, text: text, mentions: mentions)),
    );
  }

  /// Gone from here only: the chat stays on the service.
  @override
  Future<void> deleteChat(String chatId) async {
    setLocal('deleted', chatId, true);
    sources.purge(chat: chatId);
    await super.deleteChat(chatId);
    notifyListeners();
  }

  @override
  Future<void> typing(String chatId) async {
    if (isUp) LinkedAccount.tell(core.linkedTyping(there!, chatId));
  }

  @override
  List<String> typingIn(String chatId) => [for (final who in rows[chatId]?.typing ?? const <String>[]) who.isEmpty ? 'Someone' : who];

  @override
  bool get hasThreads => service.threads;

  /// Brings a page of a thread. Gives what the next page is asked for by; empty after the last.
  Future<String> loadThread(String chat, String root, {String cursor = '', String around = ''}) async => went(
    await does((core, on, number) => core.linkedLoadThread(network: on, number: number, chat: chat, root: root, cursor: cursor, around: around)),
    gone: 'Conversation unavailable',
  ).next;

  // --- reading ------------------------------------------------------------------------------------------------------

  /// Explicit read actions include threads. Merely opening a channel only
  /// reads the timeline and replies displayed there without a parent.
  Future<void> markWorkspaceRead(String team) => read(unreadInWorkspace(team).toList(), .whole);

  Future<void> markSlackChatRead(String chat) => read([if (service._plan.timeline) chat], .whole);

  /// A reply whose parent isn't loaded is shown directly in the channel.
  Future<void> markSlackTimelineRead(String chat) => read([chat], .line);

  Future<void> readThread(String chat, String root, String upto) async {
    if (isUp) await core.linkedReadThread(network: there!, chat: chat, root: root, upto: upto);
  }

  bool slackTimelineNeedsRead(String chat) => service._plan.timeline && rows[chat]?.waits == true;

  Iterable<String> unreadInWorkspace(String team) => linkedUnreadIn(
    network: there, team: team, active: _workspaces.containsKey(team) && synced(team), lost: _lost.toList(),
    chats: [
      for (final c in shownChats)
        (id: c.id, team: _teamOf(c.id), unread: c.unread, member: _joined[c.id]?.member, archived: _joined[c.id]?.archived ?? false),
    ],
  );

  // --- workspaces (lib/inbox/workspaces.dart) ----------------------------------------------------------------------

  bool get workspaceMessaging => service.workspaces;

  /// Whether the helper knows of mentions, and of answers said in the channel too.
  bool get conversationV2 => news?.knowsMentions ?? false;
  bool get discordThreadActions => news?.knowsThreads ?? false;

  @override
  bool get hasWorkspaces => service.workspaces;

  @override
  bool offers(WorkspaceFeature f) => service.workspaceFeatures.contains(f);

  @override
  List<InboxWorkspace> get workspaces => [for (final id in _scope.visible) _workspaces[id]!];

  @override
  List<InboxWorkspace> get everyWorkspace => List.unmodifiable(_scope.all.map((id) => _workspaces[id]!));

  // The core projects the current workspace choices. The account replaces
  // the workspace map on each listing, so identity also invalidates this view.
  Object? _scopeKey;
  late HelperScope _projection;
  HelperScope get _scope {
    final off = app?.choice(service._plan.off, '') ?? '';
    final hidden = app?.choice(service._plan.hidden, '') ?? '';
    final key = (_workspaces, state, off, hidden);
    if (_scopeKey != key) {
      _projection = linkedHelperScope(
        choose: offers(WorkspaceFeature.chooseSynced), ready: state == .ready, teams: _workspaces.keys.toList(), off: off, hidden: hidden,
      );
      _scopeKey = key;
    }
    return _projection;
  }

  void _choose(HelperSetting setting, String key, String workspace, bool on) {
    final app = this.app;
    if (app == null) return;
    final change = linkedHelperSave(choose: offers(WorkspaceFeature.chooseSynced), setting: setting, kept: app.choice(key, ''), team: workspace, on: on);
    if (change == null) return;
    app.set(key, change.value);
    if (isUp) LinkedAccount.tell(core.linkedChosen(network: there!, off: _scope.off, hidden: _scope.hidden));
    if (change.disable) {
      _update(.disable);
      sources.purge(team: workspace);
    }
    notifyListeners();
  }

  @override
  bool synced(String workspace) => !_scope.off.contains(workspace);

  @override
  void setSynced(String workspace, bool on) => _choose(.synced, service._plan.off, workspace, on);

  @override
  bool hidden(String workspace) => _scope.hidden.contains(workspace);

  @override
  void setHidden(String workspace, bool hide) => _choose(.hidden, service._plan.hidden, workspace, hide);

  @override
  InboxWorkspace? workspaceOf(String chatId) => _workspaces[_teamOf(chatId)];

  @override
  bool personalCheckTarget(String chatId) => linkedHelperPersonal(workspaces: service.workspaces, personal: rows[chatId]?.personal, usual: super.personalCheckTarget(chatId));

  @override
  WorkspaceChatKind? kindOf(String chatId) => switch (rows[chatId]?.kind) {
    null => null,
    .channel => .channel,
    .private => .private,
    .direct => .dm,
    .group => .group,
  };

  /// One that isn't a chat yet (not joined) is known from the list of its workspace's channels.
  @override
  WorkspaceChannel? channelOf(String chatId) => _joined[chatId] ?? _listed[_teamOf(chatId)]?[chatId];

  @override
  Future<List<WorkspaceChannel>> channels(String workspace, {bool all = false}) async {
    if (!synced(workspace)) return const [];
    went(await does((core, on, number) => core.linkedChannels(network: on, number: number, workspace: workspace, all: all)));
    final rows = _listed[workspace];
    if (rows == null) return const [];
    final ids = linkedHelperChannels(channels: rows.keys.toList(), members: rows.values.map((c) => c.member).toList(), all: all);
    return [for (final id in ids) rows[id]!];
  }

  Future<List<WorkspaceMember>> _membersFor(Future<void> Function(Core core, LinkedService network, int number) what) async =>
      [for (final p in went(await does(what)).people) _memberOf(p)];

  @override
  Future<({List<WorkspaceMember> members, String next})> channelMembers(String chatId, {String cursor = ''}) async {
    final end = went(await does((core, on, number) => core.linkedChannelMembers(network: on, number: number, chat: chatId, cursor: cursor)));
    return (members: [for (final p in end.people) _memberOf(p)], next: end.next);
  }

  @override
  Future<List<WorkspaceMember>> members(String workspace, {String query = ''}) async {
    final epoch = accessEpoch;
    final all = await _membersFor((core, on, number) => core.linkedMembers(network: on, number: number, workspace: workspace, letters: query));
    return _current(epoch: epoch, allowed: synced(workspace)) ? all : const [];
  }

  @override
  Future<WorkspaceMember?> profile(String workspace, String who) async =>
      (await _membersFor((core, on, number) => core.linkedProfile(network: on, number: number, workspace: workspace, who: who, username: ''))).firstOrNull;

  @override
  Future<Map<String, String>> presence(String workspace, List<String> who) async {
    if (who.isEmpty) return const {};
    went(await does((core, on, number) => core.linkedAskPresence(network: on, number: number, workspace: workspace, who: who)));
    return {for (final one in who) one: ?_presence[one]};
  }

  @override
  String memberPresence(String who) => _presence[who] ?? '';

  /// Told when what [memberPresence] answers changes, for whoever draws it (the workspace's People page): no chat's
  /// row has it, so the network's own listeners are not told. Its own, not [presenceChanges]: that one wakes every
  /// face in the app, and none of them draws this.
  final PresenceChanges memberPresenceChanges = PresenceChanges();

  @override
  Future<String?> directWith(String workspace, String who) => _open(workspace, who, '');

  @override
  Future<void> join(String chatId) async => went(await does((core, on, number) => core.linkedJoin(network: on, number: number, chat: chatId)));

  @override
  Future<void> leave(String chatId) async {
    went(await does((core, on, number) => core.linkedLeave(network: on, number: number, chat: chatId)));
    sources.purge(chat: chatId);
  }

  @override
  Future<String> createChannel(String workspace, String name, {bool private = false}) async => went(
    await does((core, on, number) => core.linkedMakeChannel(network: on, number: number, workspace: workspace, name: name, private: private)),
    gone: '${this.name} did not say the channel was made',
  ).chat!;

  @override
  Future<void> setTopic(String chatId, String topic) async =>
      went(await does((core, on, number) => core.linkedSetTopic(network: on, number: number, chat: chatId, topic: topic)));

  @override
  Future<void> setPurpose(String chatId, String purpose) async =>
      went(await does((core, on, number) => core.linkedSetPurpose(network: on, number: number, chat: chatId, purpose: purpose)));

  @override
  Future<List<InboxMessage>> pins(String chatId) async {
    final end = went(await does((core, on, number) => core.linkedPins(network: on, number: number, chat: chatId)));
    return [for (final one in end.found) messageOf(one.chat, one.message)];
  }

  @override
  Future<void> pinMessage(String chatId, String messageId, {bool remove = false}) async => went(
    await does((core, on, number) => core.linkedPin(network: on, number: number, chat: chatId, id: messageId, takes: remove)),
    gone: 'Source unavailable.',
  );

  @override
  Future<List<WorkspaceFound>> search(String workspace, String query) async {
    if (!linkedHelperSearch(query)) return const [];
    final end = went(await does((core, on, number) => core.linkedSearch(network: on, number: number, workspace: workspace, words: query)));
    return [for (final one in end.found) (chatId: one.chat, message: messageOf(one.chat, one.message))];
  }

  @override
  Future<List<WorkspaceEmoji>> emoji(String workspace) async =>
      linkedWorkspaceIcons(await _query(.emoji, workspace));

  @override
  Future<bool> addWorkspace(String pasted) => signIn(pasted);

  @override
  Future<void> removeWorkspace(String workspace) async {
    if (_scope.last) return signOut();
    went(await does((core, on, number) => core.linkedSignOutOf(network: on, number: number, workspace: workspace)));
    // The account keeps one sign-in of the service: one still signed in, in place of what may be the one let go.
    final held = await heldSignIn();
    if (held != null) onShare?.call(id, held.cookies);
  }

  LinkedWorkspaceQueries _queries(String team) => linkedWorkspaceQueries(
    network: there, mentions: conversationV2, synced: synced(team), hidden: hidden(team), ready: state == InboxState.ready,
  );

  Future<String> _query(HelperRequest kind, String team) {
    final plan = linkedHelperRequest(kind, team);
    return askLine(plan.op, plan.args);
  }

  Future<Map<String, String>> mentionGroups(String team) async {
    if (!_queries(team).roles) return const {};
    final epoch = accessEpoch;
    final result = await _query(.roles, team);
    if (!_current(epoch: epoch, allowed: _queries(team).roles)) return const {};
    return {for (final role in linkedHelperRoles(result)) role.id: role.name};
  }

  Future<List<Map<String, Object?>>> threadDirectory(String team) async {
    if (!_queries(team).threads) return const [];
    final epoch = accessEpoch;
    final result = await _query(.threads, team);
    if (!_current(epoch: epoch, allowed: _queries(team).threads)) return const [];
    return [for (final row in linkedThreadDirectory(result)) jsonDecode(row) as Map<String, Object?>];
  }

  bool canStartThread(String chat, {bool private = false}) {
    final c = channelOf(chat);
    return c != null && linkedCanStart((
      network: there, member: c.member, writable: c.canSend, thread: c.thread, archived: c.archived,
      normal: c.canStartThread, restricted: c.canStartPrivateThread, announce: c.announce, private: private,
    ));
  }

  /// The server of [parent], where its threads can be gone through and begun, and nothing of that changed since [epoch].
  InboxWorkspace? discordThreadWorkspace(String parent, int epoch) {
    final ws = workspaceOf(parent);
    if (ws == null) return null;
    final allowed = linkedThreadAccess((
      actions: discordThreadActions, ready: state == InboxState.ready, current: epoch == accessEpoch,
      revoked: accessRevoked(parent), member: channelOf(parent)?.member, actor: ws.me, me: myServiceId ?? '',
      connected: ws.connected, synced: synced(ws.id), hidden: hidden(ws.id),
    ));
    return allowed ? ws : null;
  }

  InboxWorkspace _threadWorkspace(String parent, int epoch) =>
      discordThreadWorkspace(parent, epoch) ?? (throw StateError('This server or channel is no longer available.'));

  Future<({List<Map<String, Object?>> threads, String next})> archivedThreads(
    String parent, {
    required int epoch,
    String cursor = '',
    bool private = false,
  }) async {
    final ws = _threadWorkspace(parent, epoch);
    final plan = linkedHelperArchive(team: ws.id, actor: ws.me, parent: parent, private: private, cursor: cursor);
    final page = await askLine(plan.op, plan.args);
    _threadWorkspace(parent, epoch);
    final result = linkedArchivePage(page: page, team: ws.id, parent: parent, private: private, cursor: cursor);
    return switch (result.fault) {
      ArchiveFault.invalid => throw StateError('Discord did not return the archive.'),
      ArchiveFault.repeated => throw StateError('Discord returned the same archive page.'),
      null => (threads: [for (final row in result.threads) jsonDecode(row) as Map<String, Object?>], next: result.next),
    };
  }

  /// Starts a thread in the channel [parent], or on a [message] of it. Gives its chat.
  Future<String> startDiscordThread(String parent, String name, {required int epoch, String? message, bool private = false}) =>
      _makeThread(
        parent,
        epoch,
        (core, on, number) => core.linkedStartThread(network: on, number: number, parent: parent, name: name, message: message, private: private),
        message: message,
      );

  Future<String> reopenDiscordThread(String parent, String thread, {required int epoch}) =>
      _makeThread(parent, epoch, (core, on, number) => core.linkedReopenThread(network: on, number: number, parent: parent, thread: thread));

  Future<String> _makeThread(
    String parent,
    int epoch,
    Future<void> Function(Core core, LinkedService network, int number) what, {
    String? message,
  }) async {
    _threadWorkspace(parent, epoch);
    final end = await does(what);
    _threadWorkspace(parent, epoch);
    final why = switch (end.refusal) {
      .unfit => 'Choose a name with 1 to 100 characters on one line.',
      .chatGone => 'You cannot start a thread here.',
      .messageGone => 'The original message is unavailable.',
      .already when message != null && childThread(parent, message) != null => 'This message already has a thread.',
      .already => 'A thread request is already in progress.',
      _ => 'Discord did not confirm the thread. Check Threads & forums before trying again.',
    };
    return went(end, gone: why).chat!;
  }

  /// The channel and the message in it that the thread [chat] hangs from.
  (String, String)? threadOrigin(String chat) => switch (rows[chat]) {
    LinkedRow(origin: final starter?, channel: LinkedChannel(:final parent)) => (parent, starter),
    _ => null,
  };

  String? childThread(String chat, String message) {
    final child = linkedHelperChild(_teamOf(chat), message);
    return threadOrigin(child) == (chat, message) ? child : null;
  }

  // --- Discord's voice channels (lib/inbox/discord_voice.dart) --------------------------------------------------------

  /// Whether this service's servers have voice channels the person can be in from here.
  bool get hasVoiceChannels => service._plan.voice;

  Future<String> _snapshotReply(SnapshotPlan plan) {
    final query = linkedSnapshotQuery(plan);
    return askLine(query.op, query.args);
  }

  @override
  Future<Object?> askVoice(String op, Map<String, Object?> args) => ask(op, args);

  final _voice = StreamController<Map<String, Object?>>.broadcast();

  @override
  Stream<Map<String, Object?>> get voiceEvents => _voice.stream;

  // A server's voice channels and who is in them, as last read; read again as Discord says someone came, went or
  // changed in one ([_voiceStatesChanged]).
  final _voiceList = <String, List<DiscordVoiceChannel>>{};
  final _voiceReading = <String, Future<void>>{};
  final _voiceChanged = <String>{};

  /// [workspace]'s voice channels as last read: none until [readVoiceChannels] has been, or where it has none.
  List<DiscordVoiceChannel> voiceChannels(String workspace) => _voiceList[workspace] ?? const [];

  /// Reads [workspace]'s voice channels and who is in them (once at a time: a read under way is waited for).
  Future<void> readVoiceChannels(String workspace) {
    if (!_queries(workspace).voice) return Future.value();
    return _voiceReading[workspace] ??= () async {
      final session = _session;
      try {
        final r = await _query(.voice, workspace);
        if (!_current(session: session, allowed: _queries(workspace).voice)) return;
        final listing = linkedHelperVoice(r);
        _voiceList[workspace] = listing.channels.map(DiscordVoiceChannel.fromCore).toList();
        final before = stamp;
        await core.linkedMeet(there!, listing.faces);
        // Told already where someone's picture was new.
        if (stamp == before) tellAside(notifyListeners);
      } catch (e) {
        debugPrint('$id voice_channels: $e');
      } finally {
        _voiceReading.remove(workspace);
        _voiceRefresh(workspace, .finish);
      }
    }();
  }

  // Someone came, went or changed in one of [team]'s voice channels: read again where that server was read before.
  void _voiceRefresh(String team, VoiceRefresh event) {
    final plan = linkedVoiceRefresh(event: event, reading: _voiceReading.containsKey(team), listed: _voiceList.containsKey(team), changed: _voiceChanged.remove(team));
    if (plan.again) _voiceChanged.add(team);
    if (plan.read) unawaited(readVoiceChannels(team));
  }

  Future<Object?> askForClone(String op, [Map<String, Object?> args = const {}]) {
    _cloned = DateTime.now();
    return ask(op, args);
  }

  /// What the helper says of the cloner's work as it goes: `clone_wait`, Discord asking it to wait.
  Stream<Map<String, Object?>> get cloneHeard => _cloneHeard.stream;
  final _cloneHeard = StreamController<Map<String, Object?>>.broadcast();

  @override
  void dispose() {
    unawaited(_voice.close());
    onlineInUplink.removeListener(_sayOnline);
    super.dispose();
  }

  // --- what the core gives, as the screens have it --------------------------------------------------------------------

  InboxWorkspace _workspaceOf(LinkedWorkspace w) => InboxWorkspace(
    network: id,
    id: w.id,
    name: w.name.isEmpty ? name : w.name,
    domain: w.domain,
    url: w.url,
    icon: w.icon,
    me: w.me,
    myName: w.myName,
    connected: w.connected,
    muted: w.muted,
    mutedUntil: maybeTimeAt(w.mutedUntil),
  );

  WorkspaceChannel _channelOf(LinkedChannel c) => WorkspaceChannel(
    chatId: c.chat,
    name: c.name,
    topic: c.topic,
    purpose: c.purpose,
    private: c.private,
    archived: c.archived,
    member: c.member,
    members: c.members,
    unread: c.unread,
    mentions: c.mentions,
    last: maybeTimeAt(c.at),
    category: c.category,
    categoryId: c.categoryId,
    categoryPosition: c.categoryPosition,
    position: c.position,
    canSend: c.canSend,
    canStartThread: c.canStartThread,
    canStartPrivateThread: c.canStartPrivateThread,
    canBrowseThreads: c.canBrowseThreads,
    slowmode: c.slowmode,
    nsfw: c.nsfw,
    announce: c.announce,
    muted: c.muted,
    thread: c.thread,
    parent: c.parent,
    parentName: c.parentName,
  );

  WorkspaceMember _memberOf(LinkedPerson p) => WorkspaceMember(
    id: p.id,
    name: p.name,
    handle: p.handle,
    avatar: p.picture,
    title: p.title,
    statusText: p.status,
    statusEmoji: p.statusEmoji,
    tz: p.timeZone,
    presence: p.presence,
    bot: p.bot,
    admin: p.admin,
    owner: p.owner,
    email: p.email,
    phone: p.phone,
  );
}
