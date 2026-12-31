import 'package:flutter/services.dart' show Clipboard, ClipboardData, TextCapitalization;
import '../../ui/common/boned.dart';
import '../../ui/shell/whats_new.dart' show showWhatsNew;
import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../platform.dart';
import '../../platform_info.dart';
import 'package:glacier/glacier.dart';

import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart';
import '../../ui/common/common.dart';
import '../../ui/account/computers.dart';
import '../../ui/inbox/gm_guide_screen.dart';
import '../../ui/chat/jump_to_latest.dart' show ScrollMemory;
import '../../ui/settings/settings.dart';
import '../../ui/settings/settings_panes.dart' show aboutLicences, versionTapped;
import '../../gm/google_signin.dart';
import '../../gm/google_signin_flow.dart';
import '../../gm/rcs_share.dart';
import '../../me/me.dart' show Me;
import '../../sms.dart' show Sms;
import '../../ui/account/account_screens.dart' show SignInScreen;
import '../desk_texts.dart' show DeskPhoneAccount;
import '../gm_web.dart';
import '../private_browser.dart';
import '../link/link.dart';
import '../remote.dart';
import '../updates.dart';
import 'qr.dart';
import 'update_bar.dart';
import 'wizard.dart';
import '../../l10n/words.dart';

/// What a computer adds to Settings. A computer has the phone's Settings and its pages; these are the sections that
/// are the computer's alone, which stand where the phone has its own (Computers, Updates, About): the phone it is
/// paired
/// with and how the two connect, what is kept on this Mac, the Mac app's updates, and what it is.
///
/// The frame makes one while a phone is paired (lib/desktop/ui/shell.dart) and hands its sections to Settings
/// (SettingsSources), which is drawn again as the link, the updates or this change.
class DeskSettings extends ChangeNotifier {
  DeskSettings({required this.link, required this.calls, this.updates, this.envPeers = const []});

  final PhoneLink link;
  final LinkCalls calls;
  final MacUpdates? updates;
  final List<Peer> envPeers;

  /// How much of what was read is kept on this Mac (lib/desktop/cache.dart); null until it has been counted.
  ({int conversations, int bytes})? kept;

  /// When it was last counted; and this has been disposed of, so a count that comes late tells nobody.
  int _counted = 0;
  bool _gone = false;

  /// Counts what is kept. Asked each time its row or its page is drawn, so it is counted no oftener than every few
  /// seconds unless [now].
  void countKept({bool now = false}) {
    final at = core.deskCountAt(prior: _counted, now: DateTime.now().microsecondsSinceEpoch, force: now);
    if (at == null) return;
    _counted = at;
    calls.cache.size().then((k) {
      if (_gone || k == kept) return;
      kept = k;
      notifyListeners();
    });
  }

  /// What Settings is drawn again for; and what it shows that is told of among the phone's changes alone: whether Google
  /// Messages can be here, and how many texts wait for the phone.
  List<Listenable> get watch => [this, link, ?updates];
  List<Object?> aside(SettingsModel _) => [GmWeb.instance.available, calls.waiting];

  /// Before the app's own sections: the phone.
  List<SettingsSection> first() => [
        SettingsSection(
          id: 'phone',
          where: SettingsWhere.computer,
          label: 'Your phone',
          icon: const AppIcon(LucideMore.smartphone, size: 18),
          hue: 'blue',
          group: 'computer',
          summary: (m) => link.phone == null ? 'Optional · not linked' : '${link.phone!.name} · ${_linkShort(link)}',
          page: (context, m) => _phonePage(context, this),
        ),
        // Google Messages on this computer (lib/desktop/gm_web.dart), where this copy carries its helper.
        SettingsSection(
          id: 'gmessages',
          where: SettingsWhere.computer,
          label: 'Google Messages',
          icon: const AppIcon(Lucide.link, size: 18),
          hue: 'green',
          group: 'computer',
          when: (m) => GmWeb.instance.available,
          summary: (m) => GmWeb.instance.paired ? (GmWeb.instance.connected ? 'Connected' : 'Paired') : 'Not paired',
          page: (context, m) => [_GmPage(linked: link.phone != null)],
        ),
      ];

