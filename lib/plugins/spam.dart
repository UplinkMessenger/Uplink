/// Spam filter: texts that look like spam, from numbers that are not contacts, in a section of their own.
///
/// Off until it is chosen in Settings › Plugins: a filter that takes messages out of the list should be asked for.
/// The rules are few and can be said in a line each ([spamRules]): a text shows a sign or it does not, which is the
/// core's to say (native/core/src/strangers/spam.rs), and a conversation is spam when its newest text shows two of
/// them, or three where it also holds a sign-in code, and nobody in it is a contact. Everything is looked at on the
/// phone; nothing is sent anywhere, deleted or blocked. The conversation's row in Spam says which signs it showed, and
/// "Not spam" puts it back in the main list, where it stays whatever later texts in it say. A conversation the rules
/// missed can be moved to Spam from its long press.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';

import '../art/app_icon.dart';
import 'ui.dart';

/// One sign that a text may be spam, as the screens say it.
class SpamRule {
  const SpamRule(this.sign, {required this.name, required this.says, required this.about, this.strong = false});

  final core.SpamSign sign;

  /// What its switch in Settings is kept under.
  String get id => sign.name;

  /// What Settings calls it: "A link".
  final String name;

  /// How the row in Spam says it, after "Looks like spam:": "a link".
  final String says;

  /// What Settings says of it, in a line.
  final String about;

  /// Hardly ever in a text that is not spam: it counts as two while "Strong signs count double" is on.
  final bool strong;
}

/// The signs, in the order they are said.
const List<SpamRule> spamRules = [
  SpamRule(
    core.SpamSign.link,
    name: 'A link',
    says: 'a link',
    about: 'The text has a web address in it.',
  ),
  SpamRule(
    core.SpamSign.email,
    name: 'Sent from an email address',
    says: 'sent from an email address',
    about: 'It came from an email address, not a phone number.',
  ),
  SpamRule(
    core.SpamSign.prize,
    name: 'Prize wording',
    says: 'prize wording',
    about: 'It says you have won or been selected, or have a prize or a gift card to claim.',
  ),
  SpamRule(
    core.SpamSign.pressure,
    name: 'Pressure to act',
    says: 'pressure to act',
    about: 'It says something is urgent, suspended, locked, unpaid or about to expire, or asks you to verify or confirm an account.',
  ),
  SpamRule(
    core.SpamSign.money,
    name: 'A money offer',
    says: 'a money offer',
    about: 'It offers a loan, an investment, easy earnings or a refund that is waiting.',
  ),
  SpamRule(
    core.SpamSign.delivery,
    name: 'A delivery problem',
    says: 'a delivery problem',
    about: 'It says a package could not be delivered, is held, or needs an address or a fee.',
  ),
  SpamRule(
    core.SpamSign.job,
    name: 'A job offer out of nowhere',
    says: 'a job offer',
    about: 'A remote or part-time job, a recruiter who found your résumé, easy money an hour a day.',
  ),
  SpamRule(
    core.SpamSign.abroad,
    name: 'From a number abroad',
    says: 'from a number abroad',
    about: 'The number is outside North America.',
  ),
  SpamRule(
    core.SpamSign.hidden,
    name: 'Hidden characters',
    says: 'hidden characters',
    about: 'The text has invisible characters in it, or letters from other alphabets standing in for ours, to slip past filters.',
  ),
  SpamRule(
    core.SpamSign.lonely,
    name: 'Lonely-hearts bait',
    says: 'lonely-hearts bait',
    about: 'Lonely nights, local singles, premium connections, discreet company.',
  ),
  SpamRule(
    core.SpamSign.toll,
    name: 'Tolls, tickets and the DMV',
    says: 'a toll or ticket notice',
    about: 'An unpaid toll, E-ZPass or SunPass, a traffic or parking ticket, a DMV notice or a licence about to be suspended.',
    strong: true,
  ),
  SpamRule(
    core.SpamSign.replyy,
    name: 'The reply-Y trick',
    says: 'asks you to reply to turn on its link',
    about: '"Reply Y and reopen this message to activate the link", or "copy the link into your browser": ways round the phone switching off links from strangers.',
    strong: true,
  ),
  SpamRule(
    core.SpamSign.shortlink,
    name: 'A shortened link',
    says: 'a shortened link',
    about: 'A link through bit.ly, tinyurl and the like, which hides where it goes.',
  ),
  SpamRule(
    core.SpamSign.opener,
    name: 'A wrong-number opener',
    says: 'a wrong-number opener',
    about: '"Hi, is this Anna?", "sorry to bother you", "do you remember me": how a stranger starts a conversation meant to become a scam.',
  ),
  SpamRule(
    core.SpamSign.brand,
    name: 'Says it is a company',
    says: 'names a company',
    about: 'It names a bank, a carrier or a well-known company. The real ones text from a short code or are in your contacts; a stranger\'s number saying it is Amazon is not Amazon.',
  ),
];

