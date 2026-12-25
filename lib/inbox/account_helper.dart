import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import '../platform_info.dart';
import '../files/received_file.dart';

import 'package:flutter/foundation.dart';

import '../app_state.dart';
import '../chat/reactions.dart' show bareEmoji;
import '../desktop/profile.dart';
import '../sms.dart';
import '../l10n/words.dart';
import 'connection_check.dart';
import 'cookie_paste.dart';
import 'discord_voice.dart';
import 'helper_start.dart';
import 'helper_store.dart';
import 'helper_watch.dart';
import 'inbox_network.dart';
import 'kept_writer.dart';
import 'sign_in_page.dart';
import 'signal.dart' show signalReactions;
import 'synced_sign_in.dart';
import 'workspaces.dart';
import '../plugins/workspace_access.dart';

part 'recap_history.dart';

/// What an account helper is to the app: lines out, lines in. A process in the app; a stand-in in a test.
abstract class HelperLink {
  /// What the helper says: answers (with the `id` of what was asked) and events (`ev`), one JSON object each.
  Stream<Map<String, Object?>> get heard;
  void say(Map<String, Object?> line);
  Future<void> close();
}

/// One of the services reached by an account helper (native/bridges/ACCOUNT_HELPERS.md): what it is called, which helper
/// runs it, and how the person signs in (the cookies of a browser signed in to it).
@immutable
class HelperService {
  const HelperService({
    required this.id,
    required this.name,
    required this.helper,
    required this.library,
    required this.signInUrl,
    required this.cookieSite,
    required this.needed,
    this.optional = const [],
    this.onlyNeeded = false,
    required this.copyFrom,
    this.also = '',
    this.passcode = false,
    this.people = false,
    this.threads = false,
    this.workspaces = false,
    this.workspaceFeatures = WorkspaceFeature.values,
    this.sharesPresence = false,
    this.byCode = false,
    this.androidApp,
    this.page,
  });

  /// Signs in with a code its phone app scans, as its own login page does (native/bridges/discord/PROTOCOL.md): Discord's.
  /// The helper makes the session for itself, so it stays on this device ([AccountHelper.heldSignIn]). A browser's sign-in
  /// is still taken, as another way.
  final bool byCode;

  /// The service's own app on Android, which opens the code's link straight to its approval: how a phone signs in with a
  /// code, having no second screen to scan it from.
  final String? androidApp;

  /// Its own sign-in page, shown in the app where the app can ([SignInPage.here]): Messenger's, Instagram's, X's and
  /// Slack's. A browser's sign-in is still taken, as another way.
  final SignInPage? page;

  /// What its workspaces offer beyond their channels (lib/inbox/workspaces.dart): Slack's everything; Discord's servers
  /// their channels alone for now (native/bridges/discord/PROTOCOL.md, Servers).
  final List<WorkspaceFeature> workspaceFeatures;

  /// Its helper can show the person online in the service while they are online in Uplink ([onlineInUplink];
  /// native/bridges/slack `active`): Slack's.
  final bool sharesPresence;

  /// Its helper keeps several workspaces at once, and says each chat's (native/bridges/slack/PROTOCOL.md, Workspaces): Slack's.
  /// Each is a face on the navigation rail, opened as a circle is (lib/inbox/workspaces.dart).
  final bool workspaces;

  /// The service keeps threads, and its helper says a reply in one as a message that quotes the thread's first message
  /// and nothing else as a quote (Slack's: native/bridges/slack/README.md, Threads). So here a message's quote is the thread
  /// it is in ([InboxMessage.thread]), and a reply that quotes a message goes into that message's thread.
  final bool threads;

  /// Slack and Discord can search local rosters as the user types. Other
  /// directories are searched only in response to an explicit request.
  final bool people;

  /// Its sign-in asks for a passcode beside the cookies: X's, which opens the keys of its encrypted chats (X Chat;
  /// native/bridges/twitter/README.md). Never kept: the helper keeps the keys it opens.
  final bool passcode;

  /// The network's id in the app ("messenger"), and its name as people know it.
  final String id;
  final String name;

  /// The helper's name: `<helper>-sidecar` beside the app on a computer, `lib<helper>sidecar.so` on the phone.
  final String helper;

  /// The open-source library the helper is built on, for the warning.
  final String library;

  /// Where the person signs in, in a private window, and the site whose cookies are copied.
  final String signInUrl;
  final String cookieSite;

  /// The cookies the helper cannot do without, and those it takes too where they are there.
  final List<String> needed;
  final List<String> optional;

  /// The helper uses none of the site's cookies but the [needed] ones (Discord's, whose sign-in is its token alone:
  /// native/bridges/discord/session.go), so no other is taken though [optional] names none.
  final bool onlyNeeded;

  /// The names of the cookies taken from a sign-in, pasted or held, and so shared with the account's devices: the
  /// needed and the optional ones; null for every cookie of the site, where the service names no optional ones and
  /// its helper is given the whole site's (LinkedIn's). The browser extension's audit of 2026-12-11 (L5): what a
  /// sign-in does not need is not synced.
  Set<String>? get taken => optional.isEmpty && !onlyNeeded ? null : {...needed, ...optional};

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
  id: 'messenger',
  name: 'Messenger',
  helper: 'messenger',
  library: 'mautrix-meta',
  signInUrl: 'https://www.messenger.com/',
  cookieSite: 'messenger.com or facebook.com',
  needed: ['xs', 'c_user', 'datr'],
  optional: ['sb', 'fr', 'wd', 'presence', 'oo', 'dpr'],
  page: messengerPage,
  copyFrom: 'any request to www.messenger.com (or www.facebook.com)',
  // native/bridges/messenger: encrypted chats need a device of their own on the account (README, "End-to-end encrypted chats").
  also: 'To read end-to-end encrypted chats Uplink is added to your account as another device, which Messenger lists among your devices; encrypted messages from before you sign in stay in Messenger.',
);
const instagramService = HelperService(
  id: 'instagram',
  name: 'Instagram',
  helper: 'instagram',
  library: 'mautrix-meta',
  signInUrl: 'https://www.instagram.com/direct/inbox/',
  cookieSite: 'instagram.com',
  needed: ['sessionid', 'csrftoken', 'ds_user_id'],
  optional: ['mid', 'ig_did', 'rur', 'shbid', 'shbts', 'datr', 'dpr'],
  page: instagramPage,
  copyFrom: 'any request to www.instagram.com',
);
const linkedInService = HelperService(
  id: 'linkedin',
  name: 'LinkedIn',
  helper: 'linkedin',
  library: 'mautrix-linkedin',
  signInUrl: 'https://www.linkedin.com/messaging/',
  cookieSite: 'linkedin.com',
  needed: ['li_at', 'JSESSIONID'],
  // The helper takes every cookie of the site it is given: LinkedIn checks more than the two that sign it in.
  optional: [],
  copyFrom: 'any request to www.linkedin.com/voyager',
);