  /// After them: what is the Mac app's own.
  List<SettingsSection> after() => [
        SettingsSection(
          id: 'kept',
          where: SettingsWhere.computer,
          // What is kept is the phone's conversations: nothing to keep without one.
          when: (m) => link.phone != null,
          label: 'Kept on this $computerWord',
          icon: const AppIcon(Lucide.hardDrive, size: 18),
          hue: 'slate',
          group: 'app',
          summary: (m) {
            countKept();
            final k = kept;
            return k == null || k.bytes == 0 ? 'Nothing yet' : '${_conversations(k.conversations)} · ${keptSize(k.bytes)}';
          },
          page: (context, m) => _keptPage(context, this),
        ),
        SettingsSection(
          id: 'mac-updates',
          where: SettingsWhere.computer,
          label: 'Updates',
          icon: const AppIcon(Lucide.download, size: 18),
          hue: 'mint',
          group: 'app',
          // A copy that looks for none (a test, one run from the build folder) has nothing to say here.
          when: (m) => updates?.installed != null,
          summary: (m) => _updateShort(updates!),
          page: (context, m) => _updatesPage(context, this),
        ),
        SettingsSection(
          id: 'mac-about',
          where: SettingsWhere.computer,
          label: 'About',
          icon: const AppIcon(Lucide.info, size: 18),
          hue: 'graphite',
          group: 'app',
          summary: (m) => 'Uplink for $desktopName ${link.app}',
          page: (context, m) => _aboutPage(context, this, m.app),
        ),
      ];

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }
}

Widget _icon(LucideIcon i) => AppIcon(i, size: 18);

String _conversations(int n) => '$n ${n == 1 ? 'conversation' : 'conversations'}';

/// A size on disk, as a person reads it.
String keptSize(int bytes) => bytes >= 1024 * 1024 ? '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB' : '${(bytes / 1024).ceil()} KB';

/// How the phone is connected, in a word or two, for the row on Settings' list.
String _linkShort(PhoneLink link) {
  if (link.refused) return 'no longer paired';
  return switch (link.via) { 'local' => 'local network', 'relay' => 'through the relay', _ => 'not connected' };
}

/// Where the Mac app's update stands, short, for the row on Settings' list.
String _updateShort(MacUpdates u) {
  final version = u.release?.version ?? '';
  return switch (u.phase) {
    MacUpdatePhase.idle => u.checked == null ? 'Not looked for yet' : 'Up to date',
    MacUpdatePhase.checking => 'Looking…',
    MacUpdatePhase.downloading => 'Getting $version',
    MacUpdatePhase.ready => '$version is ready',
    MacUpdatePhase.restarting => 'Restarting…',
    MacUpdatePhase.manual => '$version is out',
    MacUpdatePhase.failed => 'Couldn\'t update',
  };
}

// --- Google Messages --------------------------------------------------------------------------------------------------

/// Pairing with Google Messages, as messages.google.com is paired: a QR
/// code to scan in Google Messages on the phone, and how it stands once paired.
class _GmPage extends StatefulWidget {
  const _GmPage({required this.linked});
  final bool linked;

  @override
  State<_GmPage> createState() => _GmPageState();
}

class _GmPageState extends State<_GmPage> {
  /// How RCS stands on the paired phone (GMFB-11, lib/gm/rcs_share.dart); null until it answers, or where it can't.
  RcsState? _phone;

  /// The phone is still being asked: no setting up is offered that its answer may make needless.
  bool _asking = false;

  /// Set up here as well, though the phone already carries RCS.
  bool _here = false;

  @override
  void initState() {
    super.initState();
    if (Sms.remote) _checkPhone();
  }