/// How strict the filter is, and what else the person has set (Settings › Spam filter), as the core asks for it.
core.SpamChoices spamChoicesOf(PluginPrefs prefs) {
  final limits = core.spamThreshold(level: prefs.get('level'), codes: prefs.flag('codes_lenient'), short: prefs.flag('short_lenient'));
  final off = core.hostListMatches([for (final r in spamRules) prefs.flag('rule_${r.id}')], false);
  return (
    off: [for (final i in off) spamRules[i].sign],
    signs: limits.signs,
    spareCodes: limits.spareCodes,
    spareShortCodes: limits.spareShortCodes,
    strongDouble: prefs.flag('strong_double'),
    alwaysWords: wordsOf(prefs, 'always_words'),
    neverWords: wordsOf(prefs, 'never_words'),
    alwaysSenders: wordsOf(prefs, 'always_senders'),
    neverSenders: wordsOf(prefs, 'never_senders'),
  );
}

const _levels = [
  SettingOption('relaxed', 'Relaxed', 'Three signs before a text is spam. Little is caught by mistake; some spam gets through.'),
  SettingOption('balanced', 'Balanced', 'Two signs, as the app ships. One more for a text with a sign-in code, or from a company\'s short code.'),
  SettingOption('strict', 'Strict', 'Two signs, with no allowance for sign-in codes or short codes.'),
  SettingOption('strictest', 'Strictest', 'Any one sign. Catches the most; check Spam now and then for a text that is not.'),
];

/// Why a text is spam, in words: "a link, prize wording".
String spamWhy(core.SpamVerdict verdict) {
  final why = core.hostSpamWhy(word: verdict.word, sender: verdict.sender, matched: [
    for (final r in spamRules) verdict.signs.contains(r.sign),
  ]);
  if (why.word case final word?) return 'says "$word"';
  if (why.sender) return 'a sender on your list';
  return [for (final i in why.indices) spamRules[i].says].join(', ');
}

/// Whether [facts] are a chat on another network (Signal's, Telegram's), by its number (ListPlugins.chatThread).
bool isNetworkChat(MessageFacts facts) => core.textFilterNetwork(facts.thread);

class SpamPlugin extends UplinkPlugin {
  const SpamPlugin()
      : super(
          id: 'spam',
          name: 'Spam filter',
          home: FeatureHome.safety,
          shelf: PluginShelf.safety,
          onByDefault: true,
        );

  /// The tag a text that looks like spam is given; its detail is the signs it showed.
  static const tag = 'spam';

  /// The section's id.
  static const section = 'spam';

  @override
  String get description => 'Texts that look like spam, from numbers not in your contacts, go to a Spam section.';

  @override
  LucideIcon get icon => Lucide.triangleAlert;

  // Its card and page on the Plugins page.
  // Its tags in the Marketplace, so a search by tag finds it beside the plugins from other developers.
  @override
  List<String> get labels => const ['safety', 'filters'];

  @override
  String get tagline => 'Texts that look like spam go to a tab of their own.';

  @override
  List<String> get adds => const ['A Spam tab in the list', '"Not spam" on a conversation, to put it back for good', 'How strict it is, and lists of your own'];

