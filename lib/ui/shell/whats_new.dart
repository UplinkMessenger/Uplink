import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../app_state.dart';
import '../../art/app_icon.dart';
import 'package:uplink_plugin_sdk/plugin_icon.dart';
import '../../changelog.dart';
import '../../kit/settings_type.dart';
import '../../sms.dart' show Sms;
import '../circles/members_drawer.dart' show showMembersDrawer;
import '../common/common.dart' show GhostLogo;
import 'drawer_head.dart' show DrawerHead, DrawerHeading;
import '../../app_version.dart' show appVersion;
import '../people/special_badges.dart' show uplinkLogoIcon;
import '../../store_build.dart';

/// What's new: the release notes (lib/changelog.dart) in the app's drawer, once after each update and again from
/// Settings › About.

/// The version whose notes were last shown (or that was first installed), kept with the device's choices.
const changelogSeenKey = 'changelog_seen';

/// Shows what came since this device last saw the notes, where anything did: called once the app's frame is up. A new
/// install shows nothing (it has nothing new to it yet) and starts from the version it is. Notes are marked
/// seen as they are shown, so they come up once.
Future<void> showWhatsNewIfUpdated(BuildContext context, {String current = appVersion}) async {
  final app = AppState.of(context);
  final window = core.releaseWindow((
    versions: [for (final r in changelog) r.version], seen: app.choice(changelogSeenKey, ''), current: current,
    most: 5, automatic: true, store: StoreBuild.on, remote: Sms.remote, onboarded: app.flag('onboarded', fallback: false),
  ));
  if (window.remember) app.set(changelogSeenKey, current);
  final notes = [for (final i in window.places) changelog[i]];
  if (notes.isEmpty || !context.mounted) return;
  await showWhatsNew(context, notes);
}

/// [notes] in the drawer, newest first; the newest release's when none are given.
Future<void> showWhatsNew(BuildContext context, [List<ReleaseNotes>? notes]) {
  final shown = notes ?? changelog.take(1).toList();
  return showMembersDrawer(
    context,
    title: 'What\'s new',
    subtitle: shown.length == 1 ? 'Uplink ${shown.single.version}' : 'Since you last looked',
    face: const GhostLogo(size: 40),
    list: (_) => WhatsNewList(notes: shown),
  );
}

/// The mark a note is shown with: read from what
/// the note is about, its name before a colon first ("Record call: …") and then its words, so the notes stay plain lines
/// in lib/changelog.dart. The first rule that matches wins; a sparkle where none does.
LucideIcon noteIcon(String note) {
  final colon = note.indexOf(':');
  final title = (colon > 0 && colon < 40 ? note.substring(0, colon) : '').toLowerCase();
  final all = note.toLowerCase();
  for (final words in [title, all]) {
    if (words.isEmpty) continue;
    for (final (keys, icon) in _noteIcons) {
      if (keys.any(words.contains)) return icon;
    }
  }
  return Lucide.sparkles;
}