  Future<void> _checkPhone() async {
    if (_asking) return;
    setState(() => _asking = true);
    try {
      final status = await RcsShare.ofPhone();
      if (mounted) setState(() => _phone = status);
    } finally {
      if (mounted) setState(() => _asking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final gm = GmWeb.instance;
    final phone = _phone;
    return ListenableBuilder(
      listenable: gm,
      builder: (context, _) {
        final t = context.tokens;
        final qr = gm.qr;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (qr != null)
            PaneSection(
              title: 'Scan this in Google Messages',
              description: const Tr('On your phone, open Google Messages, tap your profile picture, then Device pairing, then QR code scanner, and point it at this code.'),
              children: [
                SettingRowBox(child: Center(child: Padding(padding: EdgeInsets.all(t.space(3)), child: QrView(data: qr, size: 240)))),
              ],
            )
          else if (gm.paired)
            PaneSection(
              title: 'Paired with Google Messages',
              footer: const Tr('Every conversation in Google Messages shows here, RCS and texts, with their history and pictures. Your phone needs to be on and online: the messages go through it.'),
              children: [
                if (gm.inactive)
                  SettingRow(
                    icon: _icon(LucideMore.smartphone),
                    label: 'Your phone has Google Messages for now',
                    hint: const Tr('Google Messages keeps one web session at a time, and Uplink on your phone holds it. This computer shows the same conversations through your phone.'),
                  ),
                SettingRow(
                  icon: _icon(gm.connected ? Lucide.circleCheck : Lucide.triangleAlert),
                  label: gm.connected ? 'Connected' : 'Connecting…',
                  hint: Text([if (gm.phone.isNotEmpty) gm.phone, ?gm.problem].join(' · ').ifEmpty('Google Messages answers this computer directly')),
                ),
                SettingRow(icon: _icon(Lucide.bookOpen), label: 'Keep it running', hint: const Tr('Open at login, and staying awake: the guide.'), onPress: () => push(context, (_) => const GmGuideScreen())),
                SettingRow(
                  icon: _icon(Lucide.unlink),
                  label: 'Unpair Google Messages',
                  hint: const Tr('This computer stops showing Google Messages\' conversations. Google Messages lists it under Device pairing until then.'),
                  onPress: () => showChoices(context, title: 'Unpair Google Messages from this computer?', choices: [
                    // Where each conversation was left goes too (lib/ui/chat/jump_to_latest.dart): paired again, perhaps with another phone,
                    // the same thread numbers name other conversations.
                    Choice('Unpair', Lucide.unlink, () async {
                      try {
                        await gm.unpair();
                        ScrollMemory.forgetAll('sms:');
                      } catch (_) {
                        if (context.mounted) toast(context, "Couldn't unpair Google Messages. Try again.", tone: GlacierToastTone.danger);
                      }
                    }, danger: true),
                  ]),
                ),
              ],
            )
          else if (_asking)
            Boned(label: 'Loading…', child: PaneSection(title: 'RCS through your phone', description: Text(boneWords(170)), children: BonedRow.many(2, icon: _icon(LucideMore.smartphone), label: 20, hint: 40)))
          else if (phone != null && phone.throughPhone && !_here) ...[
            // RCS already comes through the phone (GMFB-11, @kevin: "Syncing the rcs setting between connected devices
            // would be really cool"): said, rather than asking for this computer to be set up again.
            PaneSection(
              title: 'RCS through your phone',
              description: const Tr('Your phone has Google Messages set up in Uplink, so every conversation there, RCS and texts, already shows on this computer through it.'),
              footer: const Tr('Your phone needs to be on and online for them to arrive. Set up this computer as well if you want it to reach Google Messages without your phone being on.'),
              children: [
                SettingRow(
                  key: const ValueKey('rcs-through-phone'),
                  icon: _icon(phone.webConnected ? Lucide.circleCheck : Lucide.triangleAlert),
                  label: phone.webConnected ? 'On, through your phone' : 'Set up on your phone, connecting',
                  hint: Text([if (phone.phone.isNotEmpty) phone.phone, if (phone.rcsOn) 'RCS chats on in Google Messages'].join(' · ').ifEmpty('Google Messages answers your phone')),
                ),
                SettingRow(icon: _icon(Lucide.laptop), label: 'Set up this computer as well', onPress: () => setState(() => _here = true)),
              ],
            ),
          ]
          else ...[
            if ((PlatformInfo.isWindows || PlatformInfo.isLinux) && !_here)
              PaneSection(
                title: 'Verify with your Android phone',
                description: const Tr('If Google asks for a security check, open Uplink on Android. In Settings, open Google Messages connection, finish verification and approve the matching emoji.'),
                children: [
                  if (!widget.linked)
                    SettingRow(
                      key: const ValueKey('gm-link-phone'),
                      icon: _icon(LucideMore.qrCode),
                      label: 'Link an Android phone',
                      hint: const Tr('Your texts and RCS chats will appear here while your phone is online.'),
                      onPress: () => push<void>(context, (_) => const GhostPage(title: 'Link an Android phone', body: PairWizard())),
                    )
                  else
                    SettingRow(
                      icon: _icon(Lucide.rotateCcw),
                      label: 'Check the connection on your phone',
                      hint: const Tr('Once you finish setup on Android, check here for your RCS chats.'),
                      onPress: _checkPhone,
                    ),
                ],
              ),
            // Google-account pairing, all in one place (lib/gm/google_signin_flow.dart): QR pairing is gone from Google
            // Messages signed in to an account.
            PaneSection(
              title: 'Set up Google Messages on this computer',
              description: const Tr('Every conversation in Google Messages shows here, RCS and texts, with their history, pictures and reactions. It takes a couple of minutes, once.'),
              footer: const Tr('The connection is this computer\'s alone: messages go between it and Google, never through Uplink\'s servers. The helper is open source, built on mautrix-gmessages (GNU AGPL).'),
              children: [
                SettingRowBox(child: Padding(
                  padding: EdgeInsets.symmetric(vertical: t.space(2)),
                  child: GoogleSignInFlow(
                    onPair: gm.pairGoogle,
                    onVerifiedPair: PlatformInfo.isMacOS ? gm.pairGoogleVerified : null,
                    onOpenPrivate: () => openPrivately(googleSignInUrl),
                    emoji: gm.emoji,
                    problem: gm.problem,
                  ),
                )),
              ],
            ),
            PaneSection(children: [
              SettingRow(icon: _icon(Lucide.bookOpen), label: 'Keep it running', hint: const Tr('Open at login, staying awake, and using it with your phone.'), onPress: () => push(context, (_) => const GmGuideScreen())),
              SettingRow(icon: _icon(LucideMore.qrCode), label: 'Pair with a QR code instead', hint: const Tr('For Google Messages not signed in to a Google account, where Device pairing still has a QR code scanner.'), onPress: () async {
                try {
                  await gm.pair();
                } catch (e) {
                  if (context.mounted) toast(context, '$e');
                }
              }),
            ]),
          ],
        ]);
      },
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

// --- Your phone -------------------------------------------------------------------------------------------------------

/// The Your phone page: linking one where none is, else the phone paired with and how the two connect.
List<Widget> _phonePage(BuildContext context, DeskSettings d) {
  final link = d.link;
  final phone = link.phone;
  // None linked: linking one is offered, never needed. Once it is, the app opens again on it (lib/desktop/main.dart,
  // DeskHome).
  if (phone == null) {
    return [
      PaneSection(
        title: 'Texts from an Android phone',
        // The computer is whole without a phone: a phone
        // adds its texts, and nothing else of the computer becomes the phone's.
        description: Tr('Optional. Everything else already works on this computer on its own. Link Uplink on your Android phone to read and send its texts here too; with the same Uplink account on both, your chats, friends and circles are the same on each.'),
        children: [
          SettingRow(
            key: const ValueKey('link-phone'),
            icon: _icon(LucideMore.qrCode),
            label: 'Link an Android phone',
            hint: const Tr('Scan a code with the phone. Uplink opens again once it is linked.'),
            onPress: () => push<void>(context, (_) => const GhostPage(title: 'Link an Android phone', body: PairWizard())),
          ),
        ],
      ),
    ];
  }
  return [
    // Which account each is on: the phone's texts come through either way, and one account on both is what keeps the
    // rest the same on each.
    if (Sms.phoneTexts) const _PhoneAccountSection(),
    PaneSection(title: 'Paired with', children: [
      SettingRow(
        icon: _icon(LucideMore.smartphone),
        label: phone.name,
        // How the two are connected lives here alone, with any texts waiting for the phone.
        hint: Text('${linkLine(link)}${d.calls.waiting > 0 ? ' · ${d.calls.waiting} ${d.calls.waiting == 1 ? 'text' : 'texts'} waiting' : ''} · paired ${listWhen(phone.since)}'),
      ),
    ]),
    ConnectionChoice(value: phone.mode, relay: phone.relay, onChanged: (m) => link.setMode(m)),
    PaneSection(
      title: 'If the phone isn\'t found',
      footer: Text('The phone announces itself on the network and this $computerWord looks for it. Where a network keeps the two from finding each other, give the phone\'s address: it is on the phone under Settings › Computers.'),
      children: [SettingRowBox(child: _AddressField(settings: d))],
    ),
    PaneSection(children: [
      SettingRow(
        icon: _icon(Lucide.unlink),
        label: 'Unpair this phone',
        hint: Text('This $computerWord stops showing the phone\'s texts, and the key is deleted from both.'),
        onPress: () => showChoices(context, title: 'Unpair ${phone.name}? Its conversations leave this $computerWord, and the key the two share is deleted.', choices: [
          Choice('Unpair', Lucide.unlink, () async {
            // The key deleted first: where that fails (the Keychain or vault refused), nothing else is let go of, so
            // the phone is never half unpaired, and the person is told (PR #2003's review).
            try {
              await link.unpair();
            } catch (e) {
              if (context.mounted) toast(context, 'Couldn\'t unpair: the key couldn\'t be deleted from this $computerWord. Try again.', tone: GlacierToastTone.danger);
              return;
            }
            d.calls.forget();
            // And where each of its conversations was left: another phone paired later numbers its threads afresh.
            ScrollMemory.forgetAll('sms:');
          }, danger: true),
        ]),
      ),
    ]),
  ];
}

/// Which Uplink account the linked phone is on, beside this computer's ([DeskPhoneAccount]): the same one, said; another,
/// with a way to sign this computer in to it; none, with where the phone signs in.
class _PhoneAccountSection extends StatelessWidget {
  const _PhoneAccountSection();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: DeskPhoneAccount.state,
        builder: (context, phone, _) {
          final mine = Me.instance.username ?? '';
          final Widget row;
          if (phone == null) {
            row = SettingRow(icon: _icon(Lucide.userRound), label: 'Your phone\'s account'.t, hint: const Tr('Said once your phone is connected, with Uplink open on it.'));
          } else if (phone.same) {
            row = SettingRow(
              key: const ValueKey('phone-account-same'),
              icon: _icon(LucideMore.badgeCheck),
              label: '@{name} on both'.tf({'name': phone.username.ifEmpty(mine)}),
              hint: const Tr('The same account on this computer and your phone: your chats, friends and circles are the same on each.'),
            );
          } else if (phone.address.isEmpty) {
            row = SettingRow(
              key: const ValueKey('phone-account-none'),
              icon: _icon(Lucide.userRound),
              label: 'Your phone isn\'t signed in'.t,
              hint: Text('Sign in to @{name} on your phone, in Settings › Me, for your chats, friends and circles to be the same on each. Texts come through either way.'.tf({'name': mine})),
            );
          } else {
            row = SettingRow(
              key: const ValueKey('phone-account-other'),
              icon: _icon(Lucide.userCheck),
              label: 'Use @{name} on this computer too'.tf({'name': phone.username}),
              hint: Text('Your phone is @{phone} and this computer is @{mine}: texts come through either way, but chats, friends and circles stay apart. Signing in here makes this computer @{phone}; keep your recovery words for @{mine} to come back to it.'.tf({'phone': phone.username, 'mine': mine})),
              onPress: () => push<void>(context, (_) => SignInScreen(username: phone.username)),
            );
          }
          return PaneSection(title: 'Account'.t, children: [row]);
        },
      );
}

/// The phone's address, given by hand for a network where it is not found by itself.
class _AddressField extends StatefulWidget {
  const _AddressField({required this.settings});
  final DeskSettings settings;

  @override
  State<_AddressField> createState() => _AddressFieldState();
}

class _AddressFieldState extends State<_AddressField> {
  final _address = TextEditingController();

  /// The address kept has been put in the field: once, so what is typed is not written over.
  bool _read = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_read) return;
    _read = true;
    _address.text = AppState.of(context).choice('peer', '');
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  /// Keeps the address typed (the 'peer' choice) and has the link try it at once; emptied, the phone is looked for
  /// by itself again. Something that is no address and port is said to be so, and not kept.
  void _save() {
    final d = widget.settings;
    final app = AppState.of(context);
    final edit = core.deskPeerEdit(_address.text, app.choice('peer', ''));
    if (edit.action == core.DeskPeerAction.keep) return;
    if (edit.action == core.DeskPeerAction.reject) {
      toast(context, 'That isn\'t an address and a port, like 192.168.1.20:47811', tone: GlacierToastTone.danger);
      return;
    }
    app.set('peer', edit.text);
    d.link.given = [...d.envPeers, if (edit.peer case final peer?) Peer(peer.host, peer.port)];
    d.link.look();
    toast(context, edit.peer == null ? 'The phone is looked for by itself' : 'Saved. Trying it now.');
  }

  @override
  Widget build(BuildContext context) {
    return GlacierInput(
      controller: _address,
      placeholder: '192.168.1.20:47811'.t,
      ariaLabel: 'The phone\'s address and port',
      autoCorrect: false,
      autoCapitalize: TextCapitalization.none,
      size: GlacierFieldSize.md,
      onSubmitted: (_) => _save(),
      onBlur: _save,
    );
  }
}

// --- Kept on this Mac -------------------------------------------------------------------------------------------------

/// What was read from the phone is kept here: how much, and a way to clear it.
List<Widget> _keptPage(BuildContext context, DeskSettings d) {
  d.countKept();
  final k = d.kept;
  final nothing = k == null || k.bytes == 0;
  return [
    PaneSection(
      title: 'Conversations and messages',
      description: Text('The list and the conversations you open are kept on this $computerWord, sealed with your pairing\'s key, so they open at once and are there while your phone is away. Only what is new is fetched from your phone.'),
      children: [
        SettingRow(icon: _icon(Lucide.messageSquare), label: 'Conversations kept', value: Text(k == null ? '' : '${k.conversations}')),
        SettingRow(icon: _icon(Lucide.hardDrive), label: 'Space used', value: Text(k == null ? '' : (k.bytes == 0 ? 'None' : keptSize(k.bytes)))),
      ],
    ),
    PaneSection(
      footer: const Tr('They are read from your phone again as you open them. Unpairing clears them too.'),
      children: [
        SettingRow(
          icon: _icon(Lucide.trash2),
          label: 'Clear what is kept',
          disabled: nothing,
          onPress: nothing
              ? null
              : () => showChoices(context, title: 'Clear the conversations and messages kept on this $computerWord? They are read from your phone again as you open them.', choices: [
                    Choice('Clear what is kept', Lucide.trash2, () async {
                      await d.calls.clearKept();
                      d.countKept(now: true);
                      if (context.mounted) toast(context, 'Cleared');
                    }, danger: true),
                  ]),
        ),
      ],
    ),
  ];
}

// --- Updates ----------------------------------------------------------------------------------------------------------

/// The Mac app's own updates (lib/desktop/updates.dart): where they stand, and a look for one when asked.
List<Widget> _updatesPage(BuildContext context, DeskSettings d) {
  final u = d.updates;
  final here = u?.installed;
  if (u == null || here == null) return const [];
  final action = core.deskUpdateButton(u.phase.name);
  final ready = action == core.DeskUpdateButton.install;
  final busy = action == core.DeskUpdateButton.busy;
  return [
    PaneSection(
      title: 'Uplink for $desktopName',
      footer: const Tr('It updates itself from uplinkmessenger.com: a newer version is fetched behind the screens and put in place when you restart, or the next time you quit.'),
      children: [
        SettingRow(icon: _icon(Lucide.ghost), label: 'This version', value: Text('${here.version} (${here.build})')),
        SettingRow(
          icon: _icon(ready ? Lucide.rotateCcw : Lucide.download),
          // Linux from the .deb (GMFB-32): putting it in place is root's, so the desktop asks for the password first.
          label: ready ? (u.asksPassword ? 'Install and restart' : 'Restart to update') : 'Look for an update',
          hint: Text(u.asksPassword ? '${updateLine(u)}. Your computer asks for your password to install it.' : updateLine(u)),
          disabled: busy,
          onPress: busy ? null : (ready ? u.restart : u.check),
        ),
        if (u.phase == MacUpdatePhase.downloading) SettingRowBox(child: GlacierProgressBar(value: u.progress * 100, ariaLabel: 'Getting the update')),
        // Linux from the .deb (GMFB-32) where the desktop couldn't be asked to install it, or the password wasn't
        // given: the new one is here and checked, and the command is offered to paste into a terminal.
        if (u.installCommand != null)
          SettingRow(
            icon: _icon(Lucide.copy),
            label: 'Copy the install command',
            hint: Text(u.installCommand!),
            onPress: () {
              Clipboard.setData(ClipboardData(text: u.installCommand!));
              toast(context, 'Copied. Paste it into a terminal, then open Uplink again.');
            },
          ),
      ],
    ),
  ];
}

// --- About ------------------------------------------------------------------------------------------------------------

List<Widget> _aboutPage(BuildContext context, DeskSettings d, AppState app) {
  return [
    PaneSection(title: 'Uplink for $desktopName', children: [
      SettingRow(icon: _icon(Lucide.ghost), label: 'Version', value: Text(d.link.app), onPress: () => versionTapped(context, app, updateRow: 'Look for an update', check: d.updates?.installed == null ? null : d.updates!.check)),
      // The release notes again (lib/ui/shell/whats_new.dart).
      SettingRow(icon: _icon(Lucide.sparkles), label: 'What\'s new', onPress: () => showWhatsNew(context)),
      SettingRow(icon: _icon(Lucide.bookOpen), label: 'Help and docs', onPress: openDocs),
      // Only with a phone linked: a computer of its own sends and receives itself.
      if (d.link.phone != null) SettingRow(
        icon: _icon(LucideMore.smartphone),
        label: 'Your phone sends and receives',
        hint: Text('This $computerWord shows what your phone has and sends through it, sealed between the two. A relay, where one is used, only ever carries sealed data.'),
      ),
      SettingRow(
        icon: _icon(Lucide.lock),
        label: 'What this $computerWord keeps',
        hint: Text('The pairing, your choices here, and the conversations you have read, sealed with the pairing\'s key so nothing else on it can read them. Settings › Kept on this $computerWord clears them.'),
      ),
    ]),
    aboutLicences(),
  ];
}
