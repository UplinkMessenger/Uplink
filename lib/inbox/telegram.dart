import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart';

import '../app_state.dart';
import '../desktop/profile.dart';
import '../files/received_file.dart';
import '../platform_info.dart';
import 'helper_store.dart';
import 'inbox_network.dart';
import 'linked_account.dart';
import 'linked_people.dart';
import 'td_json.dart';

export 'linked_account.dart' show HelperLink;

/// Telegram, as a Telegram app: TDLib (Telegram's own client library, lib/inbox/td_json.dart) signed in to the
/// person's account, its private chats and groups in a tab of the list, and replies sent from here.
///
/// Signing in is Telegram's own: a phone number, the code Telegram sends to the person's other Telegram apps (or by
/// text), and the two-step password where the account has one. TDLib keeps the session and the messages in its database
/// in this app's own folder; nothing about it leaves the device but to Telegram.
///
/// A Telegram app needs an app id and hash of its own, registered at my.telegram.org (Telegram's API terms: one per
/// developer; never the sample ones). They are given to the build (`--dart-define=TELEGRAM_API_ID=…` and
/// `TELEGRAM_API_HASH`, which tool/release/release.mjs and tool/release/release-mac.mjs read from ~/.config/ghostmessaging/telegram.env)
/// and are never in the repository. Without them, or without the library in the app, Telegram is [InboxState.unavailable].
class Telegram extends LinkedAccount with LinkedPeople {
  Telegram({
    this.apiId = const int.fromEnvironment('TELEGRAM_API_ID'),
    this.apiHash = const String.fromEnvironment('TELEGRAM_API_HASH'),
    super.link,
    super.folder,
  });

  /// The app's own id and hash on Telegram, given at build time; 0 and empty in a build made without them.
  final int apiId;
  final String apiHash;

  /// Whether this build has the Telegram app credentials. TDLib is checked separately at sign-in.
  bool get configured => apiId != 0 && apiHash.isNotEmpty;

  @override
  String get id => 'telegram';
  @override
  String get name => 'Telegram';
  @override
  LinkedService get there => LinkedService.telegram;

  // TDLib, where a computer fetches it rather than carrying it (lib/inbox/helper_store.dart).
  @override
  String? get helperName => 'tdjson';

  // Downloading TDLib cannot supply the app id and hash a build left out.
  @override
  bool get wanting => configured && super.wanting;

  // A private chat Telegram does not mark as a stranger's is a contact's: is_contact, or no "Report spam" bar.
  @override
  bool get marksStrangers => true;

  // --- the library ---------------------------------------------------------------------------------------------------

  // Someone who began signing in to Telegram on this device: TDLib is not loaded, nor fetched, for anyone else.
  @override
  Future<bool> keptHere(AppState app) async => app.flag('tg_used', fallback: false);

  /// Android's private data folder (the cache folder's parent), a computer's support folder.
  @override
  String get dir =>
      folder ?? (PlatformInfo.isAndroid ? '${Directory.systemTemp.parent.path}/files/tdlib' : '${DeskProfile.current.dataDir.path}/tdlib');

  @override
  Future<String?> beginIn(Core core) => core.linkedBegin(
    network: there,
    oldForm: null,
    off: const [],
    hidden: const [],
    leaving: signOutWaits,
    client: (
      folder: dir,
      apiId: apiId,
      apiHash: apiHash,
      device: PlatformInfo.isMacOS ? 'Mac' : 'Android',
      system: PlatformInfo.operatingSystemVersion,
      app: const String.fromEnvironment('FLUTTER_BUILD_NAME', defaultValue: 'Uplink'),
    ),
  );

  @override
  Future<void> start(AppState app) async {
    if (!configured) return;
    await takeUp(app);
    if (await keptHere(app)) return _open();
    state = .signedOut;
    notifyListeners();
  }

  /// Begins signing in (or, after an app restart, carries on where it was).
  Future<void> begin() async {
    if (!configured) return _isMissing();
    (app ?? listStore)?.setFlag('tg_used', true);
    error = null;
    await _open();
    if (helper == null) return;
    LinkedAccount.tell(core.linkedSignInThere(false));
    notifyListeners();
  }

  void _isMissing() {
    state = .unavailable;
    error = (configured ? HelperStore.instance.error('tdjson') : null) ?? 'Telegram isn\'t in this build of the app.';
    notifyListeners();
  }

  /// Starts TDLib and listens to it, once.
  Future<void> _open() => _opening ??= _opened().whenComplete(() => _opening = null);
  Future<void>? _opening;

  /// The client before, as it closes: two would be in one folder.
  Future<void> _closing = Future.value();

