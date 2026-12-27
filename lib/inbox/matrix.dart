import 'dart:async';
import 'dart:io';

import 'package:uplink_core/uplink_core.dart';

import 'helped_account.dart';
import 'inbox_network.dart';
import 'linked_people.dart';

/// Matrix, signed in to the person's account as a device of its own, as Element is: the helper `matrix-sidecar`
/// (native/bridges/matrix, on mautrix-go, MPL-2.0) speaks native/bridges/matrix/PROTOCOL.md.
///
/// Signing in is the browser ([signInWithBrowser]) or a password where the server takes one ([signInWithPassword]). Most
/// Matrix direct messages are end-to-end encrypted: the person's recovery key ([unlock]) signs this device and brings the
/// key backup down, so older messages can be read. Direct chats and group rooms both show; a group is a group chat here.
class Matrix extends HelpedAccount with LinkedPeople {
  Matrix({super.soon, super.link, super.folder});

  @override
  String get id => 'matrix';
  @override
  String get name => 'Matrix';
  @override
  String get helperName => 'matrix';
  @override
  LinkedService get there => .matrix;

  @override
  InboxStep get step => matrixCredentials(state.name) ? .credentials : .none;

  /// This account's user id (@me:server), once signed in.
  String? get userId => myServiceId;

  /// Whether the recovery key has signed this device ([unlock]).
  bool get verified => news?.stage.verified ?? false;

  // --- signing in ---------------------------------------------------------------------------------------------------

  /// The server a sign-in was about to go to without encryption (an `http://` address that is not this computer's or its
  /// own network's), and did not: the person is asked, and the sign-in asked for again with `plain: true` where they go on
  /// (lib/ui/inbox/inbox_signin_matrix.dart). Null otherwise.
  String? get plainServer => news?.stage.plainServer;

  void _isSigningIn() {
    error = null;
    state = .signingIn;
    notifyListeners();
  }

  /// Signs in with a user name and password. [homeserver] is a server name, an address, or a user id; empty is
  /// matrix.org. Servers on Matrix Authentication Service (matrix.org among them) may take only the browser.
  Future<void> signInWithPassword(String homeserver, String user, String password, {bool plain = false}) async {
    if (helper == null) return;
    _isSigningIn();
    await core.linkedSignInAt(server: homeserver, user: user, password: password, plain: plain).catchError((_) {});
    await untilSignedIn();
    notifyListeners();
  }

  HttpServer? _loopback;

  /// Signs in with the browser (Matrix's single sign-on): a listener on 127.0.0.1 on a free port, the homeserver's sign-in
  /// opened by [open], and the login token the browser brings back to the listener. Waits up to ten minutes;
  /// [cancelBrowser] stops waiting.
  ///
  /// The address it comes back to ends in a secret made for this sign-in, and only a visit there is heard: a page or a
  /// program that found the port could otherwise hand over a token of its own, and sign this device in to its account.
  Future<void> signInWithBrowser(String homeserver, {required Future<bool> Function(String url) open, bool plain = false}) async {
    if (helper == null) return;
    await cancelBrowser();
    _isSigningIn();
    final HttpServer server;
    try {
      server = _loopback = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    } catch (e) {
      return _leave('This device wouldn\'t let Uplink listen for the browser: $e');
    }
    final plan = matrixRedirect(server.port), token = _tokenAt(server, plan.path);
    try {
      await core.linkedSignInByBrowser(server: homeserver, redirect: plan.url, plain: plain).catchError((_) {});
      await until((it) => matrixWaitDone(it.signing?.link));
      if (news?.signing?.link case final url?) {
        await open(url);
        final got = await token.timeout(Duration(milliseconds: plan.waitMs), onTimeout: () => null);
        if (got == null) {
          if (state == .signingIn) await _leave('Signing in with the browser didn\'t finish. Try again.');
          return;
        }
        await core.linkedCameBack(got).catchError((_) {});
      }
      await untilSignedIn();
      notifyListeners();
    } finally {
      await server.close(force: true);
      if (identical(_loopback, server)) _loopback = null;
    }
  }

