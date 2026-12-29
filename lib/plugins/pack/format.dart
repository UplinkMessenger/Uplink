/// The pack's English disclosures and the message facts the host can supply.
library;

import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;
import 'checked.dart';

import '../../art/app_icon.dart';
import '../../platform_info.dart';
import '../../sms.dart';
import '../../store_build.dart' show appStoreBuild;
import '../plugin.dart';
import '../live/catalog.dart';
import '../live/provider.dart';
import '../progress/catalog.dart';
import '../torrents.dart';

export 'checked.dart';

/// An App Store build (`--dart-define=GHOST_STORE=appstore`, lib/store_build.dart): no plugins in development and no API to load them, since a
/// storefront of other developers' features reads against the App Store's rules however its packs are made.
const bool packAppStoreBuild = appStoreBuild;

/// 'phone', 'computer' or 'iPhone': where this app is, as the Plugins page says it (lib/ui/plugins_page pluginsHere).
String packHere() => core.packHostPlace(Sms.remote, PlatformInfo.isIOS);

// A slice of messages shares three possible observations. Avoid a bridge call per text.
final _packContacts = {
  for (final read in <bool?>[null, false, true]) read: core.packHostContacts(read != null, read ?? false),
};

/// What the app knows about a text. An unreadable address book cannot identify a stranger.
core.PackText packText(MessageFacts f) => (
  thread: f.thread,
  senders: f.senders,
  text: f.text,
  contact: f.contact,
  contacts: _packContacts[f.contactByName ? SmsFacts.contactsReadable : null]!,
  own: f.outgoing,
  group: f.group,
  encrypted: f.encrypted,
  network: f.network,
  waiting: f.codeWaiting,
);

bool packSees(MessageFacts f) => core.packAllows(packText(f), false);
bool packMayAct(MessageFacts f) => core.packAllows(packText(f), true);

// --- what a pack's page says it does -----------------------------------------------------------------------------------

/// The same canonical copy for the consent sheet, the registry and an open tool.
final class PackProgram {
  PackProgram._(PluginPack pack) : bytes = canonicalBytes(pack.json);
  static final _copies = Expando<PackProgram>();
  factory PackProgram.of(PluginPack pack) => _copies[pack] ??= PackProgram._(pack);

  final Uint8List bytes;
  late final String digest = sha256Hex(bytes);
  final _disclosures = <bool, core.PackDisclosures>{};

  T? read<T>(T? Function(Uint8List? package) request) {
    final result = request(null);
    if (result != null || !core.packHostNeedsBytes(digest)) return result;
    return request(bytes);
  }

  core.PackDisclosures disclosures(String here) {
    final phone = here == 'phone';
    core.PackDisclosures? ask(Uint8List? package) => core.packDisclosures(digest: digest, package: package, phone: phone);
    return _disclosures[phone] ??= read(ask) ?? (codes: const <String>[], host: null, link: null, adds: const <core.PackField>[]);
  }
}