  @override
  List<PluginReach> get reaches => const [
        PluginReach(Lucide.messageSquare, 'Texts from numbers not in your contacts', 'Read on this phone to judge them. Nothing is sent, deleted or blocked.'),
        PluginReach(Lucide.contactRound, 'Your contacts, so theirs are never judged'),
      ];

  /// Out of Spam for good; and, while "Learn from what you move" is on, their sender is never spam again.
  static PluginAction _notSpam(int thread, [List<String> senders = const []]) => PluginAction(
        label: 'Not spam',
        icon: Lucide.check,
        run: (host) {
          host.move(thread, null);
          _learn(host.prefs, senders, spam: false);
          host.say('Moved to Messages');
        },
      );

  /// The filter chooses which sender list is taught and which one must forget.
  static void _learn(PluginPrefs prefs, List<String> senders, {required bool spam}) {
    final keys = core.hostSpamLearn(spam: spam, enabled: prefs.flag('learn'), senders: senders.isNotEmpty);
    if (keys == null) return;
    final learned = core.spamSenders(keep: wordsOf(prefs, keys.keep), dropFrom: wordsOf(prefs, keys.remove), senders: senders);
    prefs.set(keys.keep, learned.keep);
    prefs.set(keys.remove, learned.dropFrom);
  }

  @override
  List<TunedClassifier> get tuned => [
        (facts, prefs) {
          if (!core.textFilterApplies(
            contact: facts.contact, outgoing: facts.outgoing, group: facts.group, thread: facts.thread,
            groups: prefs.flag('groups'), networks: prefs.flag('networks'),
          )) {
            return const [];
          }
          final verdict = core.judgeSpam(text: facts.text, senders: facts.senders, choices: spamChoicesOf(prefs));
          return verdict.spam ? [Tag(tag, spamWhy(verdict))] : const [];
        },
      ];

  @override
  List<ListSection> get sections => [
        ListSection(
          id: section,
          label: 'Spam',
          icon: Lucide.triangleAlert,
          // A kind for the list's filter, hidden until shown (lib/plugins/kinds.dart says how kinds work).
          filter: true,
          hidden: true,
          takes: (facts, tags, prefs) => tags.has(tag),
          row: (facts, tags, prefs) {
            final why = tags.detail(tag);
            return RowLook(caption: why == null ? 'Moved here by you' : 'Looks like spam: $why', word: _notSpam(facts.thread, facts.senders));
          },
        ),
      ];

  @override
  List<SlotFill> get slots => [
        // Over the Spam list: what it is, and that nothing is lost.
        Slots.aboveList.fill((context, place, prefs) => [
              if (place.section == section) const PluginNote('Texts that look like spam, from numbers not in your contacts. Nothing here is deleted or blocked.'),
            ]),
        // A conversation's long press in the list: out of Spam for good, or into it by hand.
        Slots.conversationMenu.fill((place, prefs) {
          final thread = place.facts.thread;
          final senders = place.facts.senders;
          final filing = core.hostSpamMenu(place.section, place.facts.contact);
          return [
            if (filing == core.HostFiling.clear)
              _notSpam(thread, senders)
            else if (filing == core.HostFiling.file)
              PluginAction(
                label: 'Move to Spam',
                icon: Lucide.triangleAlert,
                run: (host) {
                  host.move(thread, section);
                  _learn(host.prefs, senders, spam: true);
                  host.say('Moved to Spam');
                },
              ),
          ];
        }),
      ];

  /// A conversation in Spam is muted as its newest text is seen, so what comes in it next arrives quietly; and marked
  /// read, where the person asked for that.
  @override
  List<IncomingRule> get incoming => [
        (facts, tags, at, prefs) {
          final effect = core.incomingEffects(section: at, muteSpam: prefs.flag('mute'), readSpam: prefs.flag('read', fallback: false), quiet: false);
          return [if (effect.mute) const MuteNotification(), if (effect.read) const MarkRead()];
        },
      ];

