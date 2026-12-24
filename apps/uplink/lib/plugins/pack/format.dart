/// The author kit owns the portable and legacy formats. This file contains
/// host policy, message eligibility and disclosures derived from checked rules.
library;

import 'package:uplink_plugin_kit/format.dart';

import '../../art/app_icon.dart';
import '../../platform_info.dart';
import '../../sms.dart';
import '../../store_build.dart' show appStoreBuild;
import '../codes.dart' show signInCode;
import '../plugin.dart';
import 'package:uplink_plugin_kit/manifest.dart';

export 'package:uplink_plugin_kit/format.dart';

/// An App Store build (`--dart-define=GHOST_STORE=appstore`, lib/store_build.dart): no plugins in development and no API to load them, since a
/// storefront of other developers' features reads against the App Store's rules however its packs are made.
const bool packAppStoreBuild = appStoreBuild;

/// 'phone', 'computer' or 'iPhone': where this app is, as the Plugins page says it (lib/ui/plugins_page pluginsHere).
String packHere() => Sms.remote ? (PlatformInfo.isIOS ? 'iPhone' : 'computer') : 'phone';

/// Whether a pack is shown [f] at all. A pack reads texts from a number not in the phone's contacts, one to one, and
/// nothing else: a stranger's rules never see a contact's words, the person's own, a group's (whose last words may be
/// anyone's, and whose sender who matches nobody reads as not a contact), a text sent with Uplink's own
/// encryption, another network's chat, or a circle's or a space's message.
bool packSees(MessageFacts f) =>
    !f.contact &&                                   // never anyone in the phone's contacts
    (!f.contactByName || SmsFacts.contactsReadable) && // and only where "not a contact" can be told: without Contacts no number has a name, so everyone would read as a stranger (review, 2026-11-20)
    f.outgoing == false &&                          // words known to be theirs: never the person's own, nor a list row whose words may be either
    !f.group &&                                     // never a group: its last words may be anyone's, and a sender who matches nobody reads as not a contact
    !f.encrypted &&                                 // never a text sent with Uplink's own encryption
    f.thread >= 0 &&                                // a texts conversation: other networks' chats are ListPlugins.chatThread (below -2^40), inbox and space messages -1, bridged ones below -1
    (f.network == null || f.network == 'sms') &&    // texts only
    f.senders.length == 1 &&
    !f.senders.single.startsWith('@');              // not a friend by username (UsernameChats.addressOf is '@<name>')

/// What a pack may do to a conversation it sees: sort it, keep it filed, draw its row, mark it read or take its
/// notification away. Never for a text with a sign-in code in it (lib/plugins/codes.dart signInCode, Notifier.otp's
/// rules, and the wider [packMayHoldCode]), whatever Codes' own switch says: a pack can tag a bank's code, never hide
/// it. Nor while such a text waits unread under newer words ([MessageFacts.codeWaiting]): marking the conversation read
/// or taking its one notification away would hide that code just the same (review, 2026-11-20).
bool packMayAct(MessageFacts f) => packSees(f) && !f.codeWaiting && signInCode(f.text) == null && !packMayHoldCode(f.text);

// --- what a pack's page says it does -----------------------------------------------------------------------------------