  Future<void> _opened() async {
    if (helper != null) return;
    if (app ?? listStore case final app?) await takeUp(app);
    await _closing;
    final it = await (link ?? startHelper)();
    if (it == null) return _isMissing();
    if (!isUp) return unawaited(it.close());
    state = .signingIn;
    listen(it);
    notifyListeners();
  }

  /// TDLib where this copy of the app carries it, else fetched and held to its pin.
  @override
  Future<HelperLink?> startHelper() async {
    if (!kReleaseMode) {
      if (await TdJson.start() case final carried?) return carried;
    }
    final fetched = await HelperStore.instance.ensure('tdjson');
    return fetched == null ? null : TdJson.start(fetched: fetched);
  }

  // Asked for its state, TDLib says it at once.
  @override
  InboxState get unsaid => helper == null ? .signedOut : .signingIn;

  @override
  void stood(InboxState was, LinkedNews? had) {
    // TDLib closes for good after a sign-out, and where a sign-in begins again: that one goes on with another client.
    if (!news!.stage.closed || (had?.stage.closed ?? false)) return;
    final goesOn = news!.signing != null;
    _letGoOfClient();
    if (goesOn) unawaited(_open());
  }

  void _letGoOfClient() {
    final it = helper;
    if (it == null) return;
    ended(it);
    _closing = it.close().timeout(const Duration(seconds: 10), onTimeout: () {});
  }

  @override
  Future<void> releaseRuntime() async {
    _letGoOfClient();
    state = .unavailable;
    notifyListeners();
    await putDown();
  }

  // --- signing in ----------------------------------------------------------------------------------------------------

  @override
  InboxStep get step => state != .signingIn
      ? .none
      : switch (news?.stage.step) {
          null => .none,
          .phone => .phone,
          .code => .code,
          .password => .password,
          .elsewhere => .elsewhere,
        };

  /// The hint for the two-step password, where Telegram has one.
  String? get passwordHint => orNull(news?.stage.hint ?? '');

  /// Where the code was sent, once asked.
  String? get codeWhere => switch (news?.stage.codeBy) {
    null => null,
    .app => 'your Telegram app on another device',
    .text => 'a text to ${orNull(news!.stage.codeTo) ?? 'your phone'}',
    .call => 'a phone call',
    .fragment => 'Fragment',
    .other => 'Telegram',
  };

  /// The login link Telegram gave this device to be approved elsewhere, while it waits (tg://login?token=…).
  String? get loginLink => orNull(news?.signing?.link ?? '');

  // What the sign-in page gives for each step ([step]): the number, the code Telegram sent, the two-step password.
  // A refusal shows as [error]; the next step comes as Telegram says it.
  Future<void> sendPhone(String phone) => _give(() => core.linkedSignInByPhone(there, phone));
  Future<void> sendCode(String code) => _give(() => core.linkedSendCode(code));
  Future<void> sendPassword(String password) => _give(() => core.linkedSendPassword(password));

  /// Hands Telegram something, and waits until it has answered.
  Future<void> _give(Future<void> Function() what) async {
    error = helper == null ? notThere : null;
    notifyListeners();
    if (helper == null) return;
    await what().catchError((_) {});
    await until((it) => !it.stage.waits).timeout(_longest, onTimeout: () {});
  }

  /// How long a client is waited for that closes, or a login link.
  static const _longest = Duration(seconds: 20);

  /// Begins the sign-in again, for a person who would rather give their number: TDLib takes none once it has given a
  /// login link. Another client then asks for the number.
  Future<void> startOver() async {
    if (helper == null || state == .ready) return;
    await core.linkedSignInThere(true).catchError((_) {});
    await until((it) => it.stage.step == .phone).timeout(_longest, onTimeout: () {});
  }

  /// Asks Telegram for a login link for this device, to be approved by another device signed in to the account: scanned
  /// as a code (lib/ui/inbox/inbox_ui.dart), or sent to the paired phone. The link, or a [StateError] with Telegram's reason.
  /// Telegram renews it every half minute while it waits ([loginLink]), and refuses to be asked for another meanwhile.
  Future<String> askLoginLink() async {
    if (helper == null) await begin();
    if (helper == null) throw StateError(error ?? notThere);
    await core.linkedSignInByCode(there).catchError((_) {});
    await until((it) => loginLink != null || it.why != null || it.standing == .ready).timeout(_longest, onTimeout: () {});
    if (loginLink case final link?) return link;
    final why = news?.why == null ? null : error;
    // The page of the number has nothing to say of it.
    error = null;
    throw StateError(why ?? 'Telegram didn\'t give a login link');
  }