  /// A section of its own in Settings, while the filter is on.
  @override
  PluginSettingsPage? get settingsPage => PluginSettingsPage(
        hue: 'red',
        intro: 'What looks like spam, from numbers that are not in your contacts, in a tab of its own.',
        summary: (prefs) {
          final level = _levels[core.hostSpamLevel(prefs.get('level'))].label;
          return '$level · ${prefs.flag('mute') ? 'muted' : 'still notifies'}';
        },
      );

  @override
  List<PluginSetting> get settings => [
        const PluginSetting.heading(label: 'How strict', hint: 'Each text from a number that is not in your contacts is looked at for the signs further down. How many it takes:'),
        const PluginSetting.choice(key: 'level', label: 'Strictness', options: _levels, choice: 'balanced'),
        const PluginSetting.heading(label: 'When spam comes'),
        const PluginSetting.toggle(
          key: 'mute',
          label: 'Mute conversations in Spam',
          hint: 'Later texts in a conversation that is in Spam arrive without a notification. "Not spam" turns them back on.',
          icon: Lucide.bell,
        ),
        const PluginSetting.toggle(key: 'read', label: 'Mark spam as read', hint: 'So it adds nothing to the counts on the tabs and the app\'s icon.', icon: Lucide.checkCheck, fallback: false),
        const PluginSetting.note(
          label: 'On this phone only',
          hint: 'Texts are looked at here and sent nowhere. Nothing is deleted or blocked: a conversation in Spam opens as any other, and "Not spam" puts it back for good.',
          icon: Lucide.lock,
        ),
        const PluginSetting.heading(label: 'Allowances'),
        const PluginSetting.toggle(key: 'strong_double', label: 'Strong signs count double', hint: 'Tolls and tickets, the reply-Y trick and hidden characters are almost never in a real text: one is as good as two.', icon: Lucide.flame),
        const PluginSetting.toggle(key: 'codes_lenient', label: 'Go easy on sign-in codes', hint: 'A text with a code in it needs one sign more: real codes often say "if this wasn\'t you, act now" beside a link. Not at Strict or Strictest.', icon: Lucide.keyRound),
        const PluginSetting.toggle(key: 'short_lenient', label: 'Go easy on short codes', hint: 'A text from a five- or six-digit number (a company registered with the carriers) needs one sign more. Not at Strict or Strictest.', icon: Lucide.store),
        const PluginSetting.heading(label: 'Signs to look for', hint: 'Switch off a sign that catches texts you want.'),
        for (final rule in spamRules) PluginSetting.toggle(key: 'rule_${rule.id}', label: rule.name, hint: rule.strong ? '${rule.about} A strong sign.' : rule.about),
        const PluginSetting.heading(label: 'Your own lists', hint: 'These decide before any sign is counted. Never wins over always.'),
        const PluginSetting.words(key: 'always_words', label: 'Always spam: words', hint: 'A text with any of these, from someone not in your contacts, is spam.', placeholder: 'crypto, sweepstakes', icon: Lucide.ban),
        const PluginSetting.words(key: 'never_words', label: 'Never spam: words', hint: 'A text with any of these is never spam, whatever else it says.', placeholder: 'your school, your work', icon: Lucide.shieldCheck),
        const PluginSetting.words(key: 'always_senders', label: 'Always spam: senders', hint: 'Numbers, email addresses or names. A number matches by its last ten digits.', placeholder: '+1 555 010 0000', icon: Lucide.userX),
        const PluginSetting.words(key: 'never_senders', label: 'Never spam: senders', hint: 'Numbers, email addresses or names that are never spam, contact or not.', placeholder: '72975, alerts@bank.example', icon: Lucide.userCheck),
        const PluginSetting.toggle(key: 'learn', label: 'Learn from what you move', hint: '"Move to Spam" puts its sender on the always list, "Not spam" on the never list.', icon: Lucide.sparkles),
        const PluginSetting.heading(label: 'Where it looks'),
        const PluginSetting.toggle(key: 'groups', label: 'Group chats with strangers', hint: 'A group in which nobody is in your contacts is looked at too.', icon: Lucide.users),
        const PluginSetting.toggle(key: 'networks', label: 'Signal and Telegram', hint: 'Chats there from people you have not added, as texts are.', icon: Lucide.messageSquare),
      ];
}