/// The core decides which lines apply to this copy. The app supplies their words and icons.
List<PluginReach> packReaches(PluginPack pack, {String? here}) {
  final at = here ?? packHere();
  final plan = PackProgram.of(pack).disclosures(at);
  final has = plan.codes.contains;
  if (plan.codes.isEmpty) return const [];
  if (has('spaces')) {
    return [
      const PluginReach(Lucide.bookmark, 'Private spaces on this device', 'Organise selected Slack and Discord channels locally. The plugin cannot read or send messages.'),
      if (has('spaces.quiet')) const PluginReach(Lucide.bell, 'Mute notifications for channels you choose'),
    ];
  }
  if (has('core torrents')) return TorrentsPlugin.reaches;
  if (has('core drop')) {
    return const [
      PluginReach(Lucide.clipboardPaste, 'Transfers you choose', 'Uplink reads clipboard text on request. You can allow one request from another signed-in device while Drop stays open.'),
      PluginReach(Lucide.lock, 'Encrypted delivery', 'Only connected devices and verified friends with Drop enabled can receive. Files are stored encrypted on the relay. Saving makes a local copy.'),
    ];
  }
  if (has('core sharelocation')) {
    return const [
      PluginReach(Lucide.mapPin, 'One pin per send', 'Choose a place or request your current location once. Review the recipient and precision before sending. No background tracking.'),
      PluginReach(Lucide.lock, 'Encrypted with your friend', 'The recipient can save the coordinates. Loading street tiles reveals the viewed area to OpenStreetMap. The plugin cannot read your location.'),
    ];
  }
  if (plan.host case final host?) {
    return [
      PluginReach(Lucide.globe, 'Your prompt goes to ${pack.name}', 'Generating an image sends your prompt and format to $host and can use credits. Uplink keeps messages and contacts out of the request.'),
      const PluginReach(Lucide.keyRound, 'Connect on this device', 'Uplink keeps credentials on this device. The package cannot read them.'),
      const PluginReach(Lucide.image, 'Preview before sharing', 'You choose whether to add the picture to a draft. Only you can send it.'),
    ];
  }
  if (has('core vault')) {
    return const [
      PluginReach(Lucide.lockKeyhole, 'Opens Uplink Vault', 'Uplink keeps encrypted items on this device. The plugin receives no credentials, messages or keys.'),
      PluginReach(Lucide.send, 'Send a secret as a message', 'After you confirm, Uplink can send one value in a chat. Ordinary messages may be unencrypted and cannot be revoked from Vault.'),
      PluginReach(Lucide.shieldCheck, 'Shares with verified friends', 'While your Vault is open, Uplink answers requests for items you shared. A friend can keep a copy.'),
    ];
  }
  if (has('effects')) {
    return [
      const PluginReach(Lucide.sparkles, 'Detect typing in message fields', 'No access to keystrokes, drafts, messages or the network.'),
      if (has('effects.particles')) const PluginReach(Lucide.sparkles, 'Draw particles at the cursor', 'Decorative effects inside the window.'),
      if (has('effects.shake')) const PluginReach(Lucide.slidersHorizontal, 'Shake window content', 'Brief movement while you type.'),
      if (has('effects.colour')) const PluginReach(Lucide.palette, 'Read the theme accent color'),
    ];
  }
  if (has('tool.usernames')) {
    return const [
      PluginReach(Lucide.search, 'Open the Uplink username directory', 'Only when you choose. The plugin receives no search results, account details or wallet access.'),
    ];
  }
  if (has('tool') || has('tool.call')) {
    if (liveProvider(pack) case final provider?) {
      return [
        PluginReach(provider.access == LiveAccess.local ? Lucide.eye : Lucide.globe, provider.reachTitle, provider.reachDetail),
        if (provider.access == LiveAccess.post)
          const PluginReach(Lucide.messageSquare, 'Automatic posts in one Space', 'A local agent sends updates to everyone in the Space you choose.'),
        if (provider.access == LiveAccess.moderate)
          const PluginReach(Lucide.messageSquare, 'Optional Space commands', 'A local agent checks new messages for commands from you and your chosen moderators. Everyone in that Space can see replies.'),
        const PluginReach(Lucide.lock, 'Save this connection on this device', 'Disconnect to remove the saved credentials and revoke Space access.'),
        const PluginReach(Lucide.copy, 'Copy offline tool results on request'),
      ];
    }
    if (progressProvider(pack) case final provider?) {
      return [
        PluginReach(Lucide.globe, 'Optional public stats checks', 'When you start tracking, Uplink sends the names you register to ${provider.service} and saves levels on this device.'),
        const PluginReach(Lucide.messageSquare, 'Level-up cards in one Space', 'An agent posts to the Space you choose. If you enable offline tracking, Uplink hosts the player roster and levels for 30 days. The bot cannot read your chat history.'),
        const PluginReach(Lucide.copy, 'Copies planner results on request'),
      ];
    }
    return [
      if (has('tool.call')) ...[
        const PluginReach(Lucide.puzzle, 'Works in the current call', 'Requires local approval. In a circle, an admin must enable the exact same file. No microphone, account credentials or chat history.'),
        if (has('tool.sounds'))
          const PluginReach(Lucide.megaphone, 'Plays short sounds for people in the call', 'Only when you press a pad. Each person needs the same plugin and can mute sounds.'),
        if (has('tool.music'))
          const PluginReach(
            Lucide.play,
            'Uses the shared Spotify queue in a circle call',
            'Shows the current song and queue, receives music, and lets speakers add songs and control playback. Uplink looks up track details through Spotify.',
          ),
        if (has('tool.dj'))
          const PluginReach(Lucide.play, 'Offers to share audio from your desktop Spotify player', 'Only after you choose Start and confirm. Everyone connected to the music can hear it until you stop or leave.'),
      ] else
        const PluginReach(Lucide.puzzle, 'Runs a local tool', 'Uses only its own fields and buttons. Closing it clears the values. No chat history, account access or network.'),
      if (has('tool.copy')) const PluginReach(Lucide.copy, 'Copies a result when you press a copy button'),
    ];
  }
  if (has('form')) {
    return const [
      PluginReach(Lucide.pencil, 'Prepares a workspace draft', 'Only in a channel or thread you choose. Preview before inserting. You send it.'),
      PluginReach(Lucide.shieldCheck, 'Uses only the fields you fill in', 'No history, accounts, network access or background rules.'),
    ];
  }
  return [
    // Without Contacts no number has a name, and a stranger can't be told from a contact: it then reads nothing.
    PluginReach(
      Lucide.eye,
      'Reads texts from numbers not in your contacts',
      'Their words and who they\'re from, on this $at, to sort them. Never your contacts\' texts, group texts, texts sent with Uplink\'s encryption, your own, chats on other networks, or circles and spaces. Nothing at all while Uplink can\'t read your contacts.',
    ),
    if (has('texts.compute')) const PluginReach(Lucide.calculator, 'Computes tags locally from eligible texts'),
    if (has('texts.card')) const PluginReach(Lucide.messageSquare, 'Shows a labeled card below matching texts'),
    if (has('texts.sorts') || has('texts.sorts beside'))
      PluginReach(
        Lucide.listFilter,
        'Sorts texts into its own tabs and kinds',
        has('texts.sorts beside')
            ? 'An extra tab can also show matches filed in a visible category. Codes and hidden texts stay private.'
            : 'They leave Messages for its tab while it\'s added. Remove it and they\'re back. Texts with a sign-in code in them are never sorted.',
      ),
    if (has('texts.move')) const PluginReach(Lucide.folderInput, 'Moves a conversation when you ask', 'Only when you press its button, into its own tabs or back to Messages.'),
    if (has('texts.markread'))
      const PluginReach(
        Lucide.checkCheck,
        'Can mark texts as read',
        'Only the conversation you press it on, or texts in its own tabs and kinds as they come once you switch that on in its settings. A text marked read loses its notification.',
      )
    else if (has('texts.markread pressed'))
      const PluginReach(Lucide.checkCheck, 'Can mark texts as read', 'Only the conversation you press it on.'),
    if (has('texts.mute'))
      const PluginReach(Lucide.bell, 'Can silence notifications', 'Only texts in its own tabs and kinds, once you switch that on in its settings. Each one\'s notification is taken away as it comes.'),
    if (has('texts.copy')) const PluginReach(Lucide.copy, 'Copies to your clipboard when you ask', 'Only when you press its button.'),
    if (has('texts.write')) const PluginReach(Lucide.pencil, 'Writes a reply for you to send', 'Only when you press its button. Nothing is sent until you send it.'),
    if (plan.link case final link?) PluginReach(Lucide.link, 'Opens $link in your browser', 'Only when you press its button. The address never changes, and nothing from your texts goes with it.'),
    const PluginReach(Lucide.shieldCheck, 'Can\'t reach the internet', 'It has no way to send anything over the internet itself. A button you press can open its page in your browser or copy words to your clipboard.'),
  ];
}