  /// On the phone: approves [link] (another device's login link) with this signed-in session. Null when approved, or
  /// why not.
  Future<String?> approveLogin(String link) async {
    if (state != .ready) return 'Telegram isn\'t signed in on your phone.';
    final end = await does((core, _, number) => core.linkedApprove(number, link));
    return switch (end.refusal) {
      null => null,
      .unfit => 'That isn\'t a Telegram login link.',
      .told => wordsOf(null, end.words),
      .late => tooLate,
      _ => 'Telegram didn\'t approve it.',
    };
  }

  /// On the phone: what its paired computer asks of its Telegram (android DartAsk "telegram"). `status`: whether it is
  /// signed in, and as whom. `approve`: approves the computer's login link.
  Future<Object?> answerComputer(Map<String, Object?> args) async {
    final what = (args['what'] as Map?)?.cast<String, Object?>() ?? args;
    switch (what['dir']) {
      case 'status':
        return {'ready': state == .ready, 'account': account};
      case 'approve':
        if (await approveLogin('${what['link'] ?? ''}') case final why?) throw StateError(why);
        return {'approved': true};
    }
    throw StateError('The phone does not do that for a computer.');
  }

  @override
  Future<void> signOut() async {
    (app ?? listStore)?.setFlag('tg_used', false);
    await super.signOut();
  }

  @override
  bool get isThere => configured;

  // TDLib deletes its own files.
  @override
  Future<void> forgetFiles() async {}

  @override
  String? wordsOf(LinkedTrouble? why, String? words) => switch (why) {
    .noNumber => 'That phone number isn\'t one Telegram knows. Include the country code, like +1.',
    .wrongCode => 'That code isn\'t right.',
    .ranOut => 'That code has run out. Ask for a new one.',
    .wrongPassword => 'That password isn\'t right.',
    .barred => 'Telegram has banned this number.',
    .wrongApp => 'This build\'s Telegram app id was refused.',
    .wait => _wait,
    .unready => 'Finish setting up this account in Telegram\'s own app first, then sign in here.',
    .refused => words ?? 'Telegram said no.',
    // Not a sentence of Telegram's, but a word for its apps.
    null => switch (words) {
      'CHAT_WRITE_FORBIDDEN' || 'USER_IS_BLOCKED' => 'You can\'t write in this chat.',
      '' => 'Telegram said no.',
      final it? when it.startsWith('Too Many Requests') || it.startsWith('FLOOD_WAIT') => _wait,
      _ => words,
    },
    _ => super.wordsOf(why, words),
  };
  static const _wait = 'Telegram asks to wait before trying again.';

  // --- its connection ------------------------------------------------------------------------------------------------

  /// Has TDLib open every connection anew, as it asks to be told where the network under it has changed.
  @override
  Future<bool> reconnect() async {
    if (helper == null) return false;
    LinkedAccount.tell(core.linkedLookToIt());
    return true;
  }

  @override
  Future<void> afterSleep() => reconnect();

  // --- chats ---------------------------------------------------------------------------------------------------------

  /// The chats in Telegram's own archive.
  @override
  List<InboxChat> get archivedChats => chatsWhere((it) => it.archived);

  @override
  String untitled({required bool isGroup}) => 'Telegram';

  @override
  String? flagOf(LinkedChat c) => c.flag == null ? null : 'Telegram marks this account as a ${c.flag}';

  @override
  Future<void> pin(String chatId, bool pinned) async =>
      didOrSay(await does((core, _, number) => core.linkedPinChat(number: number, chat: chatId, on: pinned)));

  /// Into Telegram's archive, or back to the main list, as Telegram's own Archive does.
  @override
  Future<void> archive(String chatId, bool archived) async =>
      didOrSay(await does((core, _, number) => core.linkedArchive(number: number, chat: chatId, on: archived)));

  // --- messages ------------------------------------------------------------------------------------------------------

  // A chat may write itself, a group or a channel, whose id is below nought.
  @override
  String senderIdOf(LinkedMessage m) => m.from.startsWith('-') ? '' : m.from;

  /// The reactions every Telegram chat takes as it ships (a chat may allow fewer): Telegram has no 😂, so 🤣.
  @override
  List<String> get reactionChoices => const ['❤️', '👍', '👎', '🤣', '😱', '😢', '🙏', '🔥', '🎉'];

  /// Telegram takes only its own reactions: no emoji picker after them (GMFB-175).
  @override
  bool get anyReaction => false;

  @override
  Future<void> react(String chatId, String messageId, String emoji, {bool remove = false}) async {
    try {
      await super.react(chatId, messageId, emoji, remove: remove);
    } on UnsupportedError {
      throw StateError('This chat doesn\'t take $emoji as a reaction');
    }
  }