final List<(List<String>, LucideIcon)> _noteIcons = [
  (['username reservation', 'secondary username', 'linked username'], Lucide.atSign),
  (['portfolio chart', 'balance ledger', 'activity groups changes'], LucideMore.chartColumn),
  (['receive shows your account', 'usdc recipient', 'stardust purchase', 'buy stardust'], LucideMore.wallet),
  (['wallet needs mon', 'send or withdraw mon', 'mainnet address', 'open wallet below contacts'], LucideMore.wallet),
  (['open plugins from settings'], Lucide.store),
  (['hide chats behind a separate pin'], Lucide.lock),
  (['receiving the same voice mms'], Lucide.mic),
  (['when you first choose a username'], Lucide.atSign),
  (['in a linked chat'], Lucide.messageSquare),
  (['share encrypted parts of a file'], Lucide.folder),
  (['the optional torrents plugin'], Lucide.magnet),
  (['work apps now sync api keys'], Lucide.shieldCheck),
  (['add or change a key for sentry'], Lucide.refreshCw),
  (['circle invites and several settings pages'], Lucide.gauge),
  (['links to notion, sentry, vercel'], Lucide.link),
  (['change a status or take an issue'], Lucide.squarePen),
  (['pick how work links look'], Lucide.layoutList),
  (['that your other apps still answer'], Lucide.refreshCw),
  (['your android phone sets it up too'], Lucide.smartphone),
  (['link whatsapp with an eight-letter code'], LucideMore.qrCode),
  (['the icons on your rail are larger'], Lucide.panelLeft),
  (['screens say less and are easier'], Lucide.feather),
  (['spaces run on a new engine'], Lucide.gauge),
  (['current logo in the connect ring'], Lucide.send),
  (['is now the same on your others'], Lucide.laptop),
  (['your look comes along too'], Lucide.palette),
  (['stay that way on every device'], Lucide.users),
  (['you change with no connection'], Lucide.wifi),
  (['someone else who signs in on a device'], Lucide.shield),
  (['the connect ring shows the apps'], Lucide.link),
  (['your android phone is signed in too'], Lucide.smartphone),
  (['telegram signs in on your phone'], Lucide.link),
  (['every slack workspace you use'], Lucide.messageSquare),
  (['if you use uplink in another language'], LucideMore.languages),
  (['when your android texts are already'], Lucide.laptop),
  (['discord connects again'], LucideMore.qrCode),
  (['open their own sign-in page inside uplink'], LucideMore.appWindow),
  (['set up a new computer in one window'], Lucide.laptop),
  (['connect another app from the ring'], Lucide.link),
  (['x and messenger follow recent changes'], Lucide.messageSquare),
  (["remove a community's tl;dr dashboard"], Lucide.trash2),
  (['a phone paired under the app'], Lucide.unlink),
  (['uplink rests when you look away'], Lucide.pause),
  (['search answers as you type'], Lucide.search),
  (['sending big files, cutting photos'], Lucide.gauge),
  (['see the files uplink has kept'], Lucide.hardDrive),
  (['an upload that meets a problem'], Lucide.refreshCw),
  (['a see-through picture keeps'], Lucide.image),
  (['orbit brings 17 new sounds'], LucideMore.headphones),
  (['your callsign is', 'four-note callsign', 'new callsign follows'], Lucide.waves),
  (['hold send to say it louder'], Lucide.send),
  (['watch your callsign'], Lucide.circleUser),
  (['the opening animation on mac'], Lucide.laptop),
  (['point at the uplink logo'], Lucide.waves),
  (['a busy chat does far less work'], Lucide.gauge),
  (['long member lists'], Lucide.users),
  (['connections it gave up on'], Lucide.wifi),
  (['one soft highlight'], Lucide.palette),
  (['more of uplink moves'], Lucide.feather),
  (['the animations from 0.15.18'], Lucide.gauge),
  (['your reaction shows once'], LucideMore.smile),
  (['stickers made with image plugins'], Lucide.image),
  (['uplink moves with you', 'asks for less motion'], Lucide.palette),
  (['replies, edits, attachments and suggestions'], Lucide.messageSquare),
  (['sent and read ticks'], Lucide.checkCheck),
  (['people move to their new places'], Lucide.volume2),
  (['less than half the memory', 'moving between chats'], Lucide.gauge),
  (['circle invites show', 'open my access'], Lucide.ticket),
  (['paid chats show'], Lucide.messageSquare),
  (['circle owners can preview'], Lucide.settings),
  (['stardust for two invite links'], Lucide.link),
  (['temporary graphics memory'], Lucide.gauge),
  (['animated pngs keep'], Lucide.image),
  (['improved protection for saved credentials'], Lucide.shieldCheck),
  (['leave discord voice channels', 'joining discord'], Lucide.volume2),
  (['cpu spikes', 'uses less cpu'], Lucide.gauge),
  (['telegram updates the chat list'], Lucide.messageSquare),
  (['quitting uplink'], Lucide.laptop),
  (['saving large settings files'], Lucide.hardDrive),
  (['background summaries', 'apple intelligence handles'], Lucide.brain),
  (['phones reuse saved summaries'], Lucide.smartphone),
  (['choose a language once', 'all 27 languages'], LucideMore.languages),
  (['customize your tl;dr dashboard'], Lucide.layoutGrid),
  (['automatic summaries use only'], Lucide.brain),
  (['tl;dr reuses'], Lucide.gauge),
  (['phones with desktop summaries'], Lucide.smartphone),
  (['more of the app is translated'], LucideMore.languages),
  (['the profiler'], Lucide.gauge),
  (['host a relay for several'], Lucide.laptop),
  (['personal tl;dr dashboard'], Lucide.layoutGrid),
  (['filter the weekly digest'], Lucide.listFilter),
  (['use command-k'], Lucide.search),
  (['automatic summaries share'], Lucide.brain),
  (['start a discord thread'], Lucide.messageSquare),
  (['start private thread'], Lucide.lock),
  (['open archived threads'], Lucide.archive),
  (['reopen an archived thread'], Lucide.refreshCw),
  (['outgoing messages appear dimmed'], Lucide.send),
  (['open view summary progress'], Lucide.listTree),
  (['weekly catch-up'], Lucide.calendarDays),
  (['see who said what'], Lucide.refreshCw),
  (['choose very high', 'a brain icon'], Lucide.brain),
  (['voice calls redraw'], Lucide.mic),
  (['slack dms'], Lucide.messageSquare),
  (['reply attachments'], Lucide.link),
  (['pick people with'], Lucide.users),
  (['slack threads'], Lucide.hash),
  (['open a discord thread'], Lucide.messageSquare),
  (['mentions & replies'], Lucide.bell),
  (['chat map colors'], Lucide.listTree),
  (['larger on-device model'], Lucide.brain),
  (['send summaries to phone'], Lucide.smartphone),
  (['linked chats show'], Lucide.link),
  (['satellite hud sounds'], Lucide.bell),
  (['desktop updates work'], Lucide.laptop),
  (['open the chat map'], Lucide.listTree),
  (['read longer summaries'], Lucide.messageSquare),
  (['reorder circle roles'], Lucide.shieldCheck),
  (['who is live in a circle'], Lucide.users),
  (['chat and recording studio'], Lucide.mic),
  (['follow a topic across chats'], Lucide.messageSquare),
  (['whisper to one person'], LucideMore.headphones),
  (['preview all 17 sounds'], Lucide.bell),
  (['typing activity in the sidebar'], Lucide.feather),
  (['reopen your vault'], Lucide.lock),
  (['try on crystal valley'], Lucide.store),
  (['wear the pieces together'], Lucide.palette),
  (['the launch animation'], Lucide.laptop),
  (['the update banner now runs'], Lucide.laptop),
  (['invite people opens'], Lucide.userPlus),
  (['pictures in a files grid'], Lucide.folderOpen),
  (['a name takes the color'], Lucide.users),
  (['navigation rail now share'], Lucide.smartphone),
  (['hover over a reaction'], LucideMore.smile),
  (['the message box has'], Lucide.messageSquare),
  (['the send button is circular'], Lucide.send),
  (['find community plugins'], pluginIcon),
  (['submit a plugin at'], Lucide.send),
  (['team uplink reviewers'], Lucide.shieldCheck),
  (['orbit is now the default'], Lucide.palette),
  (['sign in or create an account in a wider'], Lucide.laptop),
  (['sign in with your username and password'], Lucide.smartphone),
  (['direct messages now line up'], Lucide.messageSquare),
  (['floating islands'], Lucide.image),
  (['storage now lines up'], Lucide.hardDrive),
  (['give codex a coding task'], Lucide.bot),
  (['switch between focus + inbox'], Lucide.layoutGrid),
  (['pick up a draft'], Lucide.refreshCw),
  (['choose which plugin settings'], Lucide.settings),
  (['shrink the desktop window'], Lucide.laptop),
  (['send a sticker from the new uplink'], LucideMore.smile),
  (['circle spaces on phones'], Lucide.users),
  (['search contacts or new message'], Lucide.search),
  (['right-click a message'], Lucide.ellipsis),
  (['choose a local ai model'], Lucide.layoutGrid),
  (['while your device syncs'], Lucide.refreshCw),
  (['chat bubbles take up less room'], Lucide.folderOpen),
  (['graphite brings'], Lucide.palette),
  (['signing in and creating'], Lucide.keyRound),
  (['the tl;dr dashboard puts'], Lucide.layoutGrid),
  (['my files has'], Lucide.folderOpen),
  (['text is 5% larger'], Lucide.text),
  (['new transitions follow'], Lucide.feather),
  // 0.13.73: the app lock's second step (lib/app_lock), reactions you give most (lib/chat/reaction_usage.dart), chat links on computers, Deafen on Windows.
  (['a second step for the app lock'], Lucide.keyRound),
  (['your reactions first'], LucideMore.smile),
  (['same person on computers'], Lucide.users),
  (['deafen on windows'], Lucide.volume2),
  // 0.13.72: PR #2003, private files (lib/desktop/private_files.dart) and the relay's persistence.
  (['safer files on computers'], Lucide.lock),
  (['steadier relays'], Lucide.database),
  // 0.13.71: uplinkmessenger.com in links (lib/site.dart); the computer's own vault for secrets (lib/desktop/system_vault.dart).
  (['links say uplinkmessenger.com'], Lucide.link),
  (['safer keys on windows and linux'], Lucide.shieldCheck),
  // 0.13.70: the chat map's summaries, TL;DR's, off unless chosen (lib/topics/chat_topics.dart).
  (['summaries on the chat map'], Lucide.listTree),
  // 0.13.69: chat map topics (lib/topics/chat_topics.dart), moving channels (lib/inbox/workspace_layout.dart), who is in a
  // Discord voice channel (the helper's fix), and the Discord cloner (lib/discord_clone/).
  (['chat map topics'], Lucide.listTree),
  (['move channels'], Lucide.gripVertical),
  (['who is in discord voice'], Lucide.users),
  (['discord cloner'], Lucide.copy),
  // 0.13.68: Discord voice channels joined as the person, through the Discord helper (lib/inbox/discord_voice.dart).
  (['talk in discord voice channels'], Lucide.volume2),
  // 0.13.67: tips and pay to DM me (lib/stardust/tips.dart, GMFB-161), storage pay (GMFB-158), relay proofs (GMFB-160),
  // no walkthrough, the quicker loading screen, the computer's card, and the feedback batch (GMFB-157, 166–174).
  (['tip stardust'], Lucide.wandSparkles),
  (['pay to dm me'], Lucide.ticket),
  (['paid for the storage you give'], Lucide.hardDrive),
  (['relay rewards anyone can check'], Lucide.shieldCheck),
  (['no walkthrough at sign-up'], Lucide.userPlus),
  (['opens sooner'], Lucide.gauge),
  (['a card on a computer'], Lucide.panelLeft),
  (['rail folders on every device'], Lucide.folder),
  (['profiles open from a face'], Lucide.userRound),
  (['a plugins group in settings'], pluginIcon),
  (['quieter summaries'], Lucide.eyeOff),
  (['someone joins your call'], Lucide.volume2),
  (['web app catches up'], Lucide.refreshCw),
  (['toggles are easy to see'], Lucide.check),
  // 0.13.66: what loads drawn as bones of its own layout (lib/ui/common/boned.dart), and startup's reads side by side.
  (['skeletons while things load'], Lucide.layoutList),
  (['quicker to open'], Lucide.gauge),
  // 0.13.65: a circle's space open to websites (CircleSpace.web).
  (['circle\'s space on your website'], Lucide.globe),
  // 0.13.64: what a removed device lets go of (lib/account, lib/files), starting over (lib/account/recovery.dart), the look
  // into a video before it plays (lib/files/media_inside.dart), received files and signing out (lib/files/received_file.dart,
  // lib/inbox), authors' signatures in spaces, and nameplates at rest.
  (['removed means removed'], Lucide.smartphone),
  (['starting over, even if interrupted'], Lucide.refreshCw),
  (['videos that are what they say'], Lucide.film),
  (['stricter with received files'], Lucide.shieldCheck),
  (['signed out, and cleared'], Lucide.logOut),
  (['signed by who wrote it'], Lucide.penLine),
  (['encryption, reviewed again'], Lucide.lock),
  (['calmer and lighter'], Lucide.pause),
  (['plugins from a file on linux'], pluginIcon),
  (['claude\'s browser starts again'], Lucide.bot),
  // 0.13.63: programs sent on a network not opened from the chat (lib/files/received_file.dart), and a username signed
  // for only where it is this install's own (lib/me/me.dart, lib/me/name_chain.dart).
  (['safer files from other networks'], Lucide.shieldCheck),
  (['your username, signed only by you'], Lucide.atSign),
  // 0.13.62: the computer on its own (lib/standalone, desk_texts.dart), the command palette, the profile island, the
  // automod (lib/automod), helpers fetched when switched on (lib/inbox/helper_store.dart), the audits' fixes and the
  // performance audit's first three.
  (['a computer on its own'], Lucide.laptop),
  (['go anywhere with one press'], Lucide.search),
  (['you, at the foot of the list'], Lucide.circleUser),
  (['an automod for circles and spaces'], Lucide.shieldCheck),
  (['networks when you want them'], Lucide.download),
  (['more networks on linux', 'on linux x86-64, connect'], Lucide.network),
  (['a security review, and its fixes'], Lucide.lock),
  (['signing out means signed out'], Lucide.logOut),
  (['my files beside a linked phone'], Lucide.folderOpen),
  (['lighter while it runs'], Lucide.gauge),
  // 0.13.61: what the live suite on Uplink's relays found and was fixed: friend requests declined and crossed
  // (lib/friends/buddies.dart, lib/net/switchboard.dart), an account's devices on two relays (lib/net/homes.dart), a
  // username given up (lib/me/me.dart), circle keys, rules and history (lib/circles/circles.dart, lib/voice/hangout.dart),
  // Files in the browser (sharedHubHere) and Tor's onion (Tunnel.dialWithin).
  (['friend requests that land'], Lucide.userCheck),
  (['phone and computer on two relays'], Lucide.smartphone),
  (['a username given up'], Lucide.atSign),
  (['keys for newcomers'], Lucide.keyRound),
  (['circle rules kept'], Lucide.shieldCheck),
  (["history in someone's own words"], Lucide.messageSquare),
  (['files in the browser'], Lucide.folderOpen),
  (['tor to the onion'], Lucide.globe),
  // 0.13.60: the "Verified on Monad" pill (2dd20afd), the comment permission (0f0de0e4), SDK cards in messages
  // (cdd47379), the Discord voice bot gone (bb100d55), and usage reports that say what failed and where (17a6dd8a).
  (['verified on monad'], LucideMore.badgeCheck),
  (['leaders post, everyone comments'], LucideMore.messageCircle),
  (['cards in messages'], Lucide.layoutGrid),
  (['discord without the voice bot'], Lucide.hash),
  (['clearer usage reports'], LucideMore.chartColumn),
  // 0.13.59: the Claude chat's model and effort, Stop in its thread's box, its tasks by where they stand and archived,
  // its questions marked (lib/claude/), its reconnects, members lists after kicks and blends (lib/circles/circles.dart),
  // the thread beside a chat dragged wider (lib/ui/shell/shell.dart), and a username on its way to Monad read again.
  (['model and effort for claude'], Lucide.gauge),
  (['stop in the thread'], Lucide.square),
  (['tasks sorted for claude'], Lucide.archive),
  (['questions only when asked'], Lucide.bot),
  (['claude reconnects'], Lucide.refreshCw),
  (['members lists that stay right'], Lucide.users),
  (['a resizable thread'], Lucide.messageSquare),
  (['username on monad, unstuck'], LucideMore.badgeCheck),
  // 0.13.58: usernames on Monad (lib/me/name_chain.dart), the wallet on Monad alone, the wallet page without its top bar
  // (lib/ui/wallet/) and the MIT licence (LICENSE).
  (['usernames on monad'], LucideMore.badgeCheck),
  (['a wallet on monad alone'], LucideMore.wallet),
  (['a cleaner wallet page'], LucideMore.wallet),
  (['open source under mit'], Lucide.scrollText),
  // 0.13.57: the wallet page and withdrawing to any address (lib/ui/wallet/wallet_home.dart), held chats in the filter's
  // menu (lib/ui/chat/conversations.dart), a circle's three latest threads (lib/ui/circles/circle_view.dart), the bigger
  // window (macos/, windows/) and the recovery words before the popups (lib/ui/shell/window_chrome.dart).
  (['wallet page'], LucideMore.wallet),
  (['withdraw to any address'], Lucide.send),
  (['held chats in the filter'], Lucide.listFilter),
  (['top threads only'], Lucide.messageSquare),
  (['a bigger window'], Lucide.maximize),
  (['recovery words first'], Lucide.keyRound),
  // 0.13.56: pictures, files and the browser in the Claude chat (lib/claude/claude_runner.dart,
  // lib/claude/claude_browser.dart), My files on the rail (lib/ui/shell/nav_rail.dart), the title strip before the app
  // (lib/desktop/ui/desk_title_bar.dart) and the Stardust sheet (lib/ui/people/souls.dart).
  (['pictures for claude'], Lucide.image),
  (['claude browses the web'], Lucide.globe),
  (['my files on the rail'], Lucide.folder),
  (['quieter sign-up'], Lucide.userPlus),
  (['stardust in icons'], LucideMore.wallet),
  // 0.13.55: the message's hover bar kept in the list (lib/ui/chat/message_hover_bar.dart), Home in the rail's scroll
  // (lib/ui/shell/nav_rail.dart), Settings' sections as cards (lib/ui/settings/settings.dart), a keyless computer leaving Claude
  // tasks to one with a key (lib/claude/claude_runner.dart) and Android's status strip (lib/ui/shell/shell.dart).
  (['message buttons in view'], Lucide.messageSquare),
  (['home scrolls with the rail'], uplinkLogoIcon),
  (['settings list like your chats'], Lucide.settings),
  (['claude on the right computer'], Lucide.laptop),
  (['android status bar'], Lucide.smartphone),
  // 0.13.54: the profile panel (lib/ui/people/profile_bubble.dart), rail folders (lib/ui/shell/rail_folders.dart), Discord servers
  // chosen and muted (lib/inbox/workspaces.dart), the typing quill (lib/chat/typing.dart), TL;DR's summarizing card
  // (lib/ui/tldr/tldr_dashboard.dart), the Claude chat pinned (lib/claude/claude_network.dart), friend requests counted
  // (lib/friends/buddies.dart) and Stardust from Uplink's relay (lib/me/me.dart).
  (['profile panel'], Lucide.circleUser),
  (['rail folders'], Lucide.folder),
  (['choose your discord servers'], Lucide.listChecks),
  (['discord mutes'], GhostIcons.bellOff),
  (['typing quill'], Lucide.feather),
  (['summarizing on tl;dr'], Lucide.wandSparkles),
  (['pin claude'], Lucide.pin),
  (['friend requests:'], Lucide.userPlus),
  (['stardust everywhere the same'], LucideMore.wallet),
  // 0.13.53: Discord servers as workspaces (lib/inbox/workspaces.dart), Stardust in Settings › Wallet
  // (lib/ui/wallet/wallet_screen.dart), and the Claude chat in its threads, stopped or stepped into there, with its own
  // face and online (lib/claude/claude_runner.dart, lib/claude/claude_dm.dart).
  (['discord servers on the rail'], Lucide.layoutGrid),
  (['stardust in settings'], LucideMore.wallet),
  (['claude in its threads'], Lucide.bot),
  (['stop or step in'], Lucide.circleStop),
  (['claude online'], Lucide.circleDot),
  // 0.13.52: Stardust v2, the chain the only ledger (lib/stardust/stardust_v2.dart), Stardust on the explorer
  // (lib/ui/wallet/stardust_links.dart) and the Claude chat (lib/claude/claude_dm.dart).
  (['stardust in your wallet'], LucideMore.wallet),
  (['stardust on monadscan'], Lucide.externalLink),
  (['a claude chat'], Lucide.bot),
  // 0.13.44: Settings › VPN's wallet section (lib/ui/network/vpn_page.dart), the week's wallet wait skipped for the next 1,000
  // accounts (relay f2cec12), and the docs audited with the book beside them (website/public/docs).
  (['why the vpn needs a wallet'], LucideMore.qrCode),
  (['withdraw stardust sooner'], Lucide.hourglass),
  (['the guide, complete'], Lucide.bookOpen),
  // 0.13.43: the VPN on the title strip (lib/ui/network/vpn_pill.dart), the wallet made from the account
  // (lib/wallet/own_wallet.dart), Stardust withdrawn and deposited (lib/ui/wallet/stardust_move.dart), and Notes as one
  // note (uplink_notes, first out in this release).
  (['vpn in the title bar'], Lucide.globe),
  (['uplink wallet built in'], LucideMore.wallet),
  (['stardust to your wallet'], Lucide.arrowDownToLine),
  (['notes is one note'], Lucide.fileText),
  // 0.13.45: Invite friends (lib/ui/people/referral_page.dart) and the welcome gift shown locked (lib/me/locked_souls.dart).
  // 0.13.51: paid circles (lib/circles/paid_circle.dart, lib/ui/circles/circle_paid.dart), a Telegram group's members
  // (lib/ui/inbox/group_members.dart) and a friend's invite code at sign-up (lib/standalone/welcome.dart).
  (['paid circles'], Lucide.ticket),
  (['members of telegram groups'], Lucide.users),
  (['an invite code at sign-up'], Lucide.userPlus),
  // 0.13.50: Qwen on the device (lib/ai/qwen.dart, TL;DR's bar and replies), merged chats (lib/inbox/merged_chats.dart)
  // and the Notes row's Markdown preview (lib/ui/chat/conversations.dart).
  (['summaries and replies on your device'], Lucide.brain),
  (['one person, one chat'], Lucide.link2),
  (['notes shows your note'], Lucide.fileText),
  // 0.13.49: online in Uplink is online in Slack (lib/inbox/inbox.dart onlineInUplink; native/bridges/slack active.go).
  (['online in slack too'], Lucide.userCheck),
  // 0.13.48: Slack apps' cards (lib/ui/inbox/inbox_cards.dart) and workspace chats kept out of Messages.
  (['alert cards from slack'], Lucide.triangleAlert),
  (['slack chats in their workspace'], Lucide.layoutGrid),
  // 0.13.47: Slack workspaces (lib/inbox/workspaces.dart, lib/ui/workspace/).
  (['slack workspaces on the rail'], Lucide.layoutGrid),
  (['laid out like a circle'], Lucide.hash),
  (['several slack workspaces'], LucideMore.circlePlus),
  (['edit your slack messages'], Lucide.penLine),
  (['earn stardust'], Lucide.wandSparkles),
  (['invite card'], Lucide.ticket),
  (['wallet in settings'], LucideMore.wallet),
  (['vpn signs once'], Lucide.keyRound),
  (['invite friends'], Lucide.userPlus),
  (['stardust waiting for you'], Lucide.lock),
  // The TL;DR dashboard (lib/ui/tldr/tldr_dashboard.dart): out in 0.13.42 with no note of its own, so named in the next
  // release's.
  (['tl;dr dashboard'], Lucide.layoutGrid),
  // 0.13.42: the relay map moves (lib/ui/network/world_tiles.dart), a hosted relay's zone city (lib/relay_host/zone_place.dart).
  (['relay map you can move'], Lucide.zoomIn),
  (['your relay on the map'], Lucide.mapPin),
  // 0.13.41: Home in Uplink's mark (lib/ui/shell/shell.dart goHome).
  (['home: the uplink button'], uplinkLogoIcon),
  // 0.13.40: Slack's thread replies and the held rows (lib/inbox/account_helper.dart, lib/ui/chat/list_order.dart).
  (['chat list in order'], Lucide.listOrdered),
  // 0.13.39: the account's own room (lib/net/own_room.dart), the relay map's diamonds, a Fold's members.
  (['chats that match on every device'], Lucide.refreshCw),
  (['your relays on the map'], Lucide.mapPin),
  (['members on a folding phone'], Lucide.users),
  // 0.13.38: the title strip's shield (lib/ui/network/relay_pill.dart).
  (['privacy behind one shield'], Lucide.shieldCheck),
  // 0.13.37: the least version let on (lib/net/required_version.dart).
  (['updates when they\'re needed'], Lucide.download),
  // 0.13.36: notifications that say who wrote and what (a closed Android phone, the Mac), RCS business chats, and
  // the relays' lost space messages.
  (['notifications that say who wrote'], Lucide.bell),
  (['every unread message'], Lucide.listChecks),
  (['reply from a notification'], LucideMore.reply),
  (['notifications on a mac'], Lucide.laptop),
  (['message sound for friends'], Lucide.volume2),
  (['business chats over rcs'], Lucide.store),
  (['space messages that reached nobody'], Lucide.messageSquare),
  // 0.13.35: the Mac's dock count, and news bringing an archived conversation back.
  (['dock count'], Lucide.bell),
  (['new message in an archived chat'], Lucide.archiveRestore),
  // 0.13.34: starting over with new keys.
  (['start over with new keys'], Lucide.keyRound),
  // 0.13.33: a big drive given to circles' files.
  (['big drives for circles'], Lucide.hardDrive),
  // 0.13.32: grants kept up to date in the background, a remote relay's drives.
  (['grants kept up to date'], Lucide.refreshCw),
  (['every drive on a relay'], Lucide.hardDrive),
  // 0.13.31: relay offers said in the circle, a remote relay's first circle kept, pairing by name and code, Save.
  (['relay offers in the circle'], Lucide.megaphone),
  (['circles for a relay on another device'], Lucide.circleCheck),
  (['pairing a relay on another device'], Lucide.link),
  (['relay setup ends on save'], Lucide.settings),
  // 0.13.30: a circle relay's room counted in its circles' Files spaces.
  (['circle relay storage'], Lucide.hardDrive),
  // 0.13.29: a hosted relay offered to its circles, its dashboard, and one left waiting on Uplink Relay.
  (['relay offered to your circles'], Lucide.circleCheck),
  (['relay dashboard'], Lucide.layoutGrid),
  (['relay left waiting'], Lucide.play),
  // 0.13.28: circle relays (hosted, in Uplink Relay, on a server, as the fallback, shared with everyone), blends fixed.
  (['host a relay'], Lucide.hardDrive),
  (['uplink relay'], Lucide.menu),
  (['relay on a server'], Lucide.database),
  (['circles when relays are down'], Lucide.wifiOff),
  (['relay for everyone'], Lucide.share2),
  (['blend messages delivered'], Lucide.send),
  // 0.13.27: a space's chat follows the app to another relay.
  (['chats on another relay'], Lucide.messageSquare),
  (['pictures to friends on other relays'], Lucide.image),
  // 0.13.26: the title strip on Windows, eleven more relays, the map from tiles, the Mac's relay map opening again.
  (['title bar on windows'], Lucide.panelLeft),
  (['fastest relay'], Lucide.gauge),
  (['eleven more relays'], Lucide.network),
  (['real map'], Lucide.mapPin),
  (['relay map opens'], Lucide.mapPinned),
  // 0.13.25: missed circle messages fetched, safety numbers, post-quantum circles, sealed circle files, the relay map's
  // popunder, decorations kept, the date for older builds.
  (['missed messages fetched'], Lucide.refreshCw),
  (['safety numbers'], Lucide.shieldCheck),
  (['circle files sealed'], Lucide.folder),
  (['decorations kept'], Lucide.wandSparkles),
  (['update older devices'], Lucide.calendarX),
  // 0.13.24: Uplink's relays as one network.
  (['circles across relays'], Lucide.users),
  (['one network'], Lucide.globe),
  // 0.13.23: circle keys renewed weekly and by hand, a friend's new device said, the phone link's keys, the hover delay.
  (['circle keys renewed'], Lucide.keyRound),
  (["a friend's new device"], Lucide.smartphone),
  (['phone link keys'], Lucide.laptop),
  (['hover delay'], Lucide.hourglass),
  // Before the plainer words below: an open space is not any space, and a line of fixes names many things.
  (['open space'], Lucide.compass),
  // Blends, spaces shared by several circles: a group of groups.
  (['blend'], Lucide.group),
  // The look Runestone and its textures: a quest's scroll, as the look's own mark is.
  (['runestone'], Lucide.scrollText),
  // The looks and what each is drawn with: a palette, as making
  // a look of your own is marked. After Runestone's, so its own notes keep the scroll.
  (['textures', 'four looks', 'two looks'], Lucide.palette),
  // Uplink's own look in graphite, its side told apart by tone and its rows running the side's width: the dark
  // theme's own mark, and a sidebar's.
  (['graphite'], Lucide.sunMoon),
  (['sidebar rows'], Lucide.panelLeft),
  // 0.13.11 (tintin's batch): downloads, calls beside other apps' sound, Settings folded, reactions, dates.
  (['faster downloads'], LucideMore.download),
  (['other apps alone'], Lucide.audioLines),
  (['settings in nine'], Lucide.settings),
  (['reactions'], LucideMore.smile),
  (['dates on'], Lucide.calendarDays),
  // 0.13.19: the relay reached again.
  (['connected again'], Lucide.refreshCw),
  // 0.13.22: updates past Tor, the relay map, relays added by hand, quotes' bars.
  (['quicker updates'], LucideMore.download),
  (['relay map'], Lucide.globe),
  (['one network'], Lucide.network),
  (['your own relays'], Lucide.mapPin),
  (['reply quotes'], Lucide.textQuote),
  // 0.13.21: the relay pill and web, 6-hour prekeys, the dots twice as big.
  (['relay status'], Lucide.network),
  (['fresher conversation keys'], Lucide.keyRound),
  (['bigger status dots'], Lucide.circleDot),
  (['routes in settings'], Lucide.route),
  (['weekly circle keys'], Lucide.keyRound),
  (['tor bubble'], Lucide.shieldCheck),
  // 0.13.18: a space's month kept on the device, and the relay handing over only what was missed.
  (['a month in spaces'], Lucide.history),
  (['quicker catch-up'], Lucide.gauge),
  // 0.13.17: post-quantum sealing, Settings › Security, nameplates drawn once, space messages kept, a month's catch-up.
  (['post-quantum'], Lucide.squareRadical),
  (['security in settings'], Lucide.shieldCheck),
  (['faster nameplates'], Lucide.gauge),
  (['nothing lost in spaces'], Lucide.refreshCw),
  (['longer catch-up'], Lucide.history),
  // 0.13.16: Claude answering in threads, and the account's own messages reaching its other devices.
  (['claude in threads'], Lucide.messageSquareQuote),
  (['messages in sync'], Lucide.refreshCw),
  // 0.13.15: Tor and the relay hop, the leaks closed, satellite.im, call views, Mac call sound, headsets, Plugins, the hover bar.
  (['hide from your relay'], Lucide.eyeOff),
  (['fewer leaks'], Lucide.lock),
  (['satellite.im', 'uplinkmessenger.com'], Lucide.globe),
  (['call views'], Lucide.layoutGrid),
  (['clearer mac calls'], Lucide.audioLines),
  (['plugins in settings'], pluginIcon),
  (['hover bar'], LucideMore.smile),
  (['smaller status dots'], Lucide.circleDot),
  // 0.13.14: masking this device's address, and link previews fetched by the relay.
  (['mask my ip'], Lucide.shieldCheck),
  (['private link previews'], Lucide.link),
  // 0.13.13: a circle's new key on a removal (GMFB-26), and the rail's round marks.
  (['new circle key'], Lucide.keyRound),
  (['rail icons'], Lucide.panelLeft),
  // 0.13.12 (tintin's second batch and the day's fixes): each note named for what it brought.
  (['edit a message'], Lucide.pencil),
  (['menus beside'], Lucide.panelLeft),
  (['pin a message'], Lucide.pin),
  (['thread cards'], Lucide.messageSquareQuote),
  (['music activity'], LucideMore.music),
  (['emoticons'], LucideMore.smile),
  (['rail labels'], Lucide.panelLeft),
  (['network address'], Lucide.shieldCheck),
  (['bluetooth'], LucideMore.headphones),
  (['ai model'], Lucide.wandSparkles),
  // The Wallet plugin and what it holds (lib/wallet).
  (['wallet', 'usdc'], LucideMore.wallet),
  (['language'], LucideMore.languages),
  (['fixes'], Lucide.listChecks),
  (['replies on'], LucideMore.reply),
  (['share screen'], LucideMore.screenShare),
  (['splash'], LucideMore.rocket),
  // Keyboard shortcuts (GMFB-41).
  (['keyboard shortcuts'], LucideMore.keyboard),
  // Running your own relay (GMFB-25).
  (['relay server'], Lucide.hardDrive),
  // The Marketplace and plugins from other developers: before developer mode, which loads them too.
  (['marketplace', 'make your own'], Lucide.store),
  (['custom css'], Lucide.palette),
  (['chat map'], Lucide.zoomIn),
  (['developer mode'], Lucide.braces),
  (['icons', 'app icon', 'phosphor'], Lucide.shapes),
  (['sign up', 'sign-up', 'signing in'], Lucide.userPlus),
  (['stardust', 'souls', 'flame'], Lucide.wandSparkles),
  (['badge'], LucideMore.badgeCheck),
  // The docs at satellite.im/docs, gogho.st/docs before.
  (['help and docs', 'uplinkmessenger.com/docs', 'satellite.im/docs', 'gogho.st/docs'], Lucide.bookOpen),
  // Another network's sign-in reaching the account's other devices (0.12.56, GMFB-69): a link, as linked accounts are.
  // Before 'signed', which is a signed installer's.
  (['sign-in', 'signed in on one'], Lucide.link),
  (['signed', 'publisher'], Lucide.shieldCheck),
  (['verified'], LucideMore.badgeCheck),
  (['slow mode'], Lucide.hourglass),
  (['poll'], LucideMore.chartColumn),
  (['feedback', 'bug bount'], LucideMore.messageSquareWarning),
  (['top bar'], Lucide.laptop),
  (['record'], Lucide.circleDot),
  (['scribe', 'written out', 'transcri'], Lucide.scrollText),
  (['caption'], Lucide.text),
  (['soundboard'], Lucide.megaphone),
  (['voice changer'], Lucide.audioLines),
  (['watch together', 'video', 'film'], Lucide.film),
  (['sms', 'by text', 'texting'], Lucide.smartphone),
  (['mention', '@'], Lucide.atSign),
  (['what\'s new', 'changelog'], Lucide.sparkles),
  (['plugin'], pluginIcon),
  (['profile', 'status'], Lucide.circleUser),
  (['banner', 'picture', 'photo'], Lucide.image),
  (['remove', 'ban'], Lucide.userMinus),
  (['code'], Lucide.keyRound),
  (['contact', 'friend', 'add-me'], Lucide.contactRound),
  (['name', 'username'], Lucide.userRound),
  (['unread', 'notification'], Lucide.bell),
  (['voice', 'call', 'sound'], LucideMore.headphones),
  (['circle', 'space'], Lucide.users),
  (['message', 'chat'], LucideMore.messageCircle),
  // The app's own name: a name's tag. Last, so a
  // note that only mentions the app keeps the mark of what it is about; a note named for it ("Uplink: …") is found
  // by its name first.
  (['uplink'], Lucide.tag),
];