  /// The login token that the browser brings to [server], where it comes to the [secret]; none once that is closed.
  static Future<String?> _tokenAt(HttpServer server, String secret) async {
    await for (final asked in server) {
      final answer = asked.response;
      final result = matrixCallback(expected: secret, path: asked.uri.path, token: asked.uri.queryParameters['loginToken']);
      answer.statusCode = result.status;
      if (result.status == HttpStatus.notFound) {
        await answer.close();
        continue;
      }
      final words = result.token == null ? 'Waiting for Matrix to sign you in…' : 'Signed in to Matrix. You can close this page and go back to Uplink.';
      answer.headers.contentType = ContentType.html;
      answer.write('<!doctype html><meta charset="utf-8"><title>Uplink</title><p style="font:16px system-ui;margin:3em">$words</p>');
      await answer.close();
      if (result.token case final token?) return token;
    }
    return null;
  }

  Future<void> _leave(String why) async {
    if (isUp) await core.linkedLeaveSigning(there).catchError((_) {});
    error = why;
    state = helper == null ? .unavailable : .signedOut;
    notifyListeners();
  }

  /// Stops waiting for the browser.
  Future<void> cancelBrowser() async {
    final it = _loopback;
    _loopback = null;
    await it?.close(force: true);
  }

  /// Unlocks older messages with the person's recovery key (Element's Security Key). Throws with the helper's reason.
  Future<void> unlock(String recoveryKey) async => went(await does((core, _, number) => core.linkedUnlock(number, recoveryKey)));

  @override
  Future<void> signOut() async {
    await cancelBrowser();
    await super.signOut();
  }

  @override
  String? wordsOf(LinkedTrouble? why, String? words) =>
      why == .removed ? words ?? 'Matrix signed this device out. Sign in again to carry on.' : super.wordsOf(why, words);

  // --- rooms --------------------------------------------------------------------------------------------------------

  /// Whether [chatId] is an invite not yet answered.
  bool isInvite(String chatId) => rows[chatId]?.chat.invite ?? false;

  /// Accepts the invite [chatId] (a direct chat's kept as one, as Element keeps it).
  Future<void> acceptInvite(String chatId) async =>
      went(await does((core, on, number) => core.linkedJoin(network: on, number: number, chat: chatId)));

  @override
  String untitled({required bool isGroup}) => 'Matrix room';

  // Which kind of thing a room's newest message has is not told.
  @override
  String snippetOf(LinkedChat c) => matrixAttachment(c.invite, c.kind == .file) ? 'Attachment' : super.snippetOf(c);

  @override
  String senderOf(LinkedMessage m) => matrixSender(m.name, m.from);

  /// Matrix keeps threads (m.thread) in any room, beside its replies: a reply quotes in the room, a thread is apart.
  @override
  bool get hasThreads => true;
  @override
  bool get replyIsThread => false;
  @override
  Future<void> replyInThread(String chatId, String rootId, String text) => post(chatId, LinkedAccount.wordsWith(text, thread: rootId));

  /// The server keeps the room, so it is only left out of Uplink.
  @override
  Future<void> deleteChat(String chatId) async {
    setLocal('deleted', chatId, true);
    notifyListeners();
  }

  @override
  Future<GroupDetails?> changeGroup(String chatId, GroupChange change) async {
    if (!change.leave) throw UnsupportedError('Change this room in Element: Uplink can leave it');
    return super.changeGroup(chatId, change);
  }

  // --- people -------------------------------------------------------------------------------------------------------

  @override
  String get lookupHint => 'Display name or full @user:server ID';

  /// Someone there is a room with goes by the room, unless others are in it too.
  @override
  InboxContact? directContact(InboxChat chat) => switch (rows[chat.id]?.who) {
    final who? => InboxContact(network: id, id: chat.id, name: chat.title, avatar: chat.avatar, handle: who),
    _ => null,
  };

  @override
  Future<String?> chatWith(InboxContact contact) async {
    final chat = chatById(contact.id);
    final destination = matrixDestination((
      id: contact.id, ready: state == .ready, room: chat?.group == true, stranger: chat?.stranger == true,
      hidden: hiddenFromDirectory.contains(contact.id), same: chat != null && directContact(chat)?.key == contact.key,
    ));
    return switch (destination) {
      .start => await super.chatWith(contact),
      .open => chat!.id,
      .refuse => null,
    };
  }
}