/// Discord, X and Slack: helpers on mautrix-discord's
/// discordgo, mautrix-twitter's twittermeow and mautrix-slack's Slack client (native/bridges/discord, native/bridges/twitter,
/// native/bridges/slack). Discord's and Slack's sign-in is a token, not only cookies: it rides in the cookies as `token`, read
/// from a pasted request by [tokenIn] (Discord's authorization header, Slack's xoxc- token) or synced by the extension.
const discordService = HelperService(
  id: 'discord',
  name: 'Discord',
  helper: 'discord',
  library: 'mautrix-discord (discordgo)',
  signInUrl: 'https://discord.com/channels/@me',
  cookieSite: 'discord.com',
  needed: ['token'],
  // The helper takes the token and uses no cookie (native/bridges/discord/session.go).
  onlyNeeded: true,
  copyFrom: 'any request to discord.com/api (the one with an authorization header)',
  also: 'Discord\'s terms forbid automating a user account, and Discord can disable an account it finds doing so.',
  byCode: true,
  androidApp: 'com.discord',
  // Each server the account is in is a workspace on the rail, its text channels under their categories. Its direct
  // messages are the account's, so they stay among the conversations. The rest of what a Slack
  // workspace offers is there (native/bridges/discord/PROTOCOL.md, Servers), but browsing channels to join (Discord has none)
  // and signing in to each server on its own (one token is every server).
  people: true,
  workspaces: true,
  // Which servers are in Uplink is chosen on its settings page.
  workspaceFeatures: [WorkspaceFeature.search, WorkspaceFeature.people, WorkspaceFeature.newChannel, WorkspaceFeature.topic, WorkspaceFeature.pins, WorkspaceFeature.emoji, WorkspaceFeature.chooseSynced],
);
const xService = HelperService(
  id: 'twitter',
  name: 'X',
  helper: 'twitter',
  library: 'mautrix-twitter',
  signInUrl: 'https://x.com/messages',
  cookieSite: 'x.com',
  needed: ['auth_token', 'ct0'],
  // What the helper names (native/bridges/twitter/session.go): twid names the account, wanted but not needed. Not tried
  // against x.com with the rest of the site's cookies left out (the extension's audit, 2026-12-11, L5).
  optional: ['twid'],
  page: xPage,
  copyFrom: 'any request to x.com/i/api',
  passcode: true,
  also: 'X\'s messages are end-to-end encrypted (X Chat): Uplink asks for your 4-digit X Chat passcode once, to open their keys. X locks X Chat after a few wrong passcodes.',
);
const slackService = HelperService(
  id: 'slack',
  name: 'Slack',
  helper: 'slack',
  library: 'mautrix-slack',
  signInUrl: 'https://app.slack.com/client',
  cookieSite: 'slack.com',
  needed: ['d', 'token'],
  // What the helper names beside them (native/bridges/slack/session.go). Not tried against slack.com with the rest of the
  // site's cookies left out (the extension's audit, 2026-12-11, L5).
  optional: ['d-s', 'b'],
  page: slackPage,
  copyFrom: 'any request to your workspace\'s slack.com/api (one with a token in it)',
  also: 'Each workspace is signed in with its own token, and its admins may sign the session out.',
  people: true,
  threads: true,
  workspaces: true,
  // Everything a workspace offers but choosing which are in Uplink: a Slack workspace is signed in to, or out of, alone.
  workspaceFeatures: [
    WorkspaceFeature.search, WorkspaceFeature.people, WorkspaceFeature.browse, WorkspaceFeature.newChannel, WorkspaceFeature.topic, WorkspaceFeature.purpose, //
    WorkspaceFeature.pins, WorkspaceFeature.emoji, WorkspaceFeature.dms, WorkspaceFeature.signInEach,
  ],
  sharesPresence: true,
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

/// A network reached by an account helper: Messenger, Instagram or LinkedIn. The helper (native/bridges/messenger,
/// native/bridges/instagram, native/bridges/linkedin) runs as a child process and speaks native/bridges/ACCOUNT_HELPERS.md; this class is
/// the same for all three, told apart by [service].
///
/// Signing in is the cookies of a browser signed in to the account, pasted as a copied request ([signIn]), after the
/// warning ([HelperService.warning]) is agreed to. The service lists the chats (`chat` events) and sends what is said
/// from then on; older messages of a chat are asked for as it is opened and scrolled ([load]). What has come is kept
/// here ([_file]), the newest [_mostKept] of a chat, so the list is there before the helper has connected.
class AccountHelper extends InboxNetwork with HelperWatch implements InboxWorkspaces, WorkspaceSwitch, DiscordVoiceLink {
  AccountHelper(this.service, {this.soon = false, this.link, this.folder});

  /// Tells the helper whether the person is online in Uplink, while signed in ([HelperService.sharesPresence]).
  void _sayOnline() {
    if (_disposed || _state != InboxState.ready || !service.sharesPresence) return;
    unawaited(_ask('active', {'on': onlineInUplink.value}).then((_) {}, onError: (Object e) => debugPrint('${service.id} active: $e')));
  }

  final HelperService service;

  @override
  final bool soon;

  /// The helper, in a test. Null: the process, once [start] finds it.
  final Future<HelperLink?> Function()? link;

  /// Where the helper's session and the chats kept here are. Null: this app's own folder.
  final String? folder;

  @override
  String get id => service.id;
  @override
  String get name => service.name;

  static const _mostKept = 400;

  // The running helper and what it is asked: each request goes out under the next number ([_asked]) and its answer
  // completes the one waiting under it.
  HelperLink? _link;
  StreamSubscription<Map<String, Object?>>? _sub;
  AppState? _app;
  // A grant belongs to one uninterrupted local session. Saved references
  // are independent of this counter and must resolve again after restart.
  bool _conversationV2 = false;
  bool _threadActions = false;
  bool get discordThreadActions => id == 'discord' && _threadActions;
  bool get conversationV2 => _conversationV2;
  String? originalUrl(String chat, String target) {
    if (!workspaceMessaging || _state != InboxState.ready || accessRevoked(chat) || _deleted.contains((chat, target))) return null;
    final team = workspaceOf(chat);
    if (team != null && (!team.connected || !synced(team.id) || hidden(team.id) || channelOf(chat)?.member == false)) return null;
    if (id == 'discord') {
      final channel = chat.split(':').last;
      if (!RegExp(r'^\d+$').hasMatch(target) || !RegExp(r'^\d+$').hasMatch(channel) || chat.startsWith('guild:') && team == null) return null;
      return 'https://discord.com/channels/${team?.id ?? '@me'}/$channel/$target';
    }
    if (team == null || !RegExp(r'^[a-zA-Z0-9-]+$').hasMatch(team.domain) || !RegExp(r'^\d+\.\d+$').hasMatch(target)) return null;
    return 'https://${team.domain}.slack.com/archives/${chat.split('-').last}/p${target.replaceAll('.', '')}';
  }

  bool get workspaceMessaging => id == 'discord' || id == 'slack';
  final _news = <String, String>{};
  InboxMessage? latestEvent(String chat) {
    final m = _find(chat, _news[chat] ?? '');
    return m == null ? null : _inboxOf(chat, m);
  }

  static const _metadata = ['thread', 'replies', 'reply_users', 'last_reply', 'broadcast', 'mentions', 'entities', 'edited', 'pinned', 'bot'];
  int _request = 0;
  final _deleted = <(String, String)>{};
  // Ignore delayed events and in-flight history for a thread after losing access.
  final _revokedThreads = <String>{};
  final _removedTeams = <String>{};
  int _accessEpoch = 0;
  int get accessEpoch => _accessEpoch;

  late final sources = WorkspaceVault(() {
    if (_disposed) return;
    _save();
    notifyListeners();
  });

  void _observeSource(Map<String, Object?> event, {bool deleted = false}) {
    if (!service.workspaces || sources.isEmpty) return;
    final chat = '${event['chat'] ?? ''}';
    final ws = workspaceOf(chat);
    if (ws == null) return;
    final channel = channelOf(chat);
    if (channel?.member != true || !synced(ws.id)) {
      sources.purge(chat: chat);
      return;
    }
    final kind = switch(event['ev']) {
      'reaction' => SelectedChange.reaction,
      'message' => SelectedChange.reply,
      _ => SelectedChange.edited,
    };
    sources.observe(chat, '${event['target'] ?? ''}', change:kind, account: ws.me, team: ws.id, deleted: deleted,
        allowed: !hidden(ws.id) && !ws.mutedNow && !channel!.muted && ws.connected,
        revision: switch (kind) {
          SelectedChange.reply => ['reply',event['id']],
          SelectedChange.reaction => ['reaction',event['from'],event['emoji'],event['remove']],
          _ => [event['ev'], event['text'], event['cards'], event['preview'], event['media']],
        });
  }
  InboxState _state = InboxState.unavailable;
  String? _error, _account, _me;
  bool _busy = false;
  int _asked = 0;
  final Map<int, Completer<Object?>> _waiting = {};

  /// The chats, as the service describes each, and each one's messages kept here, oldest first.
  final Map<String, Map<String, Object?>> _chats = {};
  final Map<String, List<Map<String, Object?>>> _messages = {};

  /// Names and pictures by the service's id for a person.
  final Map<String, String> _names = {};
  final Map<String, String> _avatars = {};

  /// Usernames supplied with chats and name updates, including Instagram and X.
  final Map<String, String> _handles = {};

  /// Chats whose older messages have all come, and those being asked for now.
  final Set<String> _exhausted = {};
  final _loading = <(String, bool, int), Future<void>>{};

  /// Attachments by the number the screens know them by, and their files once brought down.
  final Map<int, Map<String, Object?>> _pointers = {};
  final Map<int, String> _files = {};

  @override
  InboxState get state => _state;
  @override
  InboxStep get step => _state == InboxState.signedOut || _state == InboxState.signingIn ? InboxStep.credentials : InboxStep.none;
  @override
  String? get error => _error;
  @override
  String? get account => _account;

  /// The cookies are with the service, being checked.
  bool get signingIn => _busy;

  /// The sign-in with a code under way, or what became of it; null where none was begun ([beginCode]).
  CodeSignIn? get codeSignIn => _code;
  CodeSignIn? _code;

  /// Which one it is: the helper gives it back with what it says, so the end of one is not taken for the next one's.
  int _codeTry = 0;

  /// A service's own folder on this device: under the app's files on the phone, the desktop store's on a computer.
  static String _dirOf(HelperService s) => PlatformInfo.isAndroid ? '${Directory.systemTemp.parent.path}/files/${s.id}' : '${DeskProfile.current.dataDir.path}/${s.id}';

  /// Deletes what a service no longer offered kept on this device: its helper's session and the chats kept here.
  static Future<void> forget(HelperService s, {String? folder}) async {
    try {
      final dir = Directory(folder ?? _dirOf(s));
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  String get _dir => folder ?? (PlatformInfo.isAndroid ? '${Directory.systemTemp.parent.path}/files/${service.id}' : '${DeskProfile.current.dataDir.path}/${service.id}');
  File get _file => File('$_dir/chats.json');

  /// A start under way: asked again meanwhile (a synced sign-in switching the plugin on while the app's own start is
  /// still finding the helper), it waits for that one rather than start a second helper on the same folder.
  Future<void>? _starting;

  @override
  Future<void> start(AppState app) {
    final going = _starting;
    if (going != null) return going;
    return _starting = _start(app).whenComplete(() => _starting = null);
  }

  Future<void> _start(AppState app) async {
    _app = app;
    // Switched on again while it runs: a second helper would be a second connection with the same sign-in.
    if (soon || _link != null) return;
    helperAsked();
    // Read elsewhere while the helper is found, and waited for before it is started: from there to [_listen] nothing may
    // be, or what it says first is heard by no one.
    final ahead = KeptAhead.begin(_file), given = this.link;
    if (ahead != null && given != null) await ahead.done;
    if (gone case final before?) await before;
    final link = await (given ?? () => _process(ahead))();
    if (link == null) {
      _state = InboxState.unavailable;
      _error = HelperStore.instance.error(service.helper) ?? 'The ${service.name} helper isn\'t in this build.';
      notifyListeners();
      return;
    }
    _read(ahead);
    // Started meanwhile by its own watch ([_startAgain]).
    if (_link != null) return unawaited(link.close());
    _listen(link);
    _state = InboxState.signedOut;
    notifyListeners();
    await _askWhere();
  }

  /// Hears [link], the helper now running, and knows when it ends.
  void _listen(HelperLink link) {
    if (service.sharesPresence) {
      onlineInUplink.removeListener(_sayOnline);
      onlineInUplink.addListener(_sayOnline);
    }
    helperUp();
    _link = link;
    _sub = link.heard.listen(_heard, onDone: () => _ended(link));
  }

  /// Asks the helper just started whether it is signed in, and to whom; [again] where it was started after an end.
  Future<void> _askWhere({bool again = false}) async {
    // Signed out of while no helper was there to hear it: told first.
    if (signOutWaits && !await _signOutAgain()) return;
    try {
      final s = (await _ask('status') as Map?) ?? const {};
      if (s['linked'] == true) {
        _signedIn(s);
      } else if (again) {
        // Not signed in, though it may have been before it ended.
        if (_state == InboxState.ready) _state = InboxState.signedOut;
        if (_error == keepsStopping) _error = null;
        notifyListeners();
      }
      if (s['linked'] == false) await _clearLeft();
    } catch (_) {}
  }

  @override
  Future<LinkAnswer?> ping({bool now = false}) => askLink(_ask, now: now);

  /// Its helper is ended, and started again as one that ended by itself is (lib/inbox/helper_watch.dart). Not while a
  /// Discord voice channel is being heard, whose call would end with it, nor while anything is on its way ([busy]) or a
  /// server is being cloned.
  @override
  Future<bool> reconnect() async {
    final link = _link, cloned = _cloned;
    if (link == null || busy || _voice.hasListener) return false;
    if (cloned != null && DateTime.now().difference(cloned) < const Duration(minutes: 2)) return false;
    _ended(link);
    await letEnd(link.close());
    return true;
  }

  /// When the Discord cloner last asked for something: it asks for a great deal, one thing after another.
  DateTime? _cloned;

  @override
  Future<void> releaseRuntime() async {
    onlineInUplink.removeListener(_sayOnline);
    final link = _link;
    if (link != null) _ended(link);
    helperDone();
    _state = InboxState.unavailable;
    notifyListeners();
    if (link != null) await letEnd(link.close());
  }

  /// The helper ended (a crash, or the system let it go): whatever waited on it fails, and it is started again
  /// (lib/inbox/helper_watch.dart). What it was signed in to still shows meanwhile.
  void _ended(HelperLink link) {
    if (!identical(_link, link) || _disposed) return;
    _link = null;
    unawaited(_sub?.cancel());
    _sub = null;
    final waiting = [..._waiting.values];
    _waiting.clear();
    for (final w in waiting) {
      if (!w.isCompleted) w.completeError(StateError('${service.name} isn\'t running'));
    }
    if (_code != null && _code!.error == null) _codeFailed(_codeStopped);
    _stopped();
  }

  /// Its next start is asked for, and said where it has ended a few times in a row.
  void _stopped() {
    _accessEpoch++;
    sources.gap();
    helperEnded(_startAgain);
    if (troubled) _error = HelperStore.instance.error(service.helper) ?? keepsStopping;
    notifyListeners();
  }

  Future<void> _startAgain(bool Function() wanted) async {
    if (_disposed || _link != null) return;
    final link = await (this.link ?? _process)();
    // Switched off meanwhile, or started by the person.
    if (_disposed || _link != null || !wanted()) return unawaited(link?.close());
    if (link == null) return _stopped();
    _listen(link);
    // Signed out of meanwhile.
    if (_state == InboxState.unavailable) _state = InboxState.signedOut;
    await _askWhere(again: true);
  }

  @override
  String? get helperName => service.helper;

  @override
  Future<bool> keptHere(AppState app) async {
    final dir = Directory(_dir);
    return await dir.exists() && !await dir.list().isEmpty;
  }

  /// The key the helper's session file is sealed with (lib/inbox/helper_start.dart), once it has been started.
  Uint8List? _sealKey;

  /// The helper: beside the app on a computer where this copy carries it (Contents/Helpers on a Mac, the program's
  /// folder on Windows and Linux), else fetched (lib/inbox/helper_store.dart), as it always is on Android.
  /// [ahead] is waited for before it is started ([start]).
  Future<HelperLink?> _process([KeptAhead? ahead]) async {
    String? binary;
    final h = service.helper;
    if (PlatformInfo.isAndroid || PlatformInfo.isMacOS || PlatformInfo.isWindows || PlatformInfo.isLinux) {
      // Beside the app where this copy carries it (and, in a build of one's own, where helperPlace says), else fetched
      // and held to its pin (lib/inbox/helper_store.dart).
      binary = await HelperStore.instance.locate(h, beside: [?helperPlace('$h-sidecar', env: 'GHOST_${h.toUpperCase()}SIDECAR')]);
    }
    if (binary == null || !File(binary).existsSync()) return null;
    await Directory(_dir).create(recursive: true);
    try {
      _sealKey = await HelperSeal.keyFor(service.id, _dir);
      if (ahead != null) await ahead.done;
      return _ProcessLink(await HelperSeal.start(binary, _dir, key: _sealKey), service.id);
    } catch (_) {
      return null;
    }
  }

  /// The sign-in this device holds now, whole, as a synced entry carries it: read back from the helper's own session.json,
  /// so a sign-in made before sign-ins were shared, or whose sharing failed, still reaches the account's other devices
  /// (CurlSync.pull). Null where it is not signed in, or what the helper keeps lacks a cookie the service needs.
  Future<SyncedSignIn?> heldSignIn() async {
    if (_state != InboxState.ready) return null;
    try {
      // A helper of several workspaces keeps a list of sign-ins, one each (Slack's sessions.json).
      final name = await File('$_dir/sessions.json').exists() ? 'sessions.json' : 'session.json';
      final f = File('$_dir/$name');
      if (!await f.exists()) return null;
      final text = HelperSeal.open(await f.readAsBytes(), name: name, key: _sealKey);
      if (text == null) return null;
      final read = jsonDecode(text);
      final all = [for (final one in read is List ? read : [read]) ?_heldOf(one)];
      if (all.isEmpty) return null;
      final first = all.first;
      return SyncedSignIn(first.cookies, agent: first.agent, site: first.site, others: all.sublist(1));
    } catch (_) {
      return null;
    }
  }

  /// One session as the helper keeps it.
  SyncedSignIn? _heldOf(Object? session) {
    // One made here with a code is for this device alone: another signs in with a code of its own.
    if (session is! Map || session['own'] == true) return null;
    // Only the cookies the service takes, as a pasted sign-in shares ([cookiesOf]): a helper may keep more of the site's.
    final named = service.taken;
    final cookies = <String, String>{
      for (final e in ((session['cookies'] as Map?) ?? const {}).entries)
        if ('${e.value}'.isNotEmpty && (named == null || named.contains('${e.key}'))) '${e.key}': '${e.value}',
    };
    final token = session['token'], agent = session['agent'], site = session['platform'];
    if (token is String && token.isNotEmpty) cookies['token'] = token;
    if (cookies.isEmpty || cookiesMissing(cookies, service.needed).isNotEmpty) return null;
    return SyncedSignIn(cookies, agent: agent is String ? agent : '', site: site is String ? site : '');
  }

  // --- signing in ---------------------------------------------------------------------------------------------------

  /// The cookies in what was pasted that this service's helper takes: the needed and the optional ones, or every
  /// cookie where the service names no optional ones (LinkedIn's helper is given the whole site's).
  Map<String, String> cookiesOf(String pasted) {
    final cookies = cookiesIn(pasted, names: service.taken ?? const {});
    // Discord's and Slack's token is not a cookie: it is in the request itself (or in the synced entry, already there).
    if (service.needed.contains('token') && !cookies.containsKey('token')) {
      final token = tokenIn(pasted);
      if (token != null) cookies['token'] = token;
    }
    return cookies;
  }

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
        more: {if (one.agent.isNotEmpty) 'agent': one.agent, if (one.site.isNotEmpty) 'site': one.site},
      );

  /// Signs in with what the service's own page ended with ([HelperService.page]). The helper then goes by the name of the
  /// browser the page was in. More than one workspace may have been signed in to on it, each with a token of its own: each
  /// is signed in here, and one that isn't taken doesn't stop the others.
  Future<bool> signInFromPage(PageSignIn got, {String? passcode}) async {
    final more = <String, Object?>{if (got.agent.isNotEmpty) 'agent': got.agent, 'site': ?service.page?.from};
    if (!service.needed.contains('token')) return _signInWith(got.cookies, passcode: passcode, more: more);
    var any = false;
    String? why;
    for (final token in got.values.values) {
      (await _signInWith({...got.cookies, 'token': token}, more: more)) ? any = true : why = _error;
    }
    if (any && why != null) {
      _error = why;
      notifyListeners();
    }
    return any;
  }

  Future<bool> _signInWith(Map<String, String> cookies, {String? passcode, bool share = true, Map<String, Object?> more = const {}}) async {
    if (_link == null) return false;
    final missing = cookiesMissing(cookies, service.needed);
    final code = passcode?.trim() ?? '';
    if (service.passcode && !RegExp(r'^[0-9]{4}$').hasMatch(code)) {
      _error = 'Enter your 4-digit ${service.name} Chat passcode, the one ${service.name} asks for on its messages page.';
      notifyListeners();
      return false;
    }
    if (missing.isNotEmpty) {
      _error = cookies.isEmpty
          ? 'No ${service.name} cookies in that. Copy ${service.copyFrom} as cURL, and paste all of it.'
          : 'That is missing ${missing.join(', ')}. Make sure you\'re signed in, then copy ${service.copyFrom} again.';
      notifyListeners();
      return false;
    }
    _error = null;
    _busy = true;
    // Another workspace added beside those signed in (lib/inbox/workspaces.dart): they stay signed in meanwhile, and
    // after a failure.
    final adding = service.workspaces && _state == InboxState.ready;
    if (!adding) _state = InboxState.signingIn;
    notifyListeners();
    if (!await _signOutAgain()) {
      _busy = false;
      _error = stillSignedIn;
      _state = InboxState.signedOut;
      notifyListeners();
      return false;
    }
    try {
      final s = (await _ask('sign_in', {'cookies': cookies, if (service.passcode) 'passcode': code, ...more}) as Map?) ?? const {};
      if (adding) {
        _busy = false;
        if (s['team'] is String) _takeWorkspace({'id': s['team'], 'name': s['team_name'] ?? '', 'domain': s['team_domain'] ?? '', 'me': s['me'] ?? '', 'my_name': s['name'] ?? ''});
        unawaited(_readWorkspaces());
        unawaited(_listChats());
        if (share) onShare?.call(service.id, cookies);
        notifyListeners();
        return true;
      }
      _busy = false;
      if (_state != InboxState.ready) _signedIn(s);
      if (share) onShare?.call(service.id, cookies);
      return true;
    } catch (e) {
      _busy = false;
      _error = _words(e);
      if (!adding) _state = InboxState.signedOut;
      notifyListeners();
      return false;
    }
  }

  /// Asks the helper for a code to sign in with ([codeSignIn]), in place of one under way: only after the person has agreed
  /// to the warning. What comes of it is told as it goes, and ends in [state] `ready` or [CodeSignIn.error].
  Future<void> beginCode() async {
    if (_disposed || _state == InboxState.ready) return;
    final mine = ++_codeTry;
    if (_link == null) {
      // Being started again, or not here at all, which has its own words.
      _code = CodeSignIn(error: _state == InboxState.unavailable && _error != null ? _error! : _codeStopped);
      return notifyListeners();
    }
    _error = null;
    _code = const CodeSignIn();
    _state = InboxState.signingIn;
    notifyListeners();
    try {
      if (!await _signOutAgain()) throw StateError(stillSignedIn);
      // Left, or begun anew, while the helper was told of the sign-out before it.
      if (_code == null || mine != _codeTry) return;
      await _ask('link', {'try': mine});
    } catch (e) {
      if (_code != null && mine == _codeTry) _codeFailed(_words(e));
    }
  }

  /// The person left the code's screen. One whose session has just come still signs in: they approved it.
  void endCode() {
    if (_disposed || _code == null) return;
    _code = null;
    if (_state == InboxState.signingIn) {
      _state = _link == null ? InboxState.unavailable : InboxState.signedOut;
      unawaited(_ask('link_cancel').then((_) {}, onError: (Object _) {}));
    }
    notifyListeners();
  }

  String get _codeStopped => 'The part of Uplink that signs in to {name} stopped. Try again.'.tf({'name': service.name});

  void _codeFailed(String why, {bool again = true}) {
    _code = CodeSignIn(error: why, again: again);
    _state = InboxState.signedOut;
    notifyListeners();
  }

  /// What the helper says of a sign-in with a code; nothing where the person has left it.
  void _codeNews(Map<String, Object?> m) {
    final now = _code;
    if (now == null || now.error != null || m['try'] != _codeTry) return;
    if (m['ev'] == 'link_failed') {
      final why = '${m['error'] ?? ''}'.trim();
      return _codeFailed(why.isEmpty ? 'The sign-in did not finish. Try again.'.t : why, again: m['again'] != false);
    }
    _code = switch (m['ev']) {
      'qr' => CodeSignIn(qr: m['url'] as String?),
      'link_scanned' => CodeSignIn(who: '${m['name'] ?? ''}'.trim()),
      'link_agreed' => CodeSignIn(who: now.who, approved: true),
      'link_check' => CodeSignIn(who: now.who, approved: true, check: m['url'] as String?),
      _ => now,
    };
    notifyListeners();
  }

  /// An error as the person is shown it: the helper's own words where it gave them.
  static String _words(Object e) => e is StateError ? e.message : '$e';

  /// Signed in to on another of the account's devices, and only the passcode is missing here (X's, which is never kept, so
  /// it isn't handed on: CurlSync).
  bool get waitsForPasscode => _waitsForPasscode && _state == InboxState.signedOut;
  bool _waitsForPasscode = false;
  set waitsForPasscode(bool waits) {
    if (_waitsForPasscode == waits) return;
    _waitsForPasscode = waits;
    notifyListeners();
  }

  /// Whether the session here is one of this device's own, made with a code: no browser's, and shared with no device.
  bool get ownSession => _ownSession && _state == InboxState.ready;
  bool _ownSession = false;

  /// The helper is signed in (its `status` answer, a `sign_in` answer or a `linked` event): takes whose account it is
  /// and asks for the chats.
  void _signedIn(Map s) {
    if (signOutWaits) {
      unawaited(_signOutAgain());
      return;
    }
    final handle = (s['handle'] as String?)?.trim() ?? '';
    final name = (s['name'] as String?)?.trim() ?? '';
    _account = handle.isNotEmpty ? '@$handle' : (name.isNotEmpty ? name : null);
    _conversationV2 = s['conversation_v2'] == true;
    _threadActions = s['thread_actions'] == true;
    _me = (s['me'] as String?)?.trim();
    _ownSession = s['own'] == true;
    _state = InboxState.ready;
    _error = null;
    _waitsForPasscode = false;
    _code = null;
    if (service.workspaces) {
      for (final w in s['workspaces'] as List? ?? const []) {
        if (w is Map) _takeWorkspace(w);
      }
      unawaited(_readWorkspaces());
    }
    linkFound(s);
    notifyListeners();
    unawaited(_tellOff());
    _sayOnline();
    unawaited(_listChats());
  }

  /// The service's own list of chats, asked for as the helper connects.
  Future<void> _listChats() async {
    try {
      final chats = (await _ask('chats')) as List? ?? const [];
      // One that comes after a sign-out is not taken.
      if (_state != InboxState.ready || signOutWaits) return;
      for (final c in chats) {
        _takeChat((c as Map).cast<String, Object?>());
      }
      _save();
      notifyListeners();
    } catch (_) {}
  }

  /// Told of a service signed out of here, so that the account stops keeping its sign-in (CurlSync.unshare; Matt,
  /// 2026-12-11: signing out removes it from the relay's copy). Null in a test.
  static void Function(String serviceId)? onUnshare;

  /// [shared] false: this device is signed out of the Uplink account, not the person out of the service, so what the
  /// account keeps for its other devices stays.
  /// Tells a helper that came up signed in of a sign-out the one before it did not hear.
  Future<bool> _signOutAgain() => sayOut(() => _ask('unlink'), _letGo);

  @override
  Future<void> signOut({bool shared = true}) async {
    // The sign-in the account keeps is another one, where this device has its own or was only making one.
    if (shared && !ownSession && _code == null) onUnshare?.call(service.id);
    // Where the helper doesn't hear it (it ended, or is stuck), the next one is told ([_signOutAgain]).
    signOutWaits = true;
    if (!await _signOutAgain()) await _letGo();
    _state = _link == null && !helperComing ? InboxState.unavailable : InboxState.signedOut;
    _error = null;
    _save();
    notifyListeners();
  }

  /// Lets go of what is kept of the account here, and the files brought down for it.
  Future<void> _letGo() async {
    _forget();
    // At once, and after a write already begun, which would land on top of it: closed before it is written, the app
    // would find it all again.
    await _writing;
    _save();
    flush();
    await forgetHelperFiles(_dir);
  }

  @override
  Future<void> clearLeft(AppState app) async {
    if (app.choice('inbox_on_$id', '') == 'off') await clearLeftBehind(_dir);
  }

  /// The helper says nobody is signed in: what an earlier sign-out left here goes ([leftBehind]).
  Future<void> _clearLeft() async {
    if (await leftBehind(_dir) && _state == InboxState.signedOut) await _letGo();
  }

  /// Drops everything held of the account in memory, on signing out.
  void _forget() {
    _accessEpoch++;
    _saveGeneration++;
    sources.purge();
    _clearTyping();
    _chats.clear();
    _messages.clear();
    _outgoing.clear();
    _deleted.clear();
    _revokedThreads.clear();
    _threadActions = false;
    _removedTeams.clear();
    _news.clear();
    _retold.clear();
    _arrivedOpen.clear();
    _pages.clear();
    _names.clear();
    _avatars.clear();
    _faceQueue.clear();
    _faceRetry.clear();
    _faceGeneration++;
    _voiceChanged.clear();
    _files.clear();
    _pointers.clear();
    _exhausted.clear();
    _handles.clear();
    _workspaces.clear();
    _channelList.clear();
    _voiceList.clear();
    _presence.clear();
    _knownThen = 0;
    _typing.clear();
    _account = null;
    _me = null;
    touch();
  }

  // --- what the helper says ---------------------------------------------------------------------------------------

  /// One line from the helper: the answer to something asked (it has `ok` and the request's `id`), or an event.
  void _heard(Map<String, Object?> m) {
    final requestId = m['id'];
    if (requestId is num && m.containsKey('ok')) {
      final w = _waiting.remove(requestId.toInt());
      if (w == null) return;
      m['ok'] == true ? w.complete(m['result']) : w.completeError(StateError('${m['error'] ?? '${service.name} did not answer'}'));
      return;
    }
    // Signed out of, and this helper not told yet: nothing it says of the account is taken.
    if (signOutWaits) {
      if (m['ev'] == 'linked') unawaited(_signOutAgain());
      return;
    }
    // A Discord voice channel's call (lib/inbox/discord_voice.dart): what the helper says of it goes to its route.
    final ev = m['ev'];
    if (ev is String && ev.startsWith('voice_')) {
      if (_state == InboxState.ready && (ev == 'voice_avatar' || ev == 'voice_member')) {
        final person = ev == 'voice_avatar' ? m : m['person'];
        if (person is Map && _keepFace(person['id'], person['avatar'])) {
          _save();
          tellAside(notifyListeners);
        }
      }
      if (ev == 'voice_states') _voiceStatesChanged('${m['team'] ?? ''}');
      if (!_voice.isClosed) _voice.add(m);
      return;
    }
    switch (m['ev']) {
      case 'clone_wait':
        _cloneHeard.add(m);
      case 'qr' || 'link_scanned' || 'link_agreed' || 'link_check' || 'link_failed':
        _codeNews(m);
      case 'linked':
        _signedIn(m);
      case 'unlinked':
        // One workspace of several ended: that one goes, the others carry on (lib/inbox/workspaces.dart).
        final team = '${m['team'] ?? ''}';
        if (team.isNotEmpty && _workspaces.length > 1 && _workspaces.containsKey(team)) {
          _dropWorkspace(team);
          _error = (m['error'] as String?)?.trim();
          notifyListeners();
          break;
        }
        _accessEpoch++;
        sources.purge();
        // The service ended the session: what is kept stays to be read, and signing in again carries on.
        final was = _state;
        _account = null;
        _state = InboxState.signedOut;
        final why = (m['error'] as String?)?.trim() ?? '';
        _error = why.isNotEmpty ? why : '${service.name} signed this session out. Sign in again to carry on.';
        notifyListeners();
        // Not where the person signs out here, which the helper may answer with the same words.
        if (was == InboxState.ready && !signOutWaits) _endings.add(this);
      case 'disconnected':
        ConnectionCheck.instance.said(this, false);
      case 'connected':
        ConnectionCheck.instance.said(this, true);
        if (_state == InboxState.ready) unawaited(_tellOff());
        if (_state == InboxState.ready) unawaited(_listChats());
        if (_state == InboxState.ready && service.workspaces) unawaited(_readWorkspaces());
      case 'workspaces':
        // Discord's servers changed (one joined, left or renamed; icons fetched).
        if (_state == InboxState.ready) unawaited(_readWorkspaces());
      case 'muted':
        // What is muted in the service changed (a Discord server or channel muted or unmuted there, or a mute for a
        // while ran out): the chats of it were said again first; the workspaces and the channels listed are read again.
        if (_state == InboxState.ready) unawaited(_mutesChanged(m['team'] is String ? m['team'] as String : null));
      case 'chat':
        _takeChat(m);
        _save();
        tellAside(notifyListeners);
      case 'name':
        if (_takeName(m)) {
          _save();
          tellAside(notifyListeners);
        }
      case 'message':
        if (_take(m)) {
          if ((service.threads || id == 'discord') && !sources.isEmpty) {
            final root = _threadOf(m);
            if (root != null) _observeSource({...m, 'target':root});
            final parent = threadOrigin('${m['chat']}');
            if (parent != null) _observeSource({...m, 'chat':parent.$1, 'target':parent.$2});
          }
          final chat = '${m['chat']}';
          final c = _chats[chat]!;
          final ts = (m['ts'] as num?)?.toInt();
          if (m['mine'] == true) {
            // Nothing to count.
          } else if (id == 'slack' && _inThread(m)) {
            final row = _find(chat, '${m['id']}')!;
            row['unread_reply'] = true;
            _news[chat] = '${m['id']}';
          } else if (chat == _watching) {
            // On screen: not counted, and the service is still to be told it was read ([markRead]; GMFB-62).
            _arrivedOpen.add(chat);
          } else if (ts == null || ts > ((c['read_at'] as int?) ?? 0)) {
            // One from before what was read here, said again by the service, is not unread again (GMFB-62).
            c['unread'] = ((c['unread'] as int?) ?? 0) + 1;
            if (workspaceMessaging) {
              _news[chat] = '${m['id']}';
              if (_mentioned(chat, m)) c['mentions'] = (c['mentions'] as int? ?? 0) + 1;
            }
          }
          _save();
          notifyChat(chat);
        }
      case 'edited':
        final msg = _find('${m['chat']}', '${m['target']}');
        if (msg != null) {
          msg['text'] = m['text'] ?? '';
          msg['edited'] = true;
          msg['entities'] = m['entities'];
          msg['mentions'] = m['mentions'];
          _observeSource(m);
          _save();
          notifyChat(m['chat'].toString());
        }
      case 'cards':
        // An app's cards changed (an alert resolved): the new ones in place of the old.
        final msg = _find('${m['chat']}', '${m['target']}');
        if (msg != null) {
          if (m['media'] is List) msg['media'] = m['media'];
          if (m['cards_only'] == true && m['preview'] is String) msg['text'] = m['preview'];
          final cards = m['cards'] as List? ?? const [];
          if (cards.isEmpty) {
            msg.remove('cards');
          } else {
            msg['cards'] = cards;
          }
          if (m['cards_only'] == true) {
            msg['cards_only'] = true;
          } else {
            msg.remove('cards_only');
          }
          _observeSource(m);
          _save();
          notifyChat(m['chat'].toString());
        }
      case 'reaction':
        _observeSource(m);
        _reaction(m);
      case 'receipt':
        final chat = '${m['chat']}';
        // This account's own, read in the service's own app: the chat is read here too.
        if (selfFor(chat) != null && '${m['from'] ?? ''}' == selfFor(chat)) {
          if (m['thread'] case final String root) {
            _readThread(chat,root,'${m['id']}');
            break;
          }
          final c = _chats[chat];
          if (c != null && (c['unread'] as int? ?? 0) != 0) {
            // A receipt for a previous read can arrive after a newer message.
            if (m['ts'] case final num at when id == 'slack') {
              final latest = _slackLatest(chat);
              if (at < (c['listed_at'] as int? ?? 0) || at < (latest?['ts'] as int? ?? 0)) break;
            }
            c['unread'] = 0;
            c['mentions'] = 0;
            _readTo(chat, c);
            _save();
            notifyChat(chat);
          }
          break;
        }
        // Read up to a message (by its id, or where the service gives only a time, `ts`): every one of this account's
        // own up to it, in time.
        final list = _messages[chat] ?? const <Map<String, Object?>>[];
        final upTo = (_find(chat, '${m['id'] ?? ''}')?['ts'] as int?) ?? (m['ts'] as num?)?.toInt();
        final kind = m['kind'] == 'read' ? 'read' : 'delivered';
        var news = false;
        for (final x in list) {
          if (x['mine'] != true || x['state'] == kind || x['state'] == 'read' || x['state'] == 'sending' || x['state'] == 'failed') continue;
          if (upTo == null ? x['id'] == '${m['id']}' : (x['ts'] as int) <= upTo) {
            x['state'] = kind;
            news = true;
          }
        }
        // Kept, and told to nobody: the screens are given one word, sent, for one brought and one read ([_inboxOf]).
        // Whoever draws either tells the chat of it here (notifyChat).
        if (news) _save();
      case 'deleted':
        final route = ('${m['chat']}', '${m['target']}');
        _deleted.add(route);
        final removed = _find(route.$1, route.$2);
        if (id == 'slack' && removed != null) {
          final parent = _find(route.$1, _threadOf(removed) ?? '');
          if (parent != null && (parent['replies'] as int? ?? 0)>0) parent['replies'] = (parent['replies'] as int)-1;
        }
        _observeSource(m, deleted: true);
        _messages['${m['chat']}']?.removeWhere((x) => x['id'] == '${m['target']}');
        _save();
        notifyChat(m['chat'].toString());
      case 'typing':
        _heardTyping('${m['chat'] ?? ''}', '${m['from'] ?? ''}');
      case 'presence':
        final who = '${m['id'] ?? ''}';
        if (who.isNotEmpty) _hearPresence({who: '${m['presence'] ?? ''}'});
      case 'thread_sync':
        if (id != 'discord') break;
        final team = '${m['team']}';
        final parents = m['parents'] as List? ?? const [];
        final active = m['active'] as List? ?? const [];
        final gone = [for (final e in _chats.entries) if (e.value['thread'] == true && _teamOf(e.key) == team &&
          (parents.isEmpty || parents.contains('${e.value['parent']}'.split(':').last)) && !active.contains(e.key)) e.key];
        for (final chat in gone) { _forgetThread(chat); }
        _channelList.remove(team);
        _save();
        notifyListeners();
      case 'left':
        final chat = '${m['chat'] ?? ''}';
        final c = _chats[chat];
        if (c != null) {
          if (id == 'discord' && c['thread'] == true) {
            _forgetThread(chat);
            _save();
            notifyListeners();
            break;
          }
          c['member'] = false;
          _typing.remove(chat);
          sources.purge(chat: chat);
          _channelList.remove(_teamOf(chat));
          _save();
          notifyListeners();
        }
    }
  }

  void _forgetThread(String chat) {
    _revokedThreads.add(chat);
    _typing.remove(chat);
    _accessEpoch++;
    _channelList.remove(_teamOf(chat));
    _messages.remove(chat);
    _chats.remove(chat);
    _news.remove(chat);
    sources.purge(chat: chat);
  }

  bool canStartThread(String chat, {bool private = false}) {
    if (id != 'discord') return false;
    final ch = channelOf(chat);
    if (ch == null || !ch.member || !ch.canSend || ch.thread || ch.archived) return false;
    return private ? ch.canStartPrivateThread && !ch.announce : ch.canStartThread;
  }

  // A new thread lives under a server channel. Its ID, even for a thread
  // started on a message, is never a DM address or a Slack thread timestamp.
  /// Each network whose service ended its session by itself, as it happens: said by the app's shell.
  static Stream<AccountHelper> get endings => _endings.stream;
  static final _endings = StreamController<AccountHelper>.broadcast();

  static final _discordParent = RegExp(r'^guild:(\d+):(\d+)$');
  static final _discordId = RegExp(r'^\d{1,20}$');
  final _changingThreads = <(int, String, String?)>{};

  InboxWorkspace? discordThreadWorkspace(String parent, int epoch) {
    final ws = workspaceOf(parent);
    final match = _discordParent.firstMatch(parent);
    if (!discordThreadActions ||
        _disposed ||
        state != InboxState.ready ||
        epoch != accessEpoch ||
        ws == null ||
        match == null ||
        match[1] != ws.id ||
        ws.me.isEmpty ||
        ws.me != _me ||
        !ws.connected ||
        !synced(ws.id) ||
        hidden(ws.id) ||
        accessRevoked(parent) ||
        channelOf(parent)?.member == false) {
      return null;
    }
    return ws;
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
    final page = await _ask('archived_threads', {
      'team': ws.id,
      'actor': ws.me,
      'to': parent,
      'private': private,
      if (cursor.isNotEmpty) 'cursor': cursor,
    });
    _threadWorkspace(parent, epoch);
    if (page is! Map || page['threads'] is! List) throw StateError('Discord did not return the archive.');
    final entries = [
      for (final e in (page['threads'] as List).whereType<Map>())
        if (e['kind'] == 'thread' &&
            e['archived'] == true &&
            (e['private'] == true) == private &&
            e['id'] is String &&
            _discordId.hasMatch(e['id'] as String) &&
            'guild:${ws.id}:${e['parent']}' == parent)
          e.cast<String, Object?>(),
    ];
    final next = '${page['next'] ?? ''}';
    if (next.isNotEmpty && next == cursor) throw StateError('Discord returned the same archive page.');
    return (threads: entries, next: next);
  }

  Future<String> startDiscordThread(String parent, String name, {required int epoch, String? message, bool private = false}) async {
    _threadWorkspace(parent, epoch);
    final title = name.trim();
    if (title.isEmpty || title.runes.length > 100 || title.contains(RegExp(r'[\x00-\x1f\x7f-\x9f]'))) {
      throw StateError('Choose a name with 1 to 100 characters on one line.');
    }
    if (!canStartThread(parent, private: private) || (message != null && private) || (message == null && channelOf(parent)?.announce == true)) {
      throw StateError('You cannot start a thread here.');
    }
    checkDestination(parent, message);
    if (message != null && (!_discordId.hasMatch(message) || _find(parent, message) == null)) {
      throw StateError('The original message is unavailable.');
    }
    if (message != null && childThread(parent, message) != null) throw StateError('This message already has a thread.');
    return _changeDiscordThread(parent, epoch, target: message, title: title, private: private);
  }

  Future<String> reopenDiscordThread(String parent, String thread, {required int epoch}) async {
    if (!_discordId.hasMatch(thread)) throw StateError('Invalid thread.');
    return _changeDiscordThread(parent, epoch, target: thread);
  }

  Future<String> _changeDiscordThread(String parent, int epoch, {String? target, String? title, bool private = false}) async {
    final team = _threadWorkspace(parent, epoch);
    final key = (epoch, parent, target);
    if (!_changingThreads.add(key)) throw StateError('A thread request is already in progress.');
    try {
      final op = switch ((title, target)) {
        (null, _) => 'reopen_thread',
        (_, null) => private ? 'start_private_thread' : 'start_thread',
        _ => 'start_message_thread',
      };
      final reply = await _ask(op, {'team': team.id, 'actor': team.me, 'to': parent, 'name': ?title, 'target': ?target});
      _threadWorkspace(parent, epoch);
      final chat = reply is Map && reply['id'] is String ? reply['id'] as String : '';
      final match = _discordParent.firstMatch(chat);
      if (reply is! Map ||
          match == null ||
          match[1] != team.id ||
          (target != null && match[2] != target) ||
          chat == parent ||
          reply['team'] != team.id ||
          reply['parent'] != parent ||
          reply['thread'] != true ||
          reply['archived'] == true ||
          reply['member'] != true ||
          (reply['kind'] != 'channel' && reply['kind'] != 'private') ||
          (title != null && (reply['kind'] == 'private') != private)) {
        throw StateError('Discord did not confirm the thread. Check Threads & forums before trying again.');
      }
      _takeChat(reply.cast<String, Object?>());
      // Keep the parent and other channel-only rows usable until the next refresh.
      final had = _channelList[team.id];
      if (had != null) {
        _channelList[team.id] = (
          list: [
            for (final c in had.list)
              if (c.chatId != chat) c,
            channelOf(chat)!,
          ],
          all: had.all,
          at: DateTime.fromMillisecondsSinceEpoch(0),
        );
      }
      _save();
      notifyListeners();
      return chat;
    } finally {
      _changingThreads.remove(key);
    }
  }

  Future<List<Map<String, Object?>>> threadDirectory(String team) async {
    if (id != 'discord' || !conversationV2 || !synced(team) || hidden(team)) return const [];
    final epoch = accessEpoch;
    final r = await _ask('thread_directory', {'team': team});
    if (_disposed || epoch != accessEpoch || r is! List) return const [];
    return r.whereType<Map>().where((e) => e['id'] is String).map((e) => e.cast<String, Object?>()).toList();
  }

  Future<Map<String, String>> mentionGroups(String team) async {
    if (!workspaceMessaging || !conversationV2 || !synced(team) || hidden(team)) return const {};
    final epoch = accessEpoch;
    final r = await _ask('mention_roles', {'team': team});
    if (_disposed || epoch != accessEpoch || r is! Map) return const {};
    return r.cast<String, String>();
  }

  (String, String)? threadOrigin(String chat) {
    if (id != 'discord') return null;
    final ch = channelOf(chat);
    if (ch == null || !ch.thread || ch.private || !ch.member || ch.archived || channelOf(ch.parent)?.member != true) {
      return null;
    }
    final starter = chat.split(':').last;
    // A public thread in a text channel is only tied to an original when
    // we actually have its starter. Forum posts have no text-channel parent.
    if (_find(ch.parent, starter) == null) return null;
    return (ch.parent, starter);
  }

  String? childThread(String chat, String message) {
    if (id != 'discord') return null;
    final child = 'guild:${_teamOf(chat)}:$message';
    return threadOrigin(child) == (chat, message) ? child : null;
  }

  /// A chat as the service describes it: its title, who is in it, its picture, what is unread.
  void _takeChat(Map<String, Object?> m) {
    final chat = (m['id'] as String?) ?? '';
    if (chat.isEmpty) return;
    if (_removedTeams.contains(_teamOf(chat, m))) return;
    if (_revokedThreads.contains(chat)) {
      if (m['thread'] != true || m['member'] != true) return;
      _revokedThreads.remove(chat);
    }
    final c = _chats.putIfAbsent(chat, () => {'unread': 0, 'last': 0});
    final title = (m['title'] as String?)?.trim() ?? '';
    if (title.isNotEmpty) c['title'] = title;
    if (m.containsKey('group')) c['group'] = m['group'] == true;
    if (m['avatar'] is String && (m['avatar'] as String).isNotEmpty) c['avatar'] = m['avatar'];
    final last = (m['last'] as num?)?.toInt() ?? 0;
    // The newest activity the service itself has named, apart from `last`, which a message sent from here moves by
    // this device's clock.
    final newer = last > (c['listed_at'] as int? ?? 0);
    if (newer) c['listed_at'] = last;
    if (m['unread'] is num && (chat != _watching || id == 'slack')) {
      var unread = (m['unread'] as num).toInt();
      // Read here, and the service says something waits though nothing in the chat is newer than what was read: it
      // stays read, and the service is told again, once (GMFB-62, Matt, Android 0.12.26: "Every time i tab back into
      // the app Facebook messenger messages are getting marked as unread". Back in front the helper connects again
      // and the service's list is taken; its count stood over what was read here, and Messenger's is partly a guess,
      // native/bridges/messenger's unreadOf).
      final readAt = (c['read_at'] as int?) ?? 0;
      if (unread > 0 && last > 0 && last <= readAt) {
        unread = 0;
        if (_retold[chat] != readAt && (id != 'slack' || _slackReadTarget(chat) != null)) {
          _retold[chat] = readAt;
          unawaited(_tellRead(chat));
        }
      }
      c['unread'] = unread;
      // Reconnecting can deliver a new unread count without a message event.
      // Fetch the missing page once for each newer listing of the open chat.
      if (id == 'slack' && newer && unread > 0 && chat == _watching && _slackReadTarget(chat) == null) {
        unawaited(load(chat));
      }
    }
    if (last > ((c['last'] as int?) ?? 0)) c['last'] = last;
    final snippet = (m['snippet'] as String?)?.trim() ?? '';
    if (snippet.isNotEmpty) {
      c['snippet'] = snippet;
      c['snippet_mine'] = m['snippet_mine'] == true;
      c['snippet_at'] = last;
    }
    // What a workspace's chat says of itself (native/bridges/slack/PROTOCOL.md, Workspaces): which workspace, what kind of chat,
    // a channel's name, topic and what it is for, whether this account is in it, and how many times it is named.
    // Discord's say more of a channel (native/bridges/discord/PROTOCOL.md, Servers): its category and place, whether this
    // account may write in it, its slowmode, whether it is muted there.
    for (final k in const ['team', 'kind', 'name', 'topic', 'purpose', 'category', 'category_id', 'parent', 'parent_name']) {
      if (m[k] is String) c[k] = m[k];
    }
    if (m['member'] == false) {
      _typing.remove(chat);
      sources.purge(chat: chat);
    }
    for (final k in const [
      'archived', 'member', 'can_send', 'nsfw', 'announce', 'thread', 'bot',
      'can_start_thread', 'can_start_private_thread', 'can_browse_threads',
    ]) {
      if (m[k] is bool) c[k] = m[k];
    }
    if (service.workspaces && m['muted'] is bool) {
      c['muted_there'] = m['muted'];
      // Muted for a while: until then (Discord's mute for an hour, say). The helper says the chat again as it ends.
      final until = (m['muted_until'] as num?)?.toInt() ?? 0;
      if (until > 0 && m['muted'] == true) {
        c['muted_until'] = until;
      } else {
        c.remove('muted_until');
      }
    }
    for (final k in const ['category_position', 'position', 'slowmode']) {
      if (m[k] is num) c[k] = (m[k] as num).toInt();
    }
    if (m['mentions'] is num && (chat != _watching || id == 'slack')) {
      c['mentions'] = id == 'slack' && c['unread'] == 0 ? 0 : (m['mentions'] as num).toInt();
    }
    final members = <Map<String, Object?>>[];
    for (final p in (m['members'] as List? ?? const [])) {
      if (p is! Map) continue;
      final who = '${p['id'] ?? ''}';
      if (who.isEmpty) continue;
      final name = (p['name'] as String?)?.trim() ?? '';
      if (name.isNotEmpty && name != _names[who]) {
        _names[who] = name;
        touch();
      }
      final handle = _handle(p['handle']);
      if (handle != null) _handles[who] = handle;
      members.add({'id': who, if (name.isNotEmpty) 'name': name, 'handle': ?handle});
    }
    if (members.isNotEmpty) c['members'] = members;
    if (service.workspaces && c['group'] != true && members.length == 1 && m['avatar'] is String && (m['avatar'] as String).isNotEmpty) {
      final who = '${members.single['id']}', face = m['avatar'] as String;
      if (face != _avatars[who]) {
        _avatars[who] = face;
        touch();
      }
    }
    // Last: listeners told of a purge above may have read it half taken.
    touch(chat);
  }

  /// Someone's name, as the helper found it; false where it says nothing new. An empty name never stands in for one.
  bool _takeName(Map m) {
    final who = '${m['id'] ?? ''}';
    if (who.isEmpty) return false;
    var name = (m['name'] as String?)?.trim() ?? '';
    final handle = _handle(m['handle']);
    var news = false;
    if (handle != null) {
      // In no message and no row by itself; it stands in where there is no name at all.
      if (_handles[who] != handle) news = true;
      _handles[who] = handle;
      if (name.isEmpty && !_names.containsKey(who)) name = handle;
    }
    if (name.isNotEmpty && _names[who] != name) {
      _names[who] = name;
      // It may show in any chat.
      touch();
      news = true;
    }
    return _keepFace(who, m['avatar']) || news;
  }

  /// Keeps [photo] as [who]'s face; false where it is none, or the one held. Of what is kept only the row of a chat of
  /// two wears it ([_chatRow]): beside a message a face is asked for as it is drawn ([faceOf]).
  bool _keepFace(Object? who, Object? photo) {
    if (who is! String || who.isEmpty || photo is! String || photo.isEmpty || _avatars[who] == photo) return false;
    _avatars[who] = photo;
    for (final e in _chats.entries) {
      if (_otherIn(e.value) == who) touch(e.key);
    }
    return true;
  }

  /// Who the chat [c] is with where it is one of two, as its service names the people in it.
  static String? _otherIn(Map<String, Object?> c) {
    final members = c['members'] as List? ?? const [];
    return c['group'] != true && members.length == 1 && members.first is Map ? '${(members.first as Map)['id']}' : null;
  }

  /// Keeps [name] for [who], where none is held yet. It may show in any chat, and nobody is told of it.
  void _learnName(String who, String name) {
    if (_names.containsKey(who)) return;
    _names[who] = name;
    touch();
  }

  static int _byTime(Map a, Map b) => (a['ts'] as int).compareTo(b['ts'] as int);

  /// Keeps a message in its chat; false if it was here already.
  bool _take(Map<String, Object?> m, {_HistoryPage? page}) {
    final chat = '${m['chat'] ?? ''}';
    if (chat.isEmpty || accessRevoked(chat)) return false;
    final from = '${m['from'] ?? ''}';
    final name = (m['name'] as String?)?.trim() ?? '';
    if (name.isNotEmpty && m['mine'] != true && from.isNotEmpty) _learnName(from, name);
    final list = _messages.putIfAbsent(chat, () => []);
    final mid = '${m['id'] ?? ''}';
    final ts = (m['ts'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
    if (_deleted.contains((chat,mid))) return false;
    if (mid.isNotEmpty) {
      final had = page == null ? list.where((x) => x['id'] == mid).firstOrNull : page.byId[mid];
      if (had != null) {
        // A later page may contain a richer preview or a resolved alert.
        final media = m['media'];
        final newMedia = id == 'slack' && media is List && media.isNotEmpty && (had['media'] as List? ?? const []).isEmpty;
        if (newMedia) had['media'] = media;
        final newCards = m['cards'] is List && (m['cards'] as List).isNotEmpty &&
            (jsonEncode(had['cards']) != jsonEncode(m['cards']) || had['cards_only'] != m['cards_only']);
        if (newCards) {
          if (m['cards_only'] == true && m['text'] is String) had['text'] = m['text'];
          had['cards'] = m['cards'];
          if (m['cards_only'] == true) {
            had['cards_only'] = true;
          } else {
            had.remove('cards_only');
          }
        }
        final newReactions = _multiReact && page != null && m['reactions'] is List &&
            jsonEncode(had['reactions']) != jsonEncode(m['reactions']);
        if (newReactions) had['reactions'] = m['reactions'];
        var changed = false;
        for (final k in [..._metadata, if (m['edited']==true || m['entities'] is List) 'text', if (m['quote'] is Map) 'quote']) {
          if (m.containsKey(k) && jsonEncode(had[k]) != jsonEncode(m[k])) {
            had[k]=m[k];
            changed=true;
          }
        }
        if (newMedia || newCards || newReactions || changed) {
          if (page == null) {
            _save();
            notifyChat(chat);
          } else {
            page.enriched = true;
          }
        }
        return false;
      }
      // This account's own, sent from here a moment ago and now said back by the service: the one bubble, confirmed.
      // The event can arrive before the send response. Keep its metadata
      // immediately, but wait for the response ID to assign it to a row.
      // Matching on text alone loses identical sends or transformed mentions.
      final sending = _outgoing[chat];
      if (sending != null && m['mine'] == true && (m['media'] as List? ?? const []).isEmpty &&
          sending.pending.any((p) => _threadOf(p) == _threadOf(m) &&
              (page == null || p['text'] == m['text']))) {
        sending.echoes.add(mid);
      }
      if (!workspaceMessaging && m['mine'] == true) {
        final pending = (page?.sending ?? list).where((x) => x['state'] == 'sending' && x['text'] == (m['text'] ?? '')).firstOrNull;
        if (pending != null) {
          page?.byId.remove(pending['id']);
          page?.byId[mid] = pending;
          pending['id'] = mid;
          pending['ts'] = ts;
          pending['state'] = 'sent';
          return true;
        }
      }
    }
    list.add({
      'id': mid.isEmpty ? 'in-$ts' : mid,
      'ts': ts,
      'from': from,
      'mine': m['mine'] == true,
      'text': m['text'] ?? '',
      'media': m['media'] ?? const [],
      'state': m['mine'] == true ? 'sent' : 'received',
      for (final key in _metadata) if (m.containsKey(key)) key:m[key],
      if (m['quote'] is Map) 'quote': m['quote'],
      if (m['cards'] is List && (m['cards'] as List).isNotEmpty) 'cards': m['cards'],
      if (m['cards_only'] == true) 'cards_only': true,
      // The reactions it already has: who → which, or a list of `{"from", "emoji"}` as a helper's history gives them.
      if (m['reactions'] is Map) 'reactions': m['reactions'],
      if (m['reactions'] is List)
        'reactions': _multiReact ? m['reactions'] : {for (final r in m['reactions'] as List) if (r is Map && '${r['emoji'] ?? ''}'.isNotEmpty) '${r['from'] ?? ''}': '${r['emoji']}'},
    });
    if (id == 'slack' && page == null && _threadOf(m) != null) {
      final parent = _find(chat,_threadOf(m)!);
      if (parent != null && ts > (parent['last_reply'] as int? ?? 0)) {
        parent['last_reply'] = ts;
        parent['replies'] = (parent['replies'] as int? ?? 0) + 1;
      }
    }
    if (page != null) {
      page.byId[list.last['id']] = list.last;
    } else if (list.length > 1 && ts < (list[list.length - 2]['ts'] as int)) {
      list.sort(_byTime);
    }
    final c = _chats.putIfAbsent(chat, () => {'unread': 0, 'last': 0});
    if (m.containsKey('group')) c.putIfAbsent('group', () => m['group'] == true);
    // A reply in a thread leaves its channel where it is, as in Slack's own sidebar ([_inThread]).
    if (!_inThread(m) && ts > ((c['last'] as int?) ?? 0)) c['last'] = ts;
    return true;
  }

  Map<String, Object?>? _find(String chatId, String messageId) => (_messages[chatId] ?? const []).where((x) {
    assert(() {
      debugLooked++;
      return true;
    }());
    return x['id'] == messageId;
  }).firstOrNull;

  bool get _multiReact => workspaceMessaging;

  String? selfFor(String chat) {
    final member = id == 'slack' ? workspaceOf(chat)?.me : null;
    return member != null && member.isNotEmpty ? member : _me;
  }

  // Keep the helper's list: one person can react with several emoji. Older caches
  // have only one emoji per sender. Discord also supplies anonymous totals.
  List<Map> _entries(Object? raw) => [
    if (raw is Map) for (final e in raw.entries) {'from': e.key, 'emoji': e.value},
    if (raw is List) ...raw.whereType<Map>(),
  ];

  List<InboxReaction> _reactions(String chat, Map<String, Object?> m) {
    final raw = m['reactions'];
    if (raw == null) return const [];
    if (!_multiReact) return signalReactions(raw as Map?, me: _me);
    final groups = <String, List<Map>>{};
    for (final r in _entries(raw)) {
      final emoji = '${r['emoji'] ?? ''}';
      if (emoji.isNotEmpty) (groups[bareEmoji(emoji)] ??= []).add(r);
    }
    return groups.entries.map((group) {
      final users = <String>{};
      var anonymous = 0;
      final emoji = '${group.value.first['emoji']}';
      var key = emoji;
      for (final r in group.value) {
        final from = '${r['from'] ?? ''}';
        if (from.isNotEmpty) users.add(from);
        if (r['key'] is String) key = r['key'];
        if (r['count'] is int) anonymous += (r['count'] as int) - (from.isEmpty ? 0 : 1);
      }
      return InboxReaction(
        emoji: emoji, count: users.length + anonymous, mine: users.contains(selfFor(chat)),
        loadNames: () => _reactors(chat, '${m['id']}', key, users),
      );
    }).toList();
  }

  Future<List<String>> _reactors(String chat, String message, String key, Set<String> users) async {
    final generation = _faceGeneration;
    final team = _teamOf(chat);
    bool active() => !_disposed && generation == _faceGeneration && !_off.contains(team);
    if (!active()) return const [];
    final me = selfFor(chat);
    final people = {for (final user in users) user: _names[user] ?? ''};
    if (_state == InboxState.ready) {
      if (id == 'discord') {
        try {
          final result = await _ask('reactors', {'to': chat, 'target': message, 'emoji': key});
          if (result is List) {
            for (final p in result.whereType<Map>()) {
              if (p['id'] is String && p['name'] is String) people[p['id']] = p['name'];
            }
          }
        } catch (_) { /* Older helpers only know live reactions. */ }
      } else {
        // Slack usually sends names alongside history. Resolve missing ones only on hover.
        await Future.wait(users.where((u) => u != me && people[u]!.isEmpty).take(12).map((u) async {
          try {
            final p = await _ask('who', {'who': u, 'team': ?team});
            if (active() && p is Map && p['id'] == u && p['name'] is String) {
              people[u] = _names[u] = p['name'];
              touch();
            }
          } catch (_) { /* Keep the other names. */ }
        }));
      }
    }
    if (!active()) return const [];
    return [
      if (people.containsKey(me)) 'You'.t,
      for (final e in people.entries) if (e.key != me && e.value.isNotEmpty) e.value,
    ];
  }

  void _reaction(Map<String, Object?> m) {
    final msg = _find('${m['chat']}', '${m['target']}');
    if (msg == null) return;
    final from = '${m['from'] ?? ''}';
    if (_multiReact) {
      final entries = _entries(msg['reactions']);
      final emoji = m['emoji'];
      if (emoji is! String || emoji.isEmpty || from.isEmpty) return;
      // What is given here is said again by the network, which may write the same emoji otherwise ([bareEmoji]).
      final bare = bareEmoji(emoji);
      bool same(Map e) => bareEmoji('${e['emoji']}') == bare;
      final i = entries.indexWhere((e) => e['from'] == from && same(e));
      if (m['remove'] == true) {
        if (i < 0 && from == selfFor('${m['chat']}')) return; // Echo of a local removal.
        // A Discord history row can represent both me and unnamed people.
        final index = i >= 0 ? i : entries.indexWhere((e) => same(e) &&
            (e['count'] ?? 0) > (e['from'] == '' ? 0 : 1));
        if (index < 0) return;
        final row = entries[index];
        if ((row['count'] ?? 1) > 1) {
          entries[index] = {...row, 'count': row['count'] - 1, if (i >= 0) 'from': ''};
        } else {
          entries.removeAt(index);
        }
        // One kept from before may be here in both writings.
        entries.removeWhere((e) => e['from'] == from && same(e));
      } else if (i < 0) {
        entries.add({'from': from, 'emoji': emoji, if (m['key'] != null) 'key': m['key']});
      }
      msg['reactions'] = entries;
    } else {
      final reactions = Map<String, Object?>.from(msg['reactions'] as Map? ?? const {});
      if (m['remove'] == true || '${m['emoji'] ?? ''}'.isEmpty) {
        reactions.remove(from);
      } else {
        reactions[from] = '${m['emoji']}';
      }
      msg['reactions'] = reactions;
    }
    _save();
    notifyChat(m['chat'].toString());
  }

  // --- people to start a chat with (GMFB-61) ----------------------------------------------------------------------

  static String? _handle(Object? value) {
    if (value is! String || value.trim().isEmpty) return null;
    final handle = value.trim();
    return handle.startsWith('@') ? handle : '@$handle';
  }

  // Slack user IDs can occur in different workspaces. Discord DMs, on the
  // other hand, belong to the account even if several servers know a member.
  // Keep unavailable routes as null so a roster cannot reintroduce them.
  Map<(String?, String), String?> get _direct {
    final hidden = hiddenFromDirectory;
    final out = <(String?, String), String?>{};
    for (final e in _chats.entries) {
      if (e.value['group'] == true) continue;
      final members = e.value['members'] as List? ?? const [];
      if (members.length != 1 || members.first is! Map) continue;
      final who = '${(members.first as Map)['id'] ?? ''}';
      final team = service.id == 'slack' && _workspaces.isNotEmpty ? _teamOf(e.key, e.value) : null;
      if (team != null && !_workspaces.containsKey(team)) continue;
      if (who.isEmpty || who == (_workspaces[team]?.me ?? _me) || who == _me) continue;
      final key = (team, who);
      if (hidden.contains(e.key) || hidden.contains(who)) {
        out[key] = null;
      } else {
        out.putIfAbsent(key, () => e.key);
      }
    }
    return out;
  }

  @override
  List<InboxContact> get directory {
    if (_state != InboxState.ready) return const [];
    final out = <InboxContact>[];
    for (final entry in _direct.entries) {
      final chat = entry.value;
      if (chat == null) continue;
      final (team, who) = entry.key;
      final c = _chats[chat]!;
      final member = (c['members'] as List).single as Map;
      out.add(InboxContact(
        network: id, id: who,
        name: (team == null ? null : member['name'] as String?) ?? _names[who] ?? _titleOf(chat, c),
        avatar: _avatars[who] ?? c['avatar'] as String?,
        handle: _handles[who] ?? _handle(member['handle']),
        workspace: team, workspaceName: _workspaces[team]?.name,
      ));
    }
    return out;
  }

  @override
  String? get lookupHint => switch (id) {
    'twitter' || 'instagram' => 'Name or @username',
    'messenger' => 'Search for a person by name',
    'slack' when workspaces.isNotEmpty => 'Workspace member or full email address',
    'discord' when workspaces.isNotEmpty => 'Choose a synced server to search',
    _ => null,
  };

  @override
  Map<String, String> get lookupScopes => service.workspaces ? {for (final w in workspaces) w.id: w.name} : const {};

  @override
  Future<List<InboxContact>> lookupPeople(String query, {String? scope}) async {
    final q = query.trim().replaceFirst(RegExp('^@'), '');
    if (_state != InboxState.ready || lookupHint == null || !acceptsLookup(q)) return const [];
    final discord = id == 'discord';
    final slack = id == 'slack';
    if (service.workspaces && !lookupScopes.containsKey(scope)) return const [];
    final generation = _faceGeneration;
    final result = await _ask(discord ? 'people' : 'lookup', {'query': q, if (service.workspaces) 'team': scope});
    if (_disposed || _state != InboxState.ready || generation != _faceGeneration) return const [];
    if (service.workspaces && !lookupScopes.containsKey(scope)) return const [];
    final team = slack ? scope : null;
    final routes = _direct;
    return [
      for (final c in lookupResults(result, self: _me))
        if (c.id != _workspaces[team]?.me && (!routes.containsKey((team, c.id)) || routes[(team, c.id)] != null))
          if (team == null) c else InboxContact(network: id, id: c.id, name: c.name, handle: c.handle,
              workspace: team, workspaceName: _workspaces[team]?.name, fromLookup: true),
    ];
  }

  /// Search each Slack roster separately. Discord's contacts op searches
  /// members already known to the helper without sending the query to servers.
  /// Results are scoped to this request, never added to the trusted contacts.
  @override
  Future<List<InboxContact>> findPeople(String query) async {
    final q = query.trim();
    if (q.isEmpty || _state != InboxState.ready) return const [];
    if (!service.people || q == '@') return super.findPeople(q);
    final generation = _faceGeneration;
    final teams = workspaces;
    final discord = service.id == 'discord';
    Future<List<InboxContact>> lookup(String? team) async {
      try {
        final result = discord
            ? await _ask('contacts', {'query': q, 'teams': [for (final w in teams) w.id]})
            : await _ask('people', {'query': q, 'team': ?team});
        final found = <InboxContact>[];
        for (final p in result as List? ?? const []) {
          if (p is! Map || p['bot'] == true) continue;
          final who = '${p['id'] ?? ''}';
          final name = '${p['name'] ?? ''}'.trim();
          if (who.isEmpty || name.isEmpty || who == _me || who == _workspaces[team]?.me) continue;
          final c = InboxContact(
            network: id, id: who, name: name, handle: _handle(p['handle']),
            avatar: p['avatar'] is String && p['avatar'] != '' ? p['avatar'] as String : _avatars[who],
            workspace: team, workspaceName: _workspaces[team]?.name,
          );
          if (contactAnswers(c, q)) found.add(c);
        }
        return found;
      } catch (_) {
        // Older helper, or a single workspace offline. Direct chats still work.
        return const [];
      }
    }

    final lists = await Future.wait([
      if (discord || teams.isEmpty) lookup(null)
      else for (final w in teams) lookup(w.id).timeout(const Duration(seconds: 6), onTimeout: () => const []),
    ]);
    if (_disposed || _state != InboxState.ready || generation != _faceGeneration) return const [];
    final routes = _direct;
    final hidden = hiddenFromDirectory;
    final matches = {for (final c in directory) if (contactAnswers(c, q)) c.key: c};
    for (final c in lists.expand((list) => list)) {
      final route = (c.workspace, c.id);
      if (hidden.contains(c.id) || (routes.containsKey(route) && routes[route] == null)) continue;
      if (c.workspace != null && !_workspaces.containsKey(c.workspace)) continue;
      matches[c.key] = c;
    }
    return matches.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  @override
  Future<String?> chatWith(InboxContact contact) async {
    if (_state != InboxState.ready || contact.network != id || hiddenFromDirectory.contains(contact.id)) return null;
    final team = contact.workspace;
    if (team != null && !_workspaces.containsKey(team)) return null;
    final routes = _direct;
    final key = (team, contact.id);
    if (routes.containsKey(key)) return routes[key];
    if (!service.people && (!contact.fromLookup || lookupHint == null)) return null;
    final generation = _faceGeneration;
    final r = await _ask('open', {'who': contact.id, 'team': ?team});
    final chat = r is Map ? '${r['id'] ?? ''}' : '';
    if (chat.isEmpty || _disposed || generation != _faceGeneration || _state != InboxState.ready || hiddenFromDirectory.contains(chat)) return null;
    if (contact.name.isNotEmpty) _learnName(chat, contact.name);
    return chat;
  }

  // --- sending ------------------------------------------------------------------------------------------------------

  @override
  bool get canReact => true;

  @override
  Future<void> react(String chatId, String messageId, String emoji, {bool remove = false}) async {
    if (_state != InboxState.ready) throw StateError('${service.name} isn\'t connected');
    await _ask('react', {'to': chatId, 'target': messageId, 'emoji': emoji, 'remove': remove});
    _reaction({'chat': chatId, 'target': messageId, 'from': selfFor(chatId) ?? '', 'emoji': emoji, 'remove': remove});
  }

  @override
  bool get canReply => true;

  @override
  Future<void> reply(String chatId, String messageId, String text) async {
    await _send(chatId, text, quote: _quoteFor(chatId, messageId));
  }

  void checkDestination(String chat, [String? target]) {
    final c = _chats[chat];
    final team = _teamOf(chat);
    final channel = workspaceMessaging ? channelOf(chat) : null;
    if (_state != InboxState.ready ||
        _disposed ||
        accessRevoked(chat) ||
        (workspaceMessaging &&
            (team != null && !synced(team) ||
                channel?.member == false ||
                channel?.canSend == false ||
                channel?.archived == true ||
                c?['can_send'] == false ||
                c?['archived'] == true ||
                c?['member'] == false ||
                team != null && _workspaces.isNotEmpty && workspaceOf(chat)?.connected != true))) {
      throw StateError('The original conversation is unavailable');
    }
    if (target != null && (target.isEmpty || target.startsWith('local-') || target.startsWith('in-') || _deleted.contains((chat, target)))) {
      throw StateError('The original message is unavailable');
    }
  }

  /// Take a Slack child's root at selection time, even in a linked conversation.
  String replyTarget(String chat, String message) {
    final row = service.threads ? _find(chat, message) : null;
    return row == null ? message : _threadOf(row) ?? message;
  }

  bool messageDeleted(String chat, String message) => _deleted.contains((chat, message));
  bool accessRevoked(String chat) => _revokedThreads.contains(chat) || _removedTeams.contains(_teamOf(chat));

  Map<String, Object?> _quoteFor(String chat, String target) {
    checkDestination(chat, target);
    final root = replyTarget(chat, target);
    checkDestination(chat, root);
    final m = _find(chat, root);
    if (m == null && !workspaceMessaging && !service.threads) throw StateError('The original message is unavailable');
    return {
      'id': root,
      if (m != null) ...{'text': '${m['text'] ?? ''}', 'author': m['mine'] == true ? selfFor(chat) : m['from'], 'ts': m['ts']},
    };
  }

  @override
  bool get canSendFilesInThreads => id == 'slack';

  @override
  Future<void> sendFilesInThread(String chatId, String rootId, List<String> paths, {String caption = ''}) async {
    if (!canSendFilesInThreads) throw UnsupportedError('Files are unavailable in this thread');
    await sendFiles(chatId, paths, caption: caption, target: rootId);
  }

  @override
  Future<void> send(String chatId, String text) => _send(chatId, text);

  /// Sends text: its bubble is shown at once as "sending", then takes the service's id and time, or is marked failed.
  Future<void> compose(
    String chat,
    String text, {
    String? target,
    List<Map<String, Object>> entities = const [],
    bool notify = false,
    bool broadcast = false,
  }) async {
    checkDestination(chat, target);
    if (!conversationV2 && (entities.isNotEmpty || broadcast || notify)) throw UnsupportedError('Update the helper to send this message');
    if (broadcast && (id != 'slack' || target == null || channelOf(chat) == null)) throw StateError('This thread cannot be shared to a channel');
    await _send(chat, text, quote: target == null ? null : _quoteFor(chat, target), entities: entities, notify: notify, broadcast: broadcast);
  }

  Map<String, Object> _options(List<Map<String, Object>> entities, bool notify, bool broadcast) => {
    if (id == 'slack') 'paged': true,
    if (entities.isNotEmpty) 'entities': entities,
    if (notify && id == 'discord') 'notify_author': true,
    if (broadcast) 'broadcast': true,
  };

  final _outgoing = <String, ({Set<Map<String, Object?>> pending, Set<String> echoes})>{};

  Future<void> _send(
    String chatId,
    String text, {
    Map<String, Object?>? quote,
    List<Map<String, Object>> entities = const [],
    bool notify = false,
    bool broadcast = false,
  }) async {
    text = text.trim();
    if (text.isEmpty || _state != InboxState.ready) {
      sendFailed();
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final epoch = accessEpoch;
    final options = _options(entities, notify, broadcast);
    final local = <String, Object?>{
      ...options,
      'id': 'local-$now-${++_request}',
      'ts': now,
      'from': selfFor(chatId) ?? '',
      'mine': true,
      'text': text,
      'media': const [],
      'state': 'sending',
      'quote': ?quote,
    };
    local['local_id'] = local['id'];
    final sending = workspaceMessaging ? _outgoing.putIfAbsent(chatId, () => (pending: {}, echoes: {})) : null;
    sending?.pending.add(local);
    _messages.putIfAbsent(chatId, () => []).add(local);
    final c = _chats.putIfAbsent(chatId, () => {'unread': 0, 'last': 0});
    if (!_inThread(local)) c['last'] = now;
    notifyChat(chatId);
    try {
      final r = (await _ask('send', {'to': chatId, 'text': text, 'quote': ?quote, ...options}) as Map?) ?? const {};
      if (_disposed || epoch != accessEpoch || _messages[chatId] == null) return;
      // Said back by the service already (its `message` event came first): that took this bubble's place.
      if (local['state'] == 'sending') {
        final sent = '${r['id'] ?? ''}';
        final echo = sent.isEmpty ? null : _find(chatId, sent);
        if (echo != null && !identical(echo, local)) {
          local.addAll(echo);
          _messages[chatId]!.remove(echo);
          sending?.echoes.remove(sent);
        }
        if (sent.isNotEmpty) local['id'] = sent;
        local['ts'] = (r['ts'] as num?)?.toInt() ?? local['ts'];
        local['state'] = 'sent';
      }
      if (workspaceMessaging) _messages[chatId]?.sort(_byTime);
      _error = null;
    } catch (e) {
      sendFailed();
      local['state'] = 'failed';
      _error = _words(e);
    } finally {
      if (sending != null && identical(sending, _outgoing[chatId])) {
        sending.pending.remove(local);
        if (sending.pending.isEmpty) _outgoing.remove(chatId);
        // What came back for it was left out until now; where it is given up on (above), nobody is told.
        touch(chatId);
      }
    }
    _save();
    notifyChat(chatId);
  }

  @override
  bool get canSendFiles => true;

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
    if (_state != InboxState.ready) {
      sendFailed();
      return;
    }
    final epoch = accessEpoch;
    final destination = target == null ? null : replyTarget(chatId, target);
    if (target != null && !workspaceMessaging) throw UnsupportedError('Files are unavailable for this reply');
    for (final (i, path) in paths.indexed) {
      verify?.call();
      if (epoch != accessEpoch) throw StateError('Account changed');
      if (!conversationV2 && (notify || entities.isNotEmpty)) throw UnsupportedError('Update the helper to send this attachment');
      if (workspaceMessaging) checkDestination(chatId, target);
      final quote = destination == null ? null : _quoteFor(chatId, destination);
      final ext = path.split('.').last.toLowerCase();
      final mime =
          const {
            'jpg': 'image/jpeg',
            'jpeg': 'image/jpeg',
            'png': 'image/png',
            'gif': 'image/gif',
            'webp': 'image/webp',
            'heic': 'image/heic',
            'mp4': 'video/mp4',
            'mov': 'video/quicktime',
            'm4a': 'audio/mp4',
            'mp3': 'audio/mpeg',
            'ogg': 'audio/ogg',
            'pdf': 'application/pdf',
          }[ext] ??
          'application/octet-stream';
      final text = i == paths.length - 1 ? caption : '';
      try {
        final name = path.split(PlatformInfo.pathSeparator).last;
        final options = _options(text.isEmpty ? const [] : entities, notify && i == 0, false);
        final r =
            (await _ask('send_media', {...options, 'to': chatId, 'path': path, 'mime': mime, 'name': name, 'text': text, 'quote': ?quote})
                as Map?) ??
            const {};
        acceptedFile?.call();
        if (_disposed || epoch != accessEpoch) {
          if (i + 1 < paths.length) throw StateError('Account changed before all files were sent');
          return;
        }
        // A Slack upload can succeed before its message id is known. Wait for the echo.
        if (id == 'slack' && '${r['id'] ?? ''}'.isEmpty) continue;
        final ts = (r['ts'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
        final mid = '${r['id'] ?? 'local-$ts-$i'}';
        if (_find(chatId, mid) == null) {
          // What was sent is kept for its bubble: a copy in this network's own folder.
          final kept = await _keepSent(path, ts, i, name);
          if (_disposed || epoch != accessEpoch || _find(chatId, mid) != null) continue;
          final pointer = {'local': kept};
          _messages.putIfAbsent(chatId, () => []).add({
            ...options,
            'id': mid,
            'ts': ts,
            'from': selfFor(chatId) ?? '',
            'quote': ?quote,
            'mine': true,
            'text': text,
            'media': [
              {'local': kept, 'mime': mime, 'name': name, 'pointer': pointer, if (sticker) 'sticker': true},
            ],
            'state': 'sent',
          });
          _files[jsonEncode(pointer).hashCode & 0x3fffffff] = kept;
        }
        if (!service.threads || quote == null) _chats.putIfAbsent(chatId, () => {'unread': 0, 'last': 0})['last'] = ts;
        touch(chatId);
        _error = null;
      } catch (e) {
        // The helper's own words: "Instagram files can't be sent from here yet".
        _error = _words(e);
        notifyListeners();
        rethrow;
      }
    }
    _save();
    // In this chat alone ([touch], above).
    tellAside(notifyListeners);
  }

  /// Copies a file that was sent into this network's folder; the path of the copy, or [path] itself if it could not be.

  Future<String> _keepSent(String path, int ts, int i, String name) async {
    try {
      final ext = keptEnding(name);
      final kept = '$_dir/files/sent-$ts-$i$ext';
      await Directory('$_dir/files').create(recursive: true);
      await File(path).copy(kept);
      return kept;
    } catch (_) {
      return path;
    }
  }

  // --- the chats and their messages, as the screens have them -----------------------------------------------------

  /// What a chat is called: the service's title for it; else the other person's name; else plainly what it is. Never
  /// an id.
  String _titleOf(String chat, Map<String, Object?> c) {
    final title = (c['title'] as String?)?.trim() ?? '';
    if (title.isNotEmpty) return title;
    final others = [
      for (final p in (c['members'] as List? ?? const []))
        if (p is Map && (_names['${p['id']}']?.isNotEmpty ?? false)) _names['${p['id']}']!,
    ];
    if (others.isNotEmpty) return others.join(', ');
    final direct = _names[chat];
    if (direct != null && direct.isNotEmpty) return direct;
    return c['group'] == true ? '${service.name} group' : '${service.name} chat';
  }

  @override
  InboxChat? chatById(String chatId) {
    final c = _chats[chatId];
    if (c == null || (service.workspaces && _off.contains(_teamOf(chatId, c)))) return null;
    return _rowOf(chatId, c);
  }

  /// [chatId]'s row, kept until something it is made from changes, or its mute runs out, which nothing tells of.
  InboxChat _rowOf(String chatId, Map<String, Object?> c) =>
      keptRow(chatId, () => _chatRow(chatId, c), holds: (row) => row.muted == _mutedThere(chatId, c));

  /// How many chat rows have been made ([_chatRow]), counted in a test (test/plugins/perf_audit6_networks_test.dart).
  @visibleForTesting
  static int debugChatRows = 0;

  /// How many kept messages have been made into the screens' own ([_inboxOf]), and how many were looked at to find one
  /// by its id, counted in a test (test/inbox/perf_audit6_inboxcore_test.dart).
  @visibleForTesting
  static int debugMade = 0, debugLooked = 0;

  InboxChat _chatRow(String chatId, Map<String, Object?> c) {
    assert(() {
      debugChatRows++;
      return true;
    }());
    final msgs = _messages[chatId] ?? const <Map<String, Object?>>[];
    // Where the service keeps threads, the chat's row is its own messages: a reply in a thread is neither its newest
    // words nor its time. Its time is its newest message of its own, or the newest the service named.
    final last = service.threads ? msgs.reversed.where((m) => !_inThread(m)).firstOrNull : msgs.lastOrNull;
    // The newest words: the last message kept, unless the service's own line for the chat is newer.
    final lastAt = (last?['ts'] as int?) ?? 0;
    final fromService = ((c['snippet_at'] as int?) ?? 0) > lastAt && '${c['snippet'] ?? ''}'.isNotEmpty;
    return InboxChat(
      network: id,
      id: chatId,
      title: _titleOf(chatId, c),
      date: DateTime.fromMillisecondsSinceEpoch(_rowAt(c, last)),
      snippet: fromService ? '${c['snippet']}' : (last == null ? '${c['snippet'] ?? ''}' : _snippet(last)),
      unread: (c['unread'] as int? ?? 0) + _unreadReplies(chatId).length,
      group: c['group'] == true,
      avatar: _avatars[_otherIn(c)] ?? (c['avatar'] as String?),
      lastFromMe: fromService || last == null ? c['snippet_mine'] == true : last['mine'] == true,
      // Muted in the service (a Discord channel, its category or its server muted there): no notification from
      // Uplink, nothing counted on the rail.
      muted: _mutedThere(chatId, c),
    );
  }

  @override
  List<InboxChat> get chats {
    // Read the workspace preference once for the whole list.
    final off = service.workspaces ? _off : const <String>{};
    final out = <InboxChat>[
      for (final e in _chats.entries)
        if (off.isEmpty || !off.contains(_teamOf(e.key, e.value))) _rowOf(e.key, e.value),
    ];
    out.sort((a, b) => b.date.compareTo(a.date));
    return out;
  }

  @override
  String? faceOf(String user) => _avatars[user];

  // Only ask for missing photos of people actually on screen. The helper
  // returns a cached file path, never a request for Flutter to authenticate.
  final _faceQueue = <String, String?>{};
  final _faceRetry = <String, DateTime>{};
  int _faceReads = 0, _faceGeneration = 0;

  void requestChatFace(String chat) {
    final c = _chats[chat];
    final members = c?['members'];
    if (c?['group'] != true && members is List && members.length == 1 && members.first is Map) {
      requestFace('${members.first['id'] ?? ''}', chat: chat);
    }
  }

  void requestFace(String who, {String? chat, String? workspace}) {
    if (_disposed || _state != InboxState.ready || (id != 'slack' && id != 'discord') || who.isEmpty || _avatars.containsKey(who)) return;
    final team = workspace ?? (chat == null ? null : _teamOf(chat));
    if (team != null && _off.contains(team)) return;
    final now = DateTime.now();
    if (_faceRetry[who]?.isAfter(now) == true || _faceQueue.containsKey(who)) return;
    _faceQueue[who] = team;
    _readFaces();
  }

  void _readFaces() {
    while (!_disposed && _state == InboxState.ready && _faceReads < 4 && _faceQueue.isNotEmpty) {
      final who = _faceQueue.keys.first;
      final team = _faceQueue.remove(who);
      if (_avatars.containsKey(who) || _off.contains(team)) continue;
      final generation = _faceGeneration;
      _faceRetry[who] = DateTime.now().add(const Duration(minutes: 5));
      _faceReads++;
      unawaited(() async {
        try {
          final result = await _ask('who', {'who': who, 'team': ?team});
          if (_disposed || _state != InboxState.ready || generation != _faceGeneration || _off.contains(team)) return;
          if (result is! Map || result['id'] != who || _avatars.containsKey(who)) return;
          if (!_keepFace(who, result['avatar'])) return;
          _faceRetry.remove(who);
          _save();
          tellAside(notifyListeners);
        } catch (_) {
          // Leave initials in place until a later attempt.
        } finally {
          _faceReads--;
          _readFaces();
        }
      }());
    }
  }

  /// A message as one line of the chat list: its words, or what kind of thing its first attachment is.
  static String _snippet(Map<String, Object?> m) {
    final text = '${m['text'] ?? ''}'.trim();
    if (text.isNotEmpty) return text;
    final media = (m['media'] as List?) ?? const [];
    if (media.isEmpty) return '';
    final mime = '${(media.first as Map)['mime'] ?? ''}';
    return mime.startsWith('image/') ? 'Photo' : mime.startsWith('video/') ? 'Video' : mime.startsWith('audio/') ? 'Voice message' : 'File';
  }

  @override
  List<InboxMessage> messagesOf(String chatId) => keptMessages(chatId, () {
    final held = _messages[chatId] ?? const <Map<String, Object?>>[];
    final echoes = _outgoing[chatId]?.echoes;
    // By id, for what is quoted: made once for all of them, where one quotes another. The first of an id, as [_find].
    Map<Object?, Map<String, Object?>>? byId;
    Map<String, Object?>? find(String id) {
      assert(() {
        if (byId == null) debugLooked += held.length;
        return true;
      }());
      return (byId ??= {for (final m in held.reversed) m['id']: m})[id];
    }

    return [
      for (final m in held)
        if (echoes?.contains(m['id']) != true) _inboxOf(chatId, m, find),
    ];
  });

  Iterable<Map<String, Object?>> _unreadReplies(String chat) =>
      id != 'slack' ? const [] : (_messages[chat] ?? const <Map<String, Object?>>[]).where((m) => m['unread_reply'] == true);

  bool _mentioned(String chat, Map m) {
    final me = selfFor(chat);
    return me != null &&
        ((m['mentions'] as List?)?.contains(me) == true || (m['entities'] as List? ?? const []).whereType<Map>().any((x) => x['user'] == me));
  }

  static List<InboxMention> _entities(Map m) {
    final text = '${m['text'] ?? ''}';
    final out = <InboxMention>[];
    var end = 0;
    for (final e in (m['entities'] as List? ?? const []).whereType<Map>()) {
      final start = e['start'], length = e['length'], user = e['user'];
      if (start is! int ||
          length is! int ||
          user is! String ||
          user.isEmpty ||
          start < end ||
          length < 2 ||
          start + length > text.length ||
          !['@', '#'].contains(text[start])) {
        continue;
      }
      out.add(InboxMention(start: start, length: length, user: user));
      end = start + length;
    }
    return out;
  }

  /// A message kept here as the screens have it. [find] finds another of [chatId]'s by its id, where many are made.
  InboxMessage _inboxOf(String chatId, Map<String, Object?> m, [Map<String, Object?>? Function(String id)? find]) {
    assert(() {
      debugMade++;
      return true;
    }());
    final quoted = _quoted(chatId, m['quote'], find);
    return InboxMessage(
            localId: m['local_id'] as String?,
            id: '${m['id']}',
            text: '${m['text'] ?? ''}',
            date: DateTime.fromMillisecondsSinceEpoch(m['ts'] as int),
            mine: m['mine'] == true,
            sender: m['mine'] == true ? '' : (_names['${m['from']}'] ?? ''),
            senderId: '${m['from'] ?? ''}',
            state: switch (m['state']) { 'sending' => 'sending', 'failed' => 'failed', _ => 'sent' },
            media: [for (final a in (m['media'] as List? ?? const [])) _media(a as Map)],
            reactions: _reactions(chatId, m),
            replyTo: (m['quote'] as Map?)?['id']?.toString(),
            replyText: quoted?.text,
            replySender: quoted?.sender,
            edited: m['edited'] == true,
            pinned: m['pinned'] == true,
            broadcast: m['broadcast'] == true,
            unreadReply: m['unread_reply'] == true,
            mentioned: workspaceMessaging && _mentioned(chatId,m),
            mentions: _entities(m),
            replyAuthor: (m['quote'] as Map?)?['from']?.toString(),
            replyCount: m['replies'] as int? ?? 0,
            replyUsers: (m['reply_users'] as List? ?? const []).whereType<String>().toList(),
            lastReply: m['last_reply'] is int ? DateTime.fromMillisecondsSinceEpoch(m['last_reply'] as int) : null,
            // Where the service keeps threads, what a message quotes is the thread it is in (HelperService.threads).
            thread: service.threads ? _threadOf(m) : null,
            cards: InboxCard.listOf(m['cards']),
            cardsOnly: m['cards_only'] == true,
          );
  }

  /// A message as a helper's list gives it (`pins`, `search`, `thread`), as the screens have it, kept nowhere.
  InboxMessage _foundOf(String chatId, Map m) {
    final from = '${m['from'] ?? ''}';
    final name = (m['name'] as String?)?.trim() ?? '';
    if (name.isNotEmpty && from.isNotEmpty) _learnName(from, name);
    return _inboxOf(chatId, {
      'id': '${m['id'] ?? ''}',
      'ts': (m['ts'] as num?)?.toInt() ?? 0,
      'from': from,
      'mine': m['mine'] == true || (from.isNotEmpty && from == selfFor(chatId)),
      'text': m['text'] ?? '',
      'media': m['media'] ?? const [],
      'state': 'received',
      for (final key in _metadata) if (m.containsKey(key)) key:m[key],
      if (m['quote'] is Map) 'quote': m['quote'],

      if (m['cards'] is List) 'cards': m['cards'],
      if (m['cards_only'] == true) 'cards_only': true,
      if (m['reactions'] is List)
        'reactions': _multiReact ? m['reactions'] : {for (final r in m['reactions'] as List) if (r is Map && '${r['emoji'] ?? ''}'.isNotEmpty) '${r['from'] ?? ''}': '${r['emoji']}'},
    });
  }

  // --- workspaces (lib/inbox/workspaces.dart) ----------------------------------------------------------------------

  /// The workspaces signed in, by id, in the order they were.
  final Map<String, InboxWorkspace> _workspaces = {};

  /// Each workspace's channels as last listed, and when.
  final Map<String, ({List<WorkspaceChannel> list, DateTime at, bool all})> _channelList = {};

  /// What the service last said of who is active, by person.
  final Map<String, String> _presence = {};

  /// Who is typing where, and since when: by chat, then by person.
  final Map<String, Map<String, DateTime>> _typing = {};
  Timer? _typingSweep;

  @override
  bool get hasWorkspaces => service.workspaces;

  @override
  bool offers(WorkspaceFeature f) => service.workspaceFeatures.contains(f);

  @override
  List<InboxWorkspace> get workspaces {
    if (!service.workspaces || _state != InboxState.ready) return const [];
    final off = _off;
    return List.unmodifiable([for (final w in _workspaces.values) if (!off.contains(w.id)) w]);
  }

  @override
  List<InboxWorkspace> get everyWorkspace => service.workspaces && _state == InboxState.ready ? List.unmodifiable(_workspaces.values) : const [];

  // --- which workspaces are in Uplink (WorkspaceFeature.chooseSynced)

  /// The choice the workspaces switched off are kept under, with the app's choices: their ids, by commas. A workspace
  /// not in it is on, so a new one is.
  String get _offKey => '${id}_workspaces_off';

  /// The workspaces switched off.
  Set<String> get _off => _chosen(_offKey);

  /// The workspaces kept under [key].
  Set<String> _chosen(String key) {
    if (!offers(WorkspaceFeature.chooseSynced)) return const {};
    final kept = _app?.choice(key, '') ?? '';
    return {for (final w in kept.split(',')) if (w.trim().isNotEmpty) w.trim()};
  }

  @override
  bool synced(String workspace) => !_off.contains(workspace);

  @override
  void setSynced(String workspace, bool on) {
    final app = _app;
    if (app == null || !offers(WorkspaceFeature.chooseSynced) || synced(workspace) == on) return;
    final off = {..._off};
    on ? off.remove(workspace) : off.add(workspace);
    app.set(_offKey, (off.toList()..sort()).join(','));
    if (!on) {
      _accessEpoch++;
      sources.purge(team: workspace);
    }
    _channelList.remove(workspace);
    unawaited(_tellOff());
    notifyListeners();
  }

  /// The choice the workspaces hidden from the rail are kept under, as [_offKey]'s are. Apart from those switched off,
  /// as hiding one stops nothing of it: the helper is not told, and its chats are still loaded and notified (GMFB-171).
  String get _hiddenKey => '${id}_workspaces_hidden';

  @override
  bool hidden(String workspace) => _chosen(_hiddenKey).contains(workspace);

  @override
  void setHidden(String workspace, bool hide) {
    final app = _app;
    if (app == null || !offers(WorkspaceFeature.chooseSynced) || hidden(workspace) == hide) return;
    final kept = _chosen(_hiddenKey);
    hide ? kept.add(workspace) : kept.remove(workspace);
    app.set(_hiddenKey, (kept.toList()..sort()).join(','));
    notifyListeners();
  }

  /// Tells the helper which workspaces are switched off, so nothing of them is passed on (native/bridges/discord/PROTOCOL.md,
  /// servers_off). What it passes on all the same (a helper from before) is left out here.
  Future<void> _tellOff() async {
    if (!offers(WorkspaceFeature.chooseSynced) || _state != InboxState.ready) return;
    try {
      await _ask('servers_off', {'teams': _off.toList()..sort()});
    } catch (_) {}
  }

  void _takeWorkspace(Map w) {
    final id = '${w['id'] ?? ''}';
    if (id.isEmpty) return;
    final icon = w['icon'];
    if (_workspaces[id] case final old?) {
      if (old.me.isNotEmpty && w['me'] != null && old.me != w['me']) {
        // Two logins can share a workspace ID but have different private channels and DMs.
        _dropWorkspace(id);
      } else if (old.connected && w['connected']==false) {
        _accessEpoch++;
        sources.gap(id);
      }
    }
    _removedTeams.remove(id);
    _workspaces[id] = InboxWorkspace(
      network: this.id,
      id: id,
      name: '${w['name'] ?? ''}'.trim().isEmpty ? '${w['domain'] ?? service.name}' : '${w['name']}'.trim(),
      domain: '${w['domain'] ?? ''}',
      url: '${w['url'] ?? ''}',
      icon: icon is String && icon.isNotEmpty ? icon : null,
      me: '${w['me'] ?? ''}',
      myName: '${w['my_name'] ?? ''}',
      connected: w['connected'] != false,
      muted: w['muted'] == true,
      mutedUntil: ((w['muted_until'] as num?)?.toInt() ?? 0) > 0 ? DateTime.fromMillisecondsSinceEpoch((w['muted_until'] as num).toInt()) : null,
    );
  }

  static Map<String, Object?> _workspaceJson(InboxWorkspace w) => {
        'id': w.id,
        'name': w.name,
        'domain': w.domain,
        'url': w.url,
        'icon': w.icon,
        'me': w.me,
        'my_name': w.myName,
        'connected': w.connected,
        if (w.muted) 'muted': true,
        if (w.mutedUntil != null) 'muted_until': w.mutedUntil!.millisecondsSinceEpoch,
      };

  /// Whether chat [chat] is muted in the service now: as the helper last said it (a mute for a while that has run out
  /// is none), or its whole workspace muted.
  bool _mutedThere(String chat, Map<String, Object?> c) {
    if (c['muted_there'] == true && !mutedRanOut(c['muted_until'])) return true;
    final team = service.workspaces ? _teamOf(chat, c) : null;
    return team != null && (_workspaces[team]?.mutedNow ?? false);
  }

  /// What is muted changed in the service, of workspace [team] (null: every one): the workspaces read again, and the
  /// channels listed of it listed again, so those not yet said as chats show it too.
  Future<void> _mutesChanged(String? team) async {
    await _readWorkspaces();
    final teams = [for (final k in _channelList.keys) if (team == null || k == team) k];
    for (final k in teams) {
      final all = _channelList[k]?.all ?? false;
      _channelList.remove(k);
      try {
        await channels(k, all: all);
      } catch (_) {}
    }
    if (teams.isNotEmpty) notifyListeners();
  }

  /// The workspaces as the helper has them now: those it no longer keeps go.
  Future<void> _readWorkspaces() async {
    try {
      final epoch = accessEpoch;
      final list = await _ask('workspaces');
      if (_disposed || epoch != accessEpoch || list is! List) return;
      final ids = <String>{};
      for (final w in list) {
        if (w is! Map) continue;
        _takeWorkspace(w);
        ids.add('${w['id'] ?? ''}');
      }
      for (final k in _workspaces.keys.where((key) => !ids.contains(key)).toList()) {
        _dropWorkspace(k);
      }
      _save();
      notifyListeners();
    } catch (_) {}
  }

  void _dropWorkspace(String team) {
    _accessEpoch++;
    _removedTeams.add(team);
    _typing.removeWhere((chat, _) => _teamOf(chat) == team);
    _news.removeWhere((chat, _) => _teamOf(chat) == team);
    _retold.removeWhere((chat, _) => _teamOf(chat) == team);
    _arrivedOpen.removeWhere((chat) => _teamOf(chat) == team);
    _exhausted.removeWhere((chat) => _teamOf(chat) == team);
    sources.purge(team: team);
    _workspaces.remove(team);
    _channelList.remove(team);
    _chats.removeWhere((k, c) => _teamOf(k, c) == team);
    _messages.removeWhere((k, _) => !_chats.containsKey(k));
    _save();
  }

  /// The workspace a chat is of: as the helper said it, else the team its id begins with (Slack's `T…-C…`, Discord's
  /// `guild:<server>:<channel>`). A Discord direct message is of none.
  String? _teamOf(String chatId, [Map<String, Object?>? c]) {
    final said = '${(c ?? _chats[chatId])?['team'] ?? ''}';
    if (said.isNotEmpty) return said;
    if (chatId.startsWith('guild:')) {
      final parts = chatId.split(':');
      return parts.length == 3 && parts[1].isNotEmpty ? parts[1] : null;
    }
    if (service.id == 'discord') return null;
    final dash = chatId.indexOf('-');
    return dash > 0 ? chatId.substring(0, dash) : null;
  }

  @override
  InboxWorkspace? workspaceOf(String chatId) {
    if (!service.workspaces) return null;
    final team = _teamOf(chatId);
    return team == null ? null : _workspaces[team];
  }

  @override
  bool personalCheckTarget(String chatId) {
    if (!service.workspaces) return super.personalCheckTarget(chatId);
    // kindOf has legacy guesses for display. Never use them for an automatic action.
    final c = _chats[chatId];
    if (c == null || c['bot'] == true || c['archived'] == true || c['member'] == false) return false;
    if (_messages[chatId]?.any((m) => m['mine'] != true && m['bot'] == true) == true) return false;
    if (id == 'discord') {
      // The helper's unscoped snowflakes are private chats. Guild chats have composite IDs.
      return RegExp(r'^[0-9]+$').hasMatch(chatId) && _teamOf(chatId, c) == null &&
          (c['kind'] == null || c['kind'] == 'dm' || c['kind'] == 'group');
    }
    return id == 'slack' && (c['kind'] == 'dm' || c['kind'] == 'group') && workspaceOf(chatId)?.connected == true;
  }

  @override
  WorkspaceChatKind? kindOf(String chatId) {
    final c = _chats[chatId];
    return switch (c?['kind']) {
      'channel' => WorkspaceChatKind.channel,
      'private' => WorkspaceChatKind.private,
      'dm' => WorkspaceChatKind.dm,
      'group' => WorkspaceChatKind.group,
      // Said before the helper named kinds: a channel's title is "#name".
      _ => c == null ? null : ('${c['title'] ?? ''}'.startsWith('#') ? WorkspaceChatKind.channel : (c['group'] == true ? WorkspaceChatKind.group : WorkspaceChatKind.dm)),
    };
  }

  /// How many listed channels have been gone through to find a channel by its id ([channelOf]), counted in a test
  /// (test/ui/workspace/perf_audit6_workspace_test.dart).
  @visibleForTesting
  static int debugListedRead = 0;

  static bool _listedRead() {
    debugListedRead++;
    return true;
  }

  static final _listedById = Expando<({Map<String, WorkspaceChannel> first, Map<String, WorkspaceChannel> last})>();

  /// The channels of a workspace's [list] by their chat's id: the first of an id and the last, the same map where none
  /// is listed twice. Worked out at the first look into the list and kept with it: a list in [_channelList] is never
  /// changed, only put in the place of another.
  static ({Map<String, WorkspaceChannel> first, Map<String, WorkspaceChannel> last}) _byId(List<WorkspaceChannel> list) => _listedById[list] ??= () {
        final last = <String, WorkspaceChannel>{};
        for (final ch in list) {
          assert(_listedRead());
          last[ch.chatId] = ch;
        }
        return (first: last.length == list.length ? last : {for (final ch in list.reversed) ch.chatId: ch}, last: last);
      }();

  @override
  WorkspaceChannel? channelOf(String chatId) {
    final kind = kindOf(chatId);
    if (kind != WorkspaceChatKind.channel && kind != WorkspaceChatKind.private) {
      // One listed but not yet said as a chat (not joined).
      for (final l in _channelList.values) {
        if (_byId(l.list).first[chatId] case final ch?) return ch;
      }
      return null;
    }
    final c = _chats[chatId]!;
    final list = _channelList[_teamOf(chatId)]?.list;
    final listed = list == null ? null : _byId(list).last[chatId];
    final title = '${c['title'] ?? ''}';
    int? number(String k) => (c[k] as num?)?.toInt();
    return WorkspaceChannel(
      category: '${c['category'] ?? listed?.category ?? ''}',
      categoryId: '${c['category_id'] ?? listed?.categoryId ?? ''}',
      categoryPosition: number('category_position') ?? listed?.categoryPosition ?? -1,
      position: number('position') ?? listed?.position ?? 0,
      canStartThread: (c['can_start_thread'] ?? listed?.canStartThread) == true,
      canStartPrivateThread: (c['can_start_private_thread'] ?? listed?.canStartPrivateThread) == true,
      canBrowseThreads: (c['can_browse_threads'] ?? listed?.canBrowseThreads) == true,
      canSend: c['can_send'] is bool ? c['can_send'] == true : (listed?.canSend ?? true),
      slowmode: number('slowmode') ?? listed?.slowmode ?? 0,
      nsfw: c['nsfw'] is bool ? c['nsfw'] == true : (listed?.nsfw ?? false),
      announce: c['announce'] is bool ? c['announce'] == true : (listed?.announce ?? false),
      muted: c['muted_there'] is bool ? _mutedThere(chatId, c) : (listed?.muted ?? false),
      thread: c['thread'] is bool ? c['thread'] == true : (listed?.thread ?? false),
      parent: '${c['parent'] ?? listed?.parent ?? ''}',
      parentName: '${c['parent_name'] ?? listed?.parentName ?? ''}',
      chatId: chatId,
      name: '${c['name'] ?? ''}'.isNotEmpty ? '${c['name']}' : (title.startsWith('#') ? title.substring(1) : (listed?.name ?? title)),
      topic: '${c['topic'] ?? listed?.topic ?? ''}',
      purpose: '${c['purpose'] ?? listed?.purpose ?? ''}',
      private: kind == WorkspaceChatKind.private,
      archived: c['archived'] == true,
      member: c['member'] != false,
      members: listed?.members ?? 0,
      unread: (c['unread'] as int? ?? 0) + _unreadReplies(chatId).length,
      mentions: (c['mentions'] as int? ?? 0) + _unreadReplies(chatId).where((m)=>_mentioned(chatId,m)).length,
      last: listed?.last,
    );
  }

  @override
  Future<List<WorkspaceChannel>> channels(String workspace, {bool all = false}) async {
    if (!synced(workspace)) return const [];
    final had = _channelList[workspace];
    if (had != null && (had.all || !all) && DateTime.now().difference(had.at) < const Duration(minutes: 2)) {
      return all ? had.list : [for (final c in had.list) if (c.member) c];
    }
    final list = [
      for (final c in (await _ask('channels', {'team': workspace, 'all': all}) as List? ?? const []))
        if (c is Map) WorkspaceChannel.of(c),
    ];
    // Slack's recent chats can omit joined channels. Give unread channels a live
    // chat row so history, the sidebar, the rail and read receipts share a count.
    if (id == 'slack' && !_disposed && _workspaces.containsKey(workspace)) {
      for (final ch in list) {
        final chat = ch.chatId;
        if (!ch.member || ch.archived || _teamOf(chat) != workspace || accessRevoked(chat)) continue;
        final c = _chats[chat];
        if (c?['kind'] != null || c?['member'] == false || (ch.unread == 0 && c == null)) continue;
        _takeChat({
          'id': chat, 'team': workspace, 'kind': ch.private ? 'private' : 'channel',
          'name': ch.name, 'title': '#${ch.name}', 'member': true, 'group': true,
          'unread': ch.unread, 'mentions': ch.mentions, 'last': ch.last?.millisecondsSinceEpoch,
        });
      }
    }
    _channelList[workspace] = (list: list, at: DateTime.now(), all: all);
    notifyListeners();
    return all ? list : [for (final c in list) if (c.member) c];
  }

  // --- Discord's voice channels (lib/inbox/discord_voice.dart) --------------------------------------------------------

  /// Whether this service's servers have voice channels the person can be in from here.
  bool get hasVoiceChannels => service.id == 'discord';

  /// The person's own id at the service, once signed in.
  String? get myServiceId => _me;

  @override
  Future<Object?> askVoice(String op, Map<String, Object?> args) => _ask(op, args);

  final _voice = StreamController<Map<String, Object?>>.broadcast();

  @override
  Stream<Map<String, Object?>> get voiceEvents => _voice.stream;

  // A server's voice channels and who is in them, as last read; read again as Discord says someone came, went or
  // changed in one ([_voiceStatesChanged]).
  final Map<String, List<DiscordVoiceChannel>> _voiceList = {};
  final Map<String, Future<void>> _voiceReading = {};
  final Set<String> _voiceChanged = {};

  /// [workspace]'s voice channels as last read: none until [readVoiceChannels] has been, or where it has none.
  List<DiscordVoiceChannel> voiceChannels(String workspace) => _voiceList[workspace] ?? const [];

  /// Reads [workspace]'s voice channels and who is in them (once at a time: a read under way is waited for).
  Future<void> readVoiceChannels(String workspace) {
    if (!hasVoiceChannels || !synced(workspace) || _state != InboxState.ready) return Future.value();
    return _voiceReading[workspace] ??= () async {
      final generation = _faceGeneration;
      try {
        final r = await _ask('voice_channels', {'team': workspace});
        if (_disposed || _state != InboxState.ready || generation != _faceGeneration || !synced(workspace)) return;
        final channels = [for (final c in (r is List ? r : const [])) if (c is Map) DiscordVoiceChannel.fromJson(c.cast<String, Object?>())];
        _voiceList[workspace] = channels;
        var changed = false;
        for (final c in channels) {
          for (final p in c.people) {
            if (_keepFace(p.id, p.avatar)) changed = true;
          }
        }
        if (changed) _save();
        tellAside(notifyListeners);
      } catch (e) {
        debugPrint('${service.id} voice_channels: $e');
      } finally {
        _voiceReading.remove(workspace);
        if (_voiceChanged.remove(workspace)) unawaited(readVoiceChannels(workspace));
      }
    }();
  }

  // Someone came, went or changed in one of [team]'s voice channels: read again where that server was read before.
  void _voiceStatesChanged(String team) {
    if (_voiceReading.containsKey(team)) {
      _voiceChanged.add(team);
    } else if (_voiceList.containsKey(team)) {
      unawaited(readVoiceChannels(team));
    }
  }

  @override
  Future<({List<WorkspaceMember> members, String next})> channelMembers(String chatId, {String cursor = ''}) async {
    final a = await _ask('channel_members', {'to': chatId, if (cursor.isNotEmpty) 'cursor': cursor}) as Map? ?? const {};
    final list = [for (final p in a['members'] as List? ?? const []) if (p is Map) _member(p)];
    return (members: list, next: '${a['next'] ?? ''}');
  }

  @override
  Future<List<WorkspaceMember>> members(String workspace, {String query = ''}) async {
    final epoch = accessEpoch;
    final list = await _ask('people', {'team': workspace, 'query': query}) as List? ?? const [];
    if (_disposed || epoch != accessEpoch || !synced(workspace)) return const [];
    return [for (final p in list) if (p is Map) _member(p)];
  }

  WorkspaceMember _member(Map p) {
    final who = '${p['id'] ?? ''}', name = _names[who], face = _avatars[who], word = _presence[who];
    final m = WorkspaceMember.of(p);
    if (m.name.isNotEmpty && m.name != _names[m.id] || m.avatar != null && m.avatar != _avatars[m.id]) touch();
    if (m.name.isNotEmpty) _names[m.id] = m.name;
    if (m.avatar != null) _avatars[m.id] = m.avatar!;
    if (m.presence.isNotEmpty) _presence[m.id] = m.presence;
    if (_names[who] != name || _avatars[who] != face) _untold = true;
    if (_presence[who] != word && !_disposed) memberPresenceChanges.changed();
    final avatar = m.avatar ?? _avatars[m.id];
    return avatar == m.avatar && m.presence.isNotEmpty ? m : WorkspaceMember.of({...p, 'avatar': avatar, 'presence': m.presence.isNotEmpty ? m.presence : (_presence[m.id] ?? '')});
  }

  @override
  Future<WorkspaceMember?> profile(String workspace, String who) async {
    final p = await _ask('profile', {'team': workspace, 'who': who});
    return p is Map ? _member(p) : null;
  }

  @override
  Future<Map<String, String>> presence(String workspace, List<String> who) async {
    if (who.isEmpty) return const {};
    final a = await _ask('presence', {'team': workspace, 'who': who.take(50).toList()}) as Map? ?? const {};
    final out = {for (final e in a.entries) '${e.key}': '${e.value}'};
    _hearPresence(out);
    return out;
  }

  /// Keeps who is on, by id, as the service says it. The word already held is no news; a new one changes no chat's
  /// row, so only who draws it is told ([memberPresenceChanges]).
  void _hearPresence(Map<String, String> words) {
    final news = words.entries.any((e) => _presence[e.key] != e.value);
    _presence.addAll(words);
    final known = _names.length + _avatars.length;
    if (_untold || known != _knownThen) {
      _untold = false;
      _knownThen = known;
      notifyListeners();
    }
    if (news && !_disposed) memberPresenceChanges.changed();
  }

  /// A name or a picture came with a list of people or a profile ([_member]) and nobody was told. Chats' rows and lines
  /// show both, so the network is told with the next word of who is on ([_hearPresence]). Not at once: the box for
  /// writing asks for people at each letter of a mention.
  bool _untold = false;

  /// How many names and faces were known at the last word of who is on. Some come where nobody is told: a name with a
  /// search, with the pins or a page of history, with who reacted. Where more are known at the next word, the network is
  /// told with it, as [_untold] says.
  int _knownThen = 0;

  @override
  String memberPresence(String who) => _presence[who] ?? '';

  /// Told when what [memberPresence] answers changes, for whoever draws it (the workspace's People page): no chat's
  /// row has it, so the network's own listeners are not told. Its own, not [presenceChanges]: that one wakes every
  /// face in the app, and none of them draws this.
  final PresenceChanges memberPresenceChanges = PresenceChanges();

  @override
  Future<String?> directWith(String workspace, String who) async {
    final r = await _ask('open', {'who': who, 'team': workspace});
    final chat = r is Map ? '${r['id'] ?? ''}' : '';
    if (chat.isEmpty) return null;
    // A workspace's own direct message is listed in it (Slack's); one that is the account's (Discord's) stays among
    // the conversations.
    if (r is Map) _takeChat({...r.cast<String, Object?>(), if (offers(WorkspaceFeature.dms)) 'team': workspace, 'kind': r['kind'] ?? 'dm'});
    final name = _names[who];
    if (name != null) _names.putIfAbsent(chat, () => name);
    notifyListeners();
    return chat;
  }

  @override
  Future<void> join(String chatId) async {
    final c = await _ask('join', {'to': chatId});
    if (c is Map) _takeChat({...c.cast<String, Object?>(), 'member': true});
    _channelList.remove(_teamOf(chatId));
    _save();
    notifyListeners();
  }

  @override
  Future<void> leave(String chatId) async {
    await _ask('leave', {'to': chatId});
    final c = _chats[chatId];
    if (c != null) c['member'] = false;
    _typing.remove(chatId);
    sources.purge(chat: chatId);
    _channelList.remove(_teamOf(chatId));
    _save();
    notifyListeners();
  }

  @override
  Future<String> createChannel(String workspace, String name, {bool private = false}) async {
    final c = await _ask('create_channel', {'team': workspace, 'name': name, 'private': private});
    if (c is! Map || '${c['id'] ?? ''}'.isEmpty) throw StateError('${service.name} did not say the channel was made');
    _takeChat({...c.cast<String, Object?>(), 'member': true});
    _channelList.remove(workspace);
    _save();
    notifyListeners();
    return '${c['id']}';
  }

  @override
  Future<void> setTopic(String chatId, String topic) async {
    await _ask('topic', {'to': chatId, 'text': topic});
    _chats[chatId]?['topic'] = topic;
    _channelList.remove(_teamOf(chatId));
    notifyListeners();
  }

  @override
  Future<void> setPurpose(String chatId, String purpose) async {
    await _ask('purpose', {'to': chatId, 'text': purpose});
    _chats[chatId]?['purpose'] = purpose;
    _channelList.remove(_teamOf(chatId));
    notifyListeners();
  }

  @override
  Future<List<InboxMessage>> pins(String chatId) async {
    final a = await _ask('pins', {'to': chatId}) as Map? ?? const {};
    return [for (final m in a['messages'] as List? ?? const []) if (m is Map) _foundOf(chatId, m)];
  }

  @override
  Future<void> pinMessage(String chatId, String messageId, {bool remove = false}) async {
    // A message menu can outlive its channel membership.
    if (accessRevoked(chatId) || channelOf(chatId)?.member == false) {
      throw StateError('Source unavailable.');
    }
    await _ask('pin', {'to': chatId, 'target': messageId, 'remove': remove});
  }

  @override
  Future<List<WorkspaceFound>> search(String workspace, String query) async {
    if (query.trim().isEmpty) return const [];
    final a = await _ask('search', {'team': workspace, 'query': query.trim()}) as Map? ?? const {};
    return [
      for (final m in a['messages'] as List? ?? const [])
        if (m is Map && '${m['chat'] ?? ''}'.isNotEmpty) (chatId: '${m['chat']}', message: _foundOf('${m['chat']}', m)),
    ];
  }

  final Map<String, ({List<WorkspaceEmoji> list, DateTime at})> _emoji = {};

  @override
  Future<List<WorkspaceEmoji>> emoji(String workspace) async {
    final had = _emoji[workspace];
    if (had != null && DateTime.now().difference(had.at) < const Duration(minutes: 10)) return had.list;
    final list = [
      for (final e in await _ask('emoji', {'team': workspace}) as List? ?? const [])
        if (e is Map) (name: '${e['name'] ?? ''}', url: '${e['url'] ?? ''}', alias: '${e['alias'] ?? ''}'),
    ];
    _emoji[workspace] = (list: list, at: DateTime.now());
    return list;
  }

  DateTime? _typedAt;

  @override
  Future<void> typing(String chatId) async {
    // Once in a few seconds at most, as Slack's own app says it.
    final now = DateTime.now();
    if (_typedAt != null && now.difference(_typedAt!) < const Duration(seconds: 3)) return;
    _typedAt = now;
    try {
      await _ask('typing', {'to': chatId});
    } catch (_) {}
  }

  /// Someone typing in [chat]: said for five seconds after the last time the service said so.
  void _heardTyping(String chat, String who) {
    if (chat.isEmpty || who.isEmpty || who == selfFor(chat) || who == _me) return;
    if (_chats[chat]?['member'] == false || _revokedThreads.contains(chat) || _removedTeams.contains(_teamOf(chat))) return;
    final names = _typing.putIfAbsent(chat, () => {});
    final already = names.containsKey(who);
    names[who] = DateTime.now();
    if (already) return;
    _typingSweep ??= Timer.periodic(const Duration(seconds: 1), (_) => _sweepTyping());
    tellAside(() => notifyChat(chat));
  }

  void _clearTyping() {
    _typingSweep?.cancel();
    _typingSweep = null;
    _typing.clear();
  }

  void _sweepTyping() {
    final now = DateTime.now();
    final changed = <String>[];
    for (final entry in _typing.entries) {
      final who = entry.value;
      final before = who.length;
      who.removeWhere((_, at) => now.difference(at) > const Duration(seconds: 5));
      if (who.length != before) changed.add(entry.key);
    }
    _typing.removeWhere((_, who) => who.isEmpty);
    if (_typing.isEmpty) {
      _typingSweep?.cancel();
      _typingSweep = null;
    }
    if (changed.length == 1) tellAside(() => notifyChat(changed.single));
    if (changed.length > 1) tellAside(notifyListeners);
  }

  @override
  List<String> typingIn(String chatId) => [for (final who in (_typing[chatId] ?? const <String, DateTime>{}).keys) (_names[who] ?? '').isNotEmpty ? _names[who]! : 'Someone'];

  @override
  bool canEdit(String chatId, InboxMessage m) => service.workspaces && m.mine && !m.id.startsWith('local-') && !m.id.startsWith('in-');

  @override
  Future<void> editMessage(String chatId, String messageId, String text,{List<Map<String,Object>> entities=const []}) async {
    if(workspaceMessaging) checkDestination(chatId,messageId);
    await _ask('edit', {'to': chatId, 'target': messageId, 'text': text, if(entities.isNotEmpty)'entities':entities});
    final msg = _find(chatId, messageId);
    if (msg != null) {
      msg['text'] = text;
      msg['entities'] = entities;
      msg.remove('mentions');
      msg['edited'] = true;
      _save();
      notifyChat(chatId);
    }
  }

  @override
  Future<bool> addWorkspace(String pasted) => signIn(pasted);

  @override
  Future<void> removeWorkspace(String workspace) async {
    if (_workspaces.length <= 1) return signOut();
    await _ask('unlink', {'team': workspace});
    _dropWorkspace(workspace);
    notifyListeners();
    // The account keeps one sign-in of the service: one still signed in, in place of what may be the one let go.
    final held = await heldSignIn();
    if (held != null) onShare?.call(service.id, held.cookies);
  }

  /// Whether [m] is a reply in a thread, where the service keeps threads ([HelperService.threads]): it leaves its chat's
  /// time and line as they were.
  bool _inThread(Map<String, Object?> m) => service.threads && m['broadcast'] != true && _threadOf(m) != null;

  /// When chat [c] last had something of its own, [last] its newest message of its own. Where the service keeps
  /// threads, the newest of that message and what the service named ([_takeChat]'s `listed_at`), not `last`, which a
  /// reply in a thread moved before 0.13.40; elsewhere `last`.
  int _rowAt(Map<String, Object?> c, Map<String, Object?>? last) {
    final kept = (c['last'] as int?) ?? 0;
    if (!service.threads) return kept;
    final mine = (last?['ts'] as int?) ?? 0, named = (c['listed_at'] as int?) ?? 0;
    final at = mine > named ? mine : named;
    return at > 0 ? at : kept;
  }

  /// The message [m]'s thread hangs from, by its id, where its quote names one other than itself.
  static String? _threadOf(Map<String, Object?> m) {
    final root = m['thread'] as String? ?? (m['quote'] as Map?)?['id']?.toString() ?? '';
    return root.isEmpty || root == '${m['id']}' ? null : root;
  }

  @override
  bool get hasThreads => service.threads;

  /// Into the thread under [rootId]: a reply that quotes it, which is how a helper is told the thread
  /// (HelperService.threads). Its id alone where the message is not held here (the thread began before what has been
  /// brought down): quoting nothing would put the words in the chat, not the thread.
  @override
  Future<void> replyInThread(String chatId, String rootId, String text) =>
      reply(chatId, rootId, text);

  /// What a reply shows of the message it answers ([quote], a message's `quote`): its words and who wrote it
  /// (GMFB-44, "They simply say "a message" and you can't tell what message was actually being replied to": a reply
  /// to a picture had no words to show, and no reply named anyone). Read from the message itself where it is kept
  /// here, as it reads now; else from what the helper sent along (`text`, `from` or `author`, `name`, and `mime` for
  /// one with no words), which is all there is for one older than what is loaded.
  ({String? text, String? sender})? _quoted(String chatId, Object? quote, [Map<String, Object?>? Function(String id)? find]) {
    if (quote is! Map) return null;
    final target = '${quote['id'] ?? ''}';
    final held = find == null ? _find(chatId, target) : find(target);
    var text = '${quote['text'] ?? ''}'.trim();
    if (text.isEmpty && held != null) text = _snippet(held);
    final mime = '${quote['mime'] ?? ''}';
    if (text.isEmpty && mime.isNotEmpty) {
      text = _snippet({'media': [{'mime': mime}]});
    }
    final who = '${held?['from'] ?? quote['from'] ?? quote['author'] ?? ''}';
    final mine = held != null ? held['mine'] == true : who.isNotEmpty && who == selfFor(chatId);
    final name = (_names[who] ?? '').isNotEmpty ? _names[who]! : '${quote['name'] ?? ''}'.trim();
    return (text: text.isEmpty ? null : text, sender: mine ? 'You' : (name.isEmpty ? null : name));
  }

  /// An attachment as the screens have it. Its number is made from the helper's pointer to it, and the attachment is
  /// remembered under that number for [fileOf] to bring down.
  InboxMedia _media(Map a) {
    final key = jsonEncode(a['pointer']).hashCode & 0x3fffffff;
    _pointers[key] = stringMap(a);
    final mime = '${a['mime'] ?? ''}';
    return InboxMedia(
      kind: InboxMedia.kindOf(mime, sticker: a['sticker'] == true),
      fileId: key,
      mime: mime.isEmpty ? null : mime,
      path: _files[key],
      name: a['name'] as String?,
      size: (a['size'] as num?)?.toInt() ?? 0,
      width: (a['width'] as num?)?.toInt() ?? 0,
      height: (a['height'] as num?)?.toInt() ?? 0,
    );
  }

  final _pages = <(String, String, String, String, int), Future<String>>{};
  Future<String> loadThread(String chat, String root, {String cursor = '', String around = ''}) {
    final key = (chat, root, cursor, around, accessEpoch);
    return _pages.putIfAbsent(
      key,
      () => _loadPage(chat, root, cursor, around).whenComplete(() {
        // Map.remove returns the in-flight future. Returning it would await itself.
        _pages.remove(key);
      }),
    );
  }

  Future<String> _loadPage(String chat, String root, String cursor, String around) async {
    final epoch = accessEpoch;
    if (!workspaceMessaging ||
        _state != InboxState.ready ||
        accessRevoked(chat) ||
        _chats[chat]?['member'] == false ||
        _off.contains(_teamOf(chat))) {
      throw StateError('Conversation unavailable');
    }
    final r = await _ask(id == 'slack' ? 'thread' : 'history', {
      if (id == 'slack') ...{'to': chat, 'target': root, 'paged': true, if (cursor.isNotEmpty) 'cursor': cursor} else 'chat': chat,
      if (around.isNotEmpty) 'around': around,
    });
    if (_disposed || epoch != accessEpoch || r is! Map || r['messages'] is! List) throw StateError('Conversation unavailable');
    final list = _messages.putIfAbsent(chat, () => []);
    final page = _HistoryPage(list);
    for (final row in (r['messages'] as List).whereType<Map>()) {
      final m = {...row.cast<String, Object?>(), 'chat': chat};
      if (id == 'slack' && m['id'] != root && _threadOf(m) != root) continue;
      _take(m, page: page);
    }
    list.sort(_byTime);
    _save();
    notifyChat(chat);
    return '${r['next'] ?? ''}';
  }

  void _readThread(String chat, String root, String upto, {bool notify = true}) {
    var changed = false;
    for (final m in _unreadReplies(chat)) {
      if (_threadOf(m) == root && '${m['id']}'.compareTo(upto) <= 0) {
        m.remove('unread_reply');
        changed = true;
      }
    }
    if (changed && notify) {
      _save();
      notifyChat(chat);
    }
  }

  Future<void> readThread(String chat, String root, String upto) async {
    if (id != 'slack' || upto.isEmpty || upto.startsWith('local-')) return;
    _readThread(chat, root, upto);
    await _tellThreadRead(chat, root, upto);
  }

  Future<void> _tellThreadRead(String chat, String root, String upto) async {
    try {
      await _ask('thread_read', {'to': chat, 'target': root, 'upto': upto});
    } catch (_) {}
  }

  /// Whether [chatId] may have messages before the oldest kept here.
  bool hasOlder(String chatId) => !_exhausted.contains(chatId);

  /// Brings [chatId]'s recent messages from the service where few are kept, and with [older] the ones before the
  /// oldest kept.
  @override
  Future<void> load(String chatId, {bool older = false}) async {
    if (_state != InboxState.ready || accessRevoked(chatId)) return;
    // A background warmup may already be fetching this page. Opening the chat
    // must wait for that history before choosing the read target.
    final key = (chatId, older, accessEpoch);
    return _loading.putIfAbsent(key, () => _loadHistory(chatId, older, accessEpoch).whenComplete(() {
      _loading.remove(key);
    }));
  }

  Future<void> _loadHistory(String chatId, bool older, int epoch) async {
    final held = _messages[chatId] ?? const <Map<String, Object?>>[];
    final timeline = held.where((m) => !_inThread(m));
    final refresh = id == 'slack' && (_chats[chatId]?['unread'] as int? ?? 0) > 0 && _slackReadTarget(chatId) == null;
    if (!older && !refresh && timeline.length >= 20) return;
    if (older && _exhausted.contains(chatId)) return;
    // Older than the oldest the service itself named (one sent from here and not yet said back has no id of its).
    final oldest = timeline.where((m) => !'${m['id']}'.startsWith('local-') && !'${m['id']}'.startsWith('in-')).firstOrNull;
    try {
      // The oldest kept, by its id and by its time: a helper pages by whichever its service does.
      final r = (await _ask('history', {'chat': chatId, if(id=='slack') 'paged':true, if (older && oldest != null) ...{'before': '${oldest['id']}', 'before_ts': oldest['ts']}}) as Map?) ?? const {};
      if (_disposed || epoch != accessEpoch || accessRevoked(chatId)) return;
      final list = _messages.putIfAbsent(chatId, () => []);
      final page = _HistoryPage(list);
      var took = 0;
      try {
        for (final x in (r['messages'] as List? ?? const [])) {
          if (_take({...(x as Map).cast<String, Object?>(), 'chat': chatId}, page: page)) took++;
        }
        if (r['more'] != true || (older && took == 0)) _exhausted.add(chatId);
      } finally {
        if (took > 0) list.sort(_byTime);
        if (took > 0 || page.enriched) {
          _save();
          notifyChat(chatId);
        }
      }
    } catch (e) {
      _error = _words(e);
      notifyListeners();
    }
  }

  /// The chat open on screen: what arrives in it is not counted unread.
  String? _watching;

  @override
  set watching(String? chatId) => _watching = chatId;

  @override
  void wantFile(int fileId) => unawaited(fileOf(fileId));

  @override
  Future<String?>? bring(int fileId) => fileOf(fileId);

  /// Files being brought down now, by id: asked for again while one is coming (a picture asks each time it is drawn,
  /// lib/ui/inbox/inbox_ui.dart), the one download is waited for. Without it two downloads of one file ran at once into one
  /// path, the helper's `.part` file shared between them: the first renamed it into place and the second's rename found
  /// nothing ("rename …/discord/files/330240540.png.part …: no such file or directory"), as Signal's did before
  /// (lib/inbox/signal.dart).
  final Map<int, Future<String?>> _fetching = {};

  @override
  Future<String?> fileOf(int fileId) async {
    final known = _files[fileId];
    if (known != null) return known;
    // A block, not an arrow: remove's value is this very future, which whenComplete would wait for, forever.
    return _fetching[fileId] ??= _fetch(fileId).whenComplete(() {
      _fetching.remove(fileId);
    });
  }

  /// The file [fileId] is on this device already, at [path]: whoever next reads a message showing it has it.
  String _foundHere(int fileId, String path) {
    touchFile(fileId);
    return _files[fileId] = path;
  }

  /// Brings the file [fileId] down through the helper; its path on this device, or null where it can't be had.
  Future<String?> _fetch(int fileId) async {
    final a = _pointers[fileId];
    if (a == null) return null;
    final local = a['local'] as String?;
    if (local != null && File(local).existsSync()) return _foundHere(fileId, local);
    final pointer = a['pointer'];
    if (pointer is! Map || pointer.containsKey('local')) return null;
    final ext = switch ('${a['mime'] ?? ''}'.split(';').first) {
      'image/jpeg' => '.jpg',
      'image/png' => '.png',
      'image/webp' => '.webp',
      'image/gif' => '.gif',
      'video/mp4' => '.mp4',
      'audio/ogg' => '.ogg',
      'audio/mp4' => '.m4a',
      'application/pdf' => '.pdf',
      _ => keptEnding('${a['name'] ?? ''}'),
    };
    final path = '$_dir/files/$fileId$ext';
    if (File(path).existsSync()) {
      await markFoundFile(path);
      return _foundHere(fileId, path);
    }
    try {
      await Directory('$_dir/files').create(recursive: true);
      await _ask('download', {'pointer': pointer, 'path': path});
      await markFetchedFile(path);
      _foundHere(fileId, path);
      tellAside(notifyListeners);
      return path;
    } catch (e) {
      _error = _words(e);
      touchFile(fileId);
      return null;
    }
  }

  Iterable<String> unreadInWorkspace(String team) sync* {
    if (id != 'slack' || !_workspaces.containsKey(team) || !synced(team)) return;
    for (final chat in shownChats) {
      final c = _chats[chat.id];
      if (chat.unread > 0 && _teamOf(chat.id, c) == team && c?['member'] != false &&
          c?['archived'] != true && !accessRevoked(chat.id)) {
        yield chat.id;
      }
    }
  }

  /// Explicit read actions include threads. Merely opening a channel only
  /// reads the timeline and replies displayed there without a parent.
  Future<void> markWorkspaceRead(String team) => _markSlackChats(unreadInWorkspace(team).toList());

  Future<void> markSlackChatRead(String chat) => _markSlackChats([chat]);

  Future<void> _markSlackChats(List<String> chats) async {
    if (id != 'slack' || _state != InboxState.ready || _disposed) return;
    final epoch = accessEpoch;
    final requests = <Future<void> Function()>[];
    for (final chat in chats) {
      final c = _chats[chat];
      if (c == null || accessRevoked(chat) || c['member'] == false || c['archived'] == true) continue;
      if (_clearUnread(chat, c)) {
        final target = _slackReadTarget(chat);
        requests.add(() => _sendRead(chat, target));
      }
      for (final entry in _replyTargets(chat).entries) {
        _readThread(chat, entry.key, entry.value, notify: false);
        requests.add(() => _tellThreadRead(chat, entry.key, entry.value));
      }
    }
    if (requests.isEmpty) return;
    _save();
    notifyListeners();
    // Snapshot the targets before yielding. A message arriving while the
    // workspace is being cleared must still appear as new.
    final queue = requests.iterator;
    Future<void> worker() async {
      while (!_disposed && epoch == accessEpoch && queue.moveNext()) {
        await queue.current();
      }
    }
    await Future.wait([for (var i = 0; i < 4; i++) worker()]);
  }

  Map<String, String> _replyTargets(String chat, {bool visibleOnly = false}) {
    final targets = <String, String>{};
    for (final m in _unreadReplies(chat)) {
      final root = _threadOf(m);
      if (root == null || (visibleOnly && _find(chat, root) != null)) continue;
      final upto = '${m['id']}';
      if (upto.compareTo(targets[root] ?? '') > 0) targets[root] = upto;
    }
    return targets;
  }

  /// A reply whose parent isn't loaded is shown directly in the channel.
  Future<void> markSlackTimelineRead(String chat) async {
    final replies = _replyTargets(chat, visibleOnly: true);
    await Future.wait([
      if (_slackReadTarget(chat) != null) markRead(chat),
      for (final e in replies.entries) readThread(chat, e.key, e.value),
    ]);
  }

  @override
  Future<void> markRead(String chatId) async {
    final c = _chats[chatId];
    if (c == null || !_clearUnread(chatId, c)) return;
    _save();
    notifyChat(chatId);
    await _tellRead(chatId);
  }

  bool _clearUnread(String chatId, Map<String, Object?> c) {
    // What came while the chat was on screen was never counted, so nothing said it was still to be read on the
    // service: it stayed unread there, and came back unread here with the service's next list (GMFB-62).
    final cameOpen = _arrivedOpen.remove(chatId);
    if ((c['unread'] as int? ?? 0) == 0 && !cameOpen) return false;
    c['unread'] = 0;
    c['mentions'] = 0;
    _readTo(chatId, c);
    return true;
  }

  /// Chats a message came in while they were on screen, not yet said to the service as read.
  final Set<String> _arrivedOpen = {};

  /// What each chat was read up to when the service was last told again from [_takeChat]: once for each reading.
  final Map<String, int> _retold = {};

  /// Notes how far [chatId] is read here (`read_at`, kept with the chat): the time of its newest activity known, in
  /// the service's own time. The service's count is not taken over it until something newer comes ([_takeChat]).
  /// Only times the service gave: its own for the chat, and those of messages it named. This device's clock (a
  /// message still being sent) may run ahead of the service's, and what came in between would never be unread.
  void _readTo(String chatId, Map<String, Object?> c) {
    var at = (c['read_at'] as int?) ?? 0;
    final listed = (c['listed_at'] as int?) ?? 0;
    if (listed > at) at = listed;
    for (final m in (_messages[chatId] ?? const <Map<String, Object?>>[]).reversed) {
      final id = '${m['id']}';
      if (_inThread(m) || id.startsWith('local-') || id.startsWith('in-')) continue;
      final ts = (m['ts'] as int?) ?? 0;
      if (ts > at) at = ts;
      break;
    }
    c['read_at'] = at;
  }

  // Slack's read cursor may point to our own message, but never to a
  // provisional ID, a hidden reply, or a page older than the sidebar.
  Map<String, Object?>? _slackLatest(String chat) {
    for (final m in (_messages[chat] ?? const <Map<String, Object?>>[]).reversed) {
      final mid = '${m['id']}';
      if (_inThread(m) || mid.startsWith('local-') || mid.startsWith('in-')) continue;
      return m;
    }
    return null;
  }

  String? _slackReadTarget(String chat) {
    final latest = _slackLatest(chat);
    final listed = _chats[chat]?['listed_at'] as int? ?? 0;
    if (latest == null || (latest['ts'] as int) < listed) return null;
    return latest['id'] as String;
  }

  bool slackTimelineNeedsRead(String chat) => id == 'slack' &&
      (_arrivedOpen.contains(chat) || (_chats[chat]?['unread'] as int? ?? 0) > 0) &&
      _slackReadTarget(chat) != null;

  Future<void> _tellRead(String chatId) {
    if (id == 'slack') return _sendRead(chatId, _slackReadTarget(chatId));
    final newest = (_messages[chatId] ?? const <Map<String, Object?>>[]).where((m) => m['mine'] != true && !_inThread(m)).lastOrNull;
    return _sendRead(chatId, newest?['id'] as String?);
  }

  Future<void> _sendRead(String chatId, String? upto) async {
    try {
      // Without a local cursor the unpaged Slack operation resolves the
      // latest channel message. Paged reads with no cursor do nothing.
      await _ask('read', {'to': chatId, if (id == 'slack' && upto != null) 'paged': true, 'upto': ?upto});
    } catch (_) {}
  }

  /// Your own message can be unsent for everyone; anyone else's is hidden only here.
  @override
  bool canDeleteForEveryone(String chatId, InboxMessage message) => message.mine;

  @override
  Future<void> deleteMessage(String chatId, String messageId, {bool forEveryone = false}) async {
    if (forEveryone) {
      try {
        await _ask('delete', {'to': chatId, 'target': messageId});
      } catch (e) {
        _error = _words(e);
        notifyListeners();
        return;
      }
    }
    if (workspaceMessaging) _deleted.add((chatId,messageId));
    _messages[chatId]?.removeWhere((m) => m['id'] == messageId);
    _save();
    notifyChat(chatId);
  }

  /// Gone from here only: the chat stays on the service.
  @override
  Future<void> deleteChat(String chatId) async {
    await super.deleteChat(chatId);
    sources.purge(chat: chatId);
    _messages.remove(chatId);
    touch(chatId);
    _save();
  }

  // --- keeping ------------------------------------------------------------------------------------------------------

  /// Reads what was kept ([_file]) as the helper starts, so the chats are there before it has connected.
  void _read([KeptAhead? ahead]) {
    try {
      final all = ahead?.take() ?? readKept(_file);
      if (all == null) return;
      sources.restore(all['localSources'], id);
      (all['chats'] as Map? ?? const {}).forEach((k, v) => _chats['$k'] = stringMap(v as Map));
      (all['messages'] as Map? ?? const {}).forEach((k, v) => _messages['$k'] = [for (final m in v as List) stringMap(m as Map)]);
      (all['names'] as Map? ?? const {}).forEach((k, v) {
        if (v is String && v.trim().isNotEmpty) _names['$k'] = v;
      });
      (all['handles'] as Map? ?? const {}).forEach((k, v) {
        if (v is String) _handles['$k'] = v;
      });
      (all['avatars'] as Map? ?? const {}).forEach((k, v) => _avatars['$k'] = '$v');
      for (final w in all['workspaces'] as List? ?? const []) {
        if (w is Map) _takeWorkspace(w);
      }
    } catch (_) {}
  }

  /// What is kept: every chat, and the newest [_mostKept] messages of each (older ones are the service's to give
  /// again), so the file does not grow for ever (docs/reports/performance-audit.md, finding 4).
  String _kept() => jsonEncode({
        ..._beforeMessages(),
        'messages': {for (final e in _messages.entries) e.key: _newest(e.value)},
        ..._afterMessages(),
      });

  // All of it but the messages, as it stands around them in the file.
  Map<String, Object?> _beforeMessages() => {
        'chats': _chats,
        if (!sources.isEmpty) 'localSources': sources.encode(),
        if (_workspaces.isNotEmpty) 'workspaces': [for (final w in _workspaces.values) _workspaceJson(w)],
      };
  Map<String, Object?> _afterMessages() => {
        'names': _names,
        'avatars': _avatars,
        if (_handles.isNotEmpty) 'handles': _handles,
      };

  static List<Map<String, Object?>> _newest(List<Map<String, Object?>> list) => list.length > _mostKept ? list.sublist(list.length - _mostKept) : list;

  /// With fewer messages than this a timed write is made in one go.
  static const _inOneGo = 1000;

  /// About how much of the file is made in one turn of the event loop where there are more, in bytes: a millisecond's
  /// work on a computer, a few on a phone.
  static const _aTurn = 32 * 1024;

  /// What [_kept] says, to the byte, made a few chats at a time: some megabytes in one go are several frames missed.
  ///
  /// Anything may change between two turns. In the last one, with the list of chats, a chat that has gone is left out,
  /// and one that is new, or has other messages than when it was made, is made again: so none here is without its row,
  /// and no row counts a message that is missing. Any other change asked to be saved, and is in the next write. Null
  /// once [stopped].
  Future<Uint8List?> _keptInTurns(bool Function() stopped) async {
    final json = JsonUtf8Encoder();
    final chats = <String, (int, Object?, List<int>)>{};
    var made = 0;
    List<int> chat(String id, List<Map<String, Object?>> list) {
      final had = chats[id], last = list.lastOrNull;
      if (had != null && had.$1 == list.length && identical(had.$2, last)) return had.$3;
      final bytes = json.convert(_newest(list));
      made += bytes.length;
      chats[id] = (list.length, last, bytes);
      return bytes;
    }

    // Twice: the second time only what came meanwhile is made, so that little of it is left for the last turn.
    for (final id in [..._messages.keys, ..._messages.keys]) {
      final list = _messages[id];
      if (list == null) continue;
      chat(id, list);
      if (made < _aTurn) continue;
      assert(_madeAtOnce(made));
      made = 0;
      await Future<void>.delayed(Duration.zero);
      if (stopped()) return null;
    }

    final before = json.convert(_beforeMessages()), after = json.convert(_afterMessages());
    final all = BytesBuilder(copy: false)
      ..add(before.sublist(0, before.length - 1))
      ..add(utf8.encode(',"messages":{'));
    var between = '';
    _messages.forEach((id, list) {
      all
        ..add(utf8.encode('$between${jsonEncode(id)}:'))
        ..add(chat(id, list));
      between = ',';
    });
    all
      ..add(utf8.encode('},'))
      ..add(after.sublist(1));
    assert(_madeAtOnce(made + before.length + after.length));
    return all.takeBytes();
  }

  Timer? _saving;
  DateTime? _savingSince;
  Future<void> _writing = Future.value();

  // Raised where what is kept is written at once ([flush]) or let go of ([_forget]): a timed write begun before that
  // holds something older, and stops.
  int _saveGeneration = 0;

  // How many timed writes under way are made in turns: not all they are to say has been taken, so [flush] writes it.
  int _savingInTurns = 0;

  /// How long after the last change the file is written, and the longest a first change waits while more keep coming
  /// (a test sets them shorter).
  @visibleForTesting
  static Duration saveAfter = const Duration(seconds: 2);
  @visibleForTesting
  static Duration saveWithin = const Duration(seconds: 10);

  /// The most of the file that a timed save has made into JSON in one go, in bytes (characters, where all of it was),
  /// for a test (test/inbox/perf_audit6_inbox4_test.dart).
  @visibleForTesting
  static int debugMadeAtOnce = 0;
  static bool _madeAtOnce(int made) {
    if (made > debugMadeAtOnce) debugMadeAtOnce = made;
    return true;
  }

  /// Written two seconds after the last change, off the frame: the file is written without waiting on it. And no
  /// later than ten seconds after the first, as KeptWriter does: in a busy account something changes more often than
  /// every two seconds, and a chat read was never written, so the app opened again with it unread.
  void _save() {
    assert(() {
      KeptWriter.debugSaves++;
      return true;
    }());
    final now = DateTime.now();
    _savingSince ??= now;
    final left = saveWithin - now.difference(_savingSince!);
    _saving?.cancel();
    _saving = Timer(left < saveAfter ? (left.isNegative ? Duration.zero : left) : saveAfter, () {
      _savingSince = null;
      final generation = _saveGeneration;
      bool stopped() => generation != _saveGeneration;
      // Few messages are taken as they stand now; many are in turns, once the write before this one has ended.
      final text = _messages.values.fold(0, (n, list) => n + list.length) < _inOneGo ? _kept() : null;
      assert(text == null || _madeAtOnce(text.length));
      if (text == null) _savingInTurns++;
      _writing = _writing.then((_) async {
        try {
          final bytes = text != null ? utf8.encode(text) : stopped() ? null : await _keptInTurns(stopped);
          await KeptWriter.holdForTest?.call();
          if (bytes == null || stopped()) return;
          await _file.parent.create(recursive: true);
          final tmp = File('${_file.path}.tmp');
          await tmp.writeAsBytes(bytes);
          // Asked in the turn that moves it into place, so it never lands on top of what was written at once meanwhile.
          if (stopped()) {
            tmp.deleteSync();
          } else {
            tmp.renameSync(_file.path);
          }
        } catch (_) {
        } finally {
          if (text == null) _savingInTurns--;
        }
      });
    });
  }

  /// Writes what is kept now (a test's end, the app going).
  void flush() {
    if ((_saving?.isActive ?? false) || _savingInTurns > 0) {
      _saving?.cancel();
      _saving = null;
      _savingSince = null;
      try {
        _file.parent.createSync(recursive: true);
        _file.writeAsStringSync(_kept());
        _saveGeneration++;
      } catch (_) {}
    }
  }

  /// Asks the helper for [op] for the Discord cloner (lib/discord_clone/cloner.dart: `clone_layout`, `clone_messages`,
  /// `download`; native/bridges/discord/PROTOCOL.md, The Discord cloner) and waits for its answer, as [_ask] does.
  Future<Object?> askForClone(String op, [Map<String, Object?> args = const {}]) {
    _cloned = DateTime.now();
    return _ask(op, args);
  }

  /// What the helper says of the cloner's work as it goes: `clone_wait`, Discord asking it to wait.
  Stream<Map<String, Object?>> get cloneHeard => _cloneHeard.stream;
  final _cloneHeard = StreamController<Map<String, Object?>>.broadcast();

  /// Asks the helper for [op] and waits for its answer: the result, or a [StateError] with the helper's reason (or
  /// that it took too long).
  Future<Object?> _ask(String op, [Map<String, Object?> args = const {}]) {
    final link = _link;
    if (link == null) return Future.error(StateError('${service.name} isn\'t running'));
    final id = ++_asked;
    final done = Completer<Object?>();
    _waiting[id] = done;
    // The request's own id last: nothing in [args] may take its place (a `read` once named its message `id`).
    link.say({...args, 'id': id, 'op': op});
    // Longer than a helper gives each, so its own reason arrives.
    final wait = switch (op) { 'download' || 'send_media' => 190, 'status' || 'who' || 'ping' => 30, _ => 90 };
    return counted(op, done.future.timeout(Duration(seconds: wait), onTimeout: () {
      _waiting.remove(id);
      throw StateError('${service.name} took too long to answer');
    }));
  }

  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _clearTyping();
    unawaited(_voice.close());
    helperDone();
    onlineInUplink.removeListener(_sayOnline);
    flush();
    _sub?.cancel();
    unawaited(_link?.close());
    super.dispose();
  }

  /// The app's preferences, for later use.
  @override
  AppState? get app => _app;
}

/// The helper as a child process: a line of JSON to its stdin for each thing said, a line from its stdout for each
/// thing heard, and its stderr as its log.
class _ProcessLink implements HelperLink {
  _ProcessLink(this.p, String network) {
    p.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
      try {
        final m = jsonDecode(line);
        if (m is Map) _in.add(m.cast<String, Object?>());
      } catch (_) {}
    }, onDone: () {
      // It says no more, so it has ended or is no use: those hearing it are told by the stream's own end.
      p.kill();
      unawaited(_in.close());
    });
    // What was being written to it as it ended fails here, and is answered for by its end.
    unawaited(p.stdin.done.then((_) {}, onError: (_) {}));
    // The helper's log (also beside its session): warnings and its own lines about requests go to the Developer log.
    // A helper's own lines name an op and a request number, never a message's words.
    p.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
      final kept = helperLogLine(line);
      if (kept != null) Sms.instance.devLog(network, kept);
    });
  }

  final Process p;
  final _in = StreamController<Map<String, Object?>>.broadcast();

  @override
  Stream<Map<String, Object?>> get heard => _in.stream;

  @override
  void say(Map<String, Object?> line) {
    try {
      p.stdin.writeln(jsonEncode(line));
    } catch (_) {}
  }

  @override
  Future<void> close() => endHelper(p);
}

/// One line of an account helper's log, shortened, where it is worth keeping in the Developer log: its own lines about
/// requests, and anything warned of; null for the rest.
@visibleForTesting
String? helperLogLine(String line) {
  Map? m;
  try {
    final d = jsonDecode(line);
    if (d is Map) m = d;
  } catch (_) {}
  if (m == null) return line.trim().isEmpty ? null : (line.length > 300 ? line.substring(0, 300) : line);
  final level = '${m['level'] ?? ''}';
  final message = '${m['message'] ?? ''}';
  const ours = {'asked', 'answered'};
  if (level != 'warn' && level != 'error' && level != 'fatal' && !ours.contains(message)) return null;
  const fields = ['op', 'req', 'took', 'error', 'component'];
  final out = [level, message, for (final k in fields) if (m[k] != null) '$k=${m[k]}'].join(' ');
  return out.length > 300 ? out.substring(0, 300) : out;
}

/// Built only while merging a page. Live edits and removals cannot
/// leave a stale index behind.
class _HistoryPage {
  _HistoryPage(List<Map<String, Object?>> messages)
      : byId = {for (final m in messages) m['id']: m},
        sending = messages.where((m) => m['state'] == 'sending').toList();

  final Map<Object?, Map<String, Object?>> byId;
  final List<Map<String, Object?>> sending;
  bool enriched = false;
}