  // --- files ---------------------------------------------------------------------------------------------------------

  // TDLib has the file from where the person has it.
  @override
  bool get keepsSent => false;

  /// The files TDLib brought down that are marked as from the internet. One sent from here is not in its folder, and is
  /// left as it is.
  final _marked = <String>{};
  bool _isToMark(String path) {
    String slashed(String p) => p.replaceAll(r'\', '/');
    bool isIn(String dir) => slashed(path).startsWith('${slashed(dir)}/');
    if (_marked.contains(path)) return false;
    try {
      if (!isIn('$dir/files') && !isIn(Directory('$dir/files').resolveSymbolicLinksSync())) return false;
    } catch (_) {
      return false;
    }
    return _marked.add(path);
  }

  /// TDLib says itself where it put a file.
  @override
  Future<String?> brought(int fileId, File came, String path) async {
    final local = (await core.linkedFile(there, fileId))?.local;
    if (local == null) return null;
    if (_isToMark(local)) await markFetchedFile(local);
    return isHere(fileId, local);
  }

  // --- people --------------------------------------------------------------------------------------------------------

  final _seen = <String, LinkedSeen>{};
  final _byNumber = <String, String>{};
  /// Those whose picture was asked for.
  final _facesAsked = <String>{};
  final _facesWanted = <String>[];

  @override
  void take(LinkedNews it) {
    if (it.whole) {
      for (final all in [_seen, _byNumber]) {
        all.clear();
      }
      _facesAsked.clear();
    }
    super.take(it);
    for (final one in it.people) {
      if (one.picture.isEmpty) _facesAsked.remove(one.id);
      if (one.phone.length > 7) _byNumber[_lastTen(one.phone)] = one.id;
    }
    for (final one in it.lines.expand((it) => it.messages).expand((it) => it.media)) {
      if (one.path case final path? when !isDrawnHere(path) && _isToMark(path)) unawaited(markFoundFile(path));
    }
    var isNews = it.whole;
    for (final one in it.seen) {
      final was = presenceOf(one.who);
      _seen[one.who] = one;
      final now = presenceOf(one.who)!;
      isNews |= (was?.online, was?.lastSeen, was?.rough) != (now.online, now.lastSeen, now.rough);
    }
    if (isNews) presenceChanges.changed();
  }

  static String _lastTen(String number) => number.substring(number.length > 10 ? number.length - 10 : 0);

  /// A private chat's id is its person's own: either names them.
  @override
  InboxPresence? presenceOf(String id) {
    final it = _seen[id];
    if (it == null) return null;
    final at = maybeTimeAt(it.at), isOn = it.online && (at == null || at.isAfter(DateTime.now()));
    return InboxPresence(
      network: name,
      online: isOn,
      lastSeen: isOn ? null : at,
      rough: switch (it.rough) {
        null => null,
        .recently => 'recently',
        .week => 'within a week',
        .month => 'within a month',
      },
    );
  }

  /// For an avatar of texts, to find their Telegram presence at once.
  @override
  InboxPresence? presenceOfNumber(String digits) => switch (_byNumber[_lastTen(digits)]) {
    final who? => presenceOf(who),
    _ => null,
  };

  /// A user's picture as a file on this device, asked for the first time it is wanted.
  @override
  String? faceOf(String user) {
    final it = super.faceOf(user);
    if (it == null && isUp && people.containsKey(user) && _facesAsked.add(user)) {
      if (_facesWanted.isEmpty) scheduleMicrotask(_askFaces);
      _facesWanted.add(user);
    }
    return it;
  }

  void _askFaces() {
    final who = [..._facesWanted];
    _facesWanted.clear();
    if (isUp) LinkedAccount.tell(core.linkedWantFaces(network: there, who: who, workspace: null));
  }

  @override
  String get nameless => 'Someone';
  @override
  String get someone => 'Someone';

  @override
  InboxContact? directContact(InboxChat chat) => chat.group ? null : super.directContact(chat);

  @override
  bool get hasProfiles => true;
  @override
  bool get canBlock => true;
  @override
  bool get listsGroupMembers => true;

  @override
  String get lookupHint => 'Public name, @username or international phone number';

  @override
  bool acceptsLookup(String query) =>
      query.trim().startsWith('+') ? lookupNumber(query) != null : super.acceptsLookup(query.trim().replaceFirst(RegExp('^@'), ''));

  @override
  Future<List<InboxContact>> lookupPeople(String query, {String? scope}) => super
      .lookupPeople(query, scope: scope)
      .onError<StateError>((_, _) => throw StateError('Telegram search unavailable'));
}