/// The page's "What it adds" lines for [pack], on [here] (default packHere()): its tabs, then its kinds, then the
/// places its buttons go, then what it does as texts come (on a phone; elsewhere one line says it doesn't run there),
/// then its settings.
List<String> packAdds(PluginPack pack, {String? here}) {
  final at = here ?? packHere();
  return [
    if (liveProvider(pack) != null) 'An optional live connection on this device',
    if (progressProvider(pack) != null) 'Player tracking and automatic level-up cards',
    for (final (:name, :value) in PackProgram.of(pack).disclosures(at).adds)
      ...switch (name) {
        'spaces' => ['Workspace sidebar · $value'],
        'core torrents' => TorrentsPlugin.adds,
        'core drop' => const ['Drop in Plugin settings', 'Drop in the friend attachment menu', 'Receive Drop keyboard shortcut'],
        'core sharelocation' => const ['Share Location pin in the friend chatbar', 'Recent pins in Plugin settings'],
        'pictures' => const ['Image service account in Plugin settings', 'Create images, stickers and reaction pictures in supported chats'],
        'core vault' => const ['Uplink Vault in Plugin settings', 'Share secret in the chat bar'],
        'effects' => const ['Typing effects in chats'],
        'tool.in' => ['A button in ${ToolSlot.values.firstWhere((s) => s.wire == value).label}'],
        'tool.usernames' => const ['Username lookup in Uplink'],
        'tool.sounds' => ['$value sound pads'],
        'tool.music' => const ['Shared music controls in circle calls'],
        'form' => const ['A Slack or Discord composer form'],
        'form.field' => [value],
        'texts.card' => const ['A card under matching messages'],
        'texts.tab' => ['A $value tab in the list'],
        'texts.filter' => ['A kind in the list\'s filter: $value'],
        'texts.in list.conversation.menu' => const ['Choices in a conversation\'s menu in the list'],
        'texts.in conversation.header' => const ['A button in a conversation\'s header'],
        'texts.in conversation.message.menu' => const ['Choices in a message\'s menu'],
        'elsewhere' => ['On your phone it can also mark read or silence texts as they come; not on this $at.'],
        'markread' => ['Can mark $value texts as read as they come, once you switch it on'],
        'mute' => ['Can silence $value texts as they come, once you switch it on'],
        'settings' => const ['Settings of its own, on its page'],
        _ => const <String>[],
      },
  ];
}