/// A.11's lines for [pack], on [here] (default packHere()); a pack has its permissions, its links and its rules, so the
/// lines are always made from the file itself, never from a listing's words. Each line is there where the pack's
/// rules do what it says; on a computer or an iPhone, where a pack's incoming rules never run, it says only what runs
/// there.
List<PluginReach> packReaches(PluginPack pack, {String? here}) {
  if (pack.spaces.isNotEmpty) {
    return [
      const PluginReach(Lucide.bookmark, 'Private spaces on this device', 'Organise selected Slack and Discord channels locally. The plugin cannot read or send messages.'),
      if (pack.spaces.contains('quiet')) const PluginReach(Lucide.bell, 'Mute notifications for channels you choose'),
    ];
  }
  if (pack.core == CoreFeature.drop) {
    return const [
      PluginReach(Lucide.clipboardPaste, 'Transfers you choose', 'Uplink reads clipboard text on request. You can allow one request from another signed-in device while Drop stays open.'),
      PluginReach(Lucide.lock, 'Encrypted delivery', 'Only connected devices and verified friends with Drop enabled can receive. Files are stored encrypted on the relay. Saving makes a local copy.'),
    ];
  }
  if (pack.core == CoreFeature.sharelocation) {
    return const [
      PluginReach(Lucide.mapPin, 'One pin per send', 'Choose a place or request your current location once. Review the recipient and precision before sending. No background tracking.'),
      PluginReach(Lucide.lock, 'Encrypted with your friend', 'The recipient can save the coordinates. Loading street tiles reveals the viewed area to OpenStreetMap. The plugin cannot read your location.'),
    ];
  }
  if (pack.mcp case final profile?) {
    return [
      PluginReach(Lucide.globe, 'Your prompt goes to ${pack.name}', 'Generating an image sends your prompt and format to ${profile.endpoint.host} and can use credits. Uplink keeps messages and contacts out of the request.'),
      const PluginReach(Lucide.keyRound, 'Connect on this device', 'Uplink keeps credentials on this device. The package cannot read them.'),
      const PluginReach(Lucide.image, 'Preview before sharing', 'You choose whether to add the picture to a draft. Only you can send it.'),
    ];
  }
  if (pack.core == CoreFeature.vault) {
    return const [
      PluginReach(Lucide.lockKeyhole, 'Opens Uplink Vault', 'Uplink keeps encrypted items on this device. The plugin receives no credentials, messages or keys.'),
      PluginReach(Lucide.send, 'Send a secret as a message', 'After you confirm, Uplink can send one value in a chat. Ordinary messages may be unencrypted and cannot be revoked from Vault.'),
      PluginReach(Lucide.shieldCheck, 'Shares with verified friends', 'While your Vault is open, Uplink answers requests for items you shared. A friend can keep a copy.'),
    ];
  }
  if (pack.effects case final plan?) {
    return [
      const PluginReach(Lucide.sparkles, 'Detect typing in message fields', 'No access to keystrokes, drafts, messages or the network.'),
      if (plan.has(EffectOperation.particles)) const PluginReach(Lucide.sparkles, 'Draw particles at the cursor', 'Decorative effects inside the window.'),
      if (plan.has(EffectOperation.shake)) const PluginReach(Lucide.slidersHorizontal, 'Shake window content', 'Brief movement while you type.'),
      if (plan.accent) const PluginReach(Lucide.palette, 'Read the theme accent color'),
    ];
  }
  if (pack.tool case final tool?) {
    return [
      if (tool.usesCall) ...[
        const PluginReach(Lucide.puzzle, 'Works in the current call', 'Requires local approval. In a circle, an admin must enable the exact same file. No microphone, account credentials or chat history.'),
        if (tool.pads.isNotEmpty) const PluginReach(Lucide.megaphone, 'Plays short sounds for people in the call', 'Only when you press a pad. Each person needs the same plugin and can mute sounds.'),
        if (tool.music != null) const PluginReach(Lucide.play, 'Uses the shared Spotify queue in a circle call', 'Shows the current song and queue, receives music, and lets speakers add songs and control playback. Uplink looks up track details through Spotify.'),
        if (tool.music?.host == true) const PluginReach(Lucide.play, 'Offers to share audio from your desktop Spotify player', 'Only after you choose Start and confirm. Everyone connected to the music can hear it until you stop or leave.'),
      ] else
        const PluginReach(Lucide.puzzle, 'Runs a local tool', 'Uses only its own fields and buttons. Closing it clears the values. No chat history, account access or network.'),
      if (tool.buttons.any((b) => b.target == null)) const PluginReach(Lucide.copy, 'Copies a result when you press a copy button'),
    ];
  }
  if (pack.form != null) {
    return const [
      PluginReach(Lucide.pencil, 'Prepares a workspace draft', 'Only in a channel or thread you choose. Preview before inserting. You send it.'),
      PluginReach(Lucide.shieldCheck, 'Uses only the fields you fill in', 'No history, accounts, network access or background rules.'),
    ];
  }
  final at = here ?? packHere();
  final phone = at == 'phone';
  final verbs = {for (final a in pack.rules.actions) a.verb};
  final asks = {for (final r in pack.rules.incoming) ...r.verbs};
  final host = pack.links.isEmpty ? null : Uri.tryParse(pack.links.first)?.host;
  return [
    // Without Contacts no number has a name, and a stranger can't be told from a contact: it then reads nothing.
    PluginReach(Lucide.eye, 'Reads texts from numbers not in your contacts', 'Their words and who they\'re from, on this $at, to sort them. Never your contacts\' texts, group texts, texts sent with Uplink\'s encryption, your own, chats on other networks, or circles and spaces. Nothing at all while Uplink can\'t read your contacts.'),
    if (pack.rules.compute.isNotEmpty) const PluginReach(Lucide.calculator, 'Computes tags locally from eligible texts'),
    if (pack.rules.card != null) const PluginReach(Lucide.messageSquare, 'Shows a labeled card below matching texts'),
    if (pack.rules.sections.isNotEmpty) PluginReach(Lucide.listFilter, 'Sorts texts into its own tabs and kinds',
      pack.rules.sections.any((s) => s.kind == 'tab' && !s.leavesMain)
          ? 'An extra tab can also show matches filed in a visible category. Codes and hidden texts stay private.'
          : 'They leave Messages for its tab while it\'s added. Remove it and they\'re back. Texts with a sign-in code in them are never sorted.'),
    if (verbs.contains('move')) const PluginReach(Lucide.folderInput, 'Moves a conversation when you ask', 'Only when you press its button, into its own tabs or back to Messages.'),
    if (phone && (verbs.contains('markread') || asks.contains('markread')))
      const PluginReach(Lucide.checkCheck, 'Can mark texts as read', 'Only the conversation you press it on, or texts in its own tabs and kinds as they come once you switch that on in its settings. A text marked read loses its notification.')
    else if (verbs.contains('markread'))
      const PluginReach(Lucide.checkCheck, 'Can mark texts as read', 'Only the conversation you press it on.'),
    if (phone && asks.contains('mute')) const PluginReach(Lucide.bell, 'Can silence notifications', 'Only texts in its own tabs and kinds, once you switch that on in its settings. Each one\'s notification is taken away as it comes.'),
    if (verbs.contains('copy')) const PluginReach(Lucide.copy, 'Copies to your clipboard when you ask', 'Only when you press its button.'),
    if (verbs.contains('write')) const PluginReach(Lucide.pencil, 'Writes a reply for you to send', 'Only when you press its button. Nothing is sent until you send it.'),
    if (verbs.contains('link')) PluginReach(Lucide.link, 'Opens ${host ?? 'a page'} in your browser', 'Only when you press its button. The address never changes, and nothing from your texts goes with it.'),
    const PluginReach(Lucide.shieldCheck, 'Can\'t reach the internet', 'It has no way to send anything over the internet itself. A button you press can open its page in your browser or copy words to your clipboard.'),
  ];
}