/// The notes of each release under its version: each a small tile with its mark, its name in bold where it has one
/// ("Record call:"), and the rest of its words, small.
class WhatsNewList extends StatelessWidget {
  const WhatsNewList({super.key, required this.notes});
  final List<ReleaseNotes> notes;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final gutter = DrawerHead.gutter(t);
    final small = t.fontSize('sm');
    return ListView(
      shrinkWrap: true,
      padding: EdgeInsetsDirectional.fromSTEB(gutter, t.space(3), gutter, t.space(4)),
      children: [
        for (final r in notes) ...[
          if (notes.length > 1) DrawerHeading(r.version),
          for (final line in r.notes)
            Padding(
              padding: EdgeInsets.only(bottom: t.space(3)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  width: 28,
                  height: 28,
                  margin: EdgeInsetsDirectional.only(end: t.space(3)),
                  decoration: BoxDecoration(color: t.color('app-accent').withValues(alpha: 0.14), borderRadius: BorderRadius.circular(8)),
                  alignment: Alignment.center,
                  child: AppIcon(noteIcon(line), size: 15, wash: false, color: t.color('app-accent')),
                ),
                Expanded(child: _NoteWords(line, size: small)),
              ]),
            ),
          SizedBox(height: t.space(2)),
        ],
      ],
    );
  }
}

/// A note's words: its name before a colon in bold, where it starts with one, and the rest as they are.
class _NoteWords extends StatelessWidget {
  const _NoteWords(this.line, {required this.size});
  final String line;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final colon = line.indexOf(': ');
    final named = colon > 0 && colon < 40;
    final plain = pageText(t, size, color: t.color('app-ink-2'), height: 1.4);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text.rich(TextSpan(children: [
        if (named) TextSpan(text: line.substring(0, colon + 1), style: pageText(t, size, weight: 'semibold', color: t.color('app-ink'), height: 1.4)),
        TextSpan(text: named ? line.substring(colon + 1) : line, style: plain),
      ])),
    );
  }
}