/// The page's "What it adds" lines for [pack], on [here] (default packHere()): its tabs, then its kinds, then the
/// places its buttons go, then what it does as texts come (on a phone; elsewhere one line says it doesn't run there),
/// then its settings.
List<String> packAdds(PluginPack pack, {String? here}) {
  if (pack.spaces.isNotEmpty) return ['Workspace sidebar · ${pack.spaces.join(', ')}'];
  if (pack.core == CoreFeature.drop) return const ['Drop in Plugin settings', 'Drop in the friend attachment menu', 'Receive Drop keyboard shortcut'];
  if (pack.core == CoreFeature.sharelocation) return const ['Share Location pin in the friend chatbar', 'Recent pins in Plugin settings'];
  if (pack.mcp != null) return ['Image service account in Plugin settings', 'Create images, stickers and reaction pictures in supported chats'];
  if (pack.core == CoreFeature.vault) return const ['Uplink Vault in Plugin settings', 'Share secret in the chat bar'];
  if (pack.effects != null) return const ['Typing effects in chats'];
  if (pack.tool case final tool?) {
    return [
      for (final slot in tool.slots) 'A button in ${slot.label}',
      if (tool.pads.isNotEmpty) '${tool.pads.length} sound pads',
      if (tool.music != null) 'Shared music controls in circle calls',
    ];
  }
  if (pack.form case final form?) {
    return [
      'A Slack or Discord composer form',
      for (final f in form.fields) '${f.label} · ${f.kind.name} · ${f.required ? 'required' : 'optional'}',
    ];
  }
  final at = here ?? packHere();
  final sections = pack.rules.sections;
  final slots = {for (final a in pack.rules.actions) ...a.slots};
  String labelOf(String key) => sections.where((s) => s.key == key).firstOrNull?.label ?? key;
  final asks = <String>[
    if (at == 'phone')
      for (final r in pack.rules.incoming)
        for (final verb in r.verbs) verb == 'markread' ? 'Can mark ${labelOf(r.section)} texts as read as they come, once you switch it on' : 'Can silence ${labelOf(r.section)} texts as they come, once you switch it on',
    if (at != 'phone' && pack.rules.incoming.isNotEmpty) 'On your phone it can also mark read or silence texts as they come; not on this $at.',
  ];
  return [
    if (pack.rules.card != null) 'A card under matching messages',
    for (final s in sections)
      if (s.kind == 'tab') 'A ${s.label} tab in the list',
    for (final s in sections)
      if (s.kind == 'filter') 'A kind in the list\'s filter: ${s.label}',
    if (slots.contains('list.conversation.menu')) 'Choices in a conversation\'s menu in the list',
    if (slots.contains('conversation.header')) 'A button in a conversation\'s header',
    if (slots.contains('conversation.message.menu')) 'Choices in a message\'s menu',
    ...asks,
    if (pack.settings.isNotEmpty) 'Settings of its own, on its page',
  ];
}
