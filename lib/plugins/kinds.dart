/// Kinds of text: what a text from someone who is not a contact is about, sorted on the phone so the list can show
/// or hide each kind.
///
/// Each kind is a section of the list that is a filter, not a tab ([ListSection.filter]): its conversations stay in
/// Messages while it is shown, and leave it while it is hidden; the filter menu beside the tabs says which, and can
/// show one kind alone. Political texts, debt collectors and sales are hidden until shown; payment reminders,
/// deliveries and appointments are shown. Spam is the Spam filter's (spam.dart), a kind like these.
///
/// What is of which kind is the core's to say (native/core/src/strangers/kinds.rs): a text is of a kind when it shows
/// one of its sure signs, or two of its lesser ones. Nobody in your contacts is ever sorted, nor your own words; a
/// kind that is shown (a delivery, a reminder) does not take a text the Spam filter would call spam, so a fake
/// "your parcel is held, pay the fee" goes to Spam. Nothing is sent anywhere, deleted or blocked: a hidden kind is
/// one press away ("N hidden" at the list's foot), and "Not political" on a conversation puts it back in Messages
/// for good.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';

import '../art/app_icon.dart';

/// One kind of text, as the screens say it.
class TextKind {
  const TextKind(this.kind, {required this.label, required this.one, required this.icon, required this.about});

  final core.TextKind kind;

  /// Its section's id.
  String get id => kind.name;

  /// What the filter menu and its tab say: "Political".
  final String label;

  /// One conversation of it, for "Not …": "political".
  final String one;
  final LucideIcon icon;

  /// What Settings says of it.
  final String about;

  /// Hidden from Messages until the person shows it.
  bool get hidden => rules.hidden;
  core.RegistryKind get rules => _fields[kind]!;
  static final _fields = {for (final kind in core.TextKind.values) kind: core.registryKind(kind.name)};
}

/// The kinds, in the order a text is asked about them: the first that takes it has it.
const List<TextKind> textKinds = [
  TextKind(
    core.TextKind.debt,
    label: 'Debt collectors',
    one: 'a debt collector',
    icon: LucideMore.circleDollarSign,
    about: 'Collection agencies: an attempt to collect a debt, an account in collections, settling a balance.',
  ),
  TextKind(
    core.TextKind.political,
    label: 'Political',
    one: 'political',
    icon: LucideMore.landmark,
    about: 'Campaigns, candidates and causes: a vote, a ballot, a donation, "paid for by".',
  ),
  TextKind(
    core.TextKind.sales,
    label: 'Sales & solicitors',
    one: 'sales',
    icon: Lucide.megaphone,
    about: 'Door-to-door and other selling: tree trimming, gutters, roofs, solar, "we buy houses", offers and promo codes.',
  ),
  TextKind(
    core.TextKind.scams,
    label: 'Likely scams',
    one: 'a likely scam',
    icon: Lucide.triangleAlert,
    about: 'Wrong-number openers, strangers who are single, job offers out of nowhere, a club that wants you.',
  ),
  TextKind(
    core.TextKind.reminders,
    label: 'Payment reminders',
    one: 'a payment reminder',
    icon: LucideMore.receipt,
    about: 'Bills and payments: an amount due, a due date, autopay, a statement that is ready.',
  ),
  TextKind(
    core.TextKind.food,
    label: 'Food delivery',
    one: 'a food delivery',
    icon: LucideMore.utensils,
    about: 'Takeout and groceries: DoorDash, Uber Eats, Grubhub, Instacart, a driver or Dasher on the way, your food is here.',
  ),
  TextKind(
    core.TextKind.deliveries,
    label: 'Deliveries & tracking',
    one: 'a delivery',
    icon: LucideMore.package,
    about: 'Orders and parcels: shipped, out for delivery, delivered, a tracking number.',
  ),
  TextKind(
    core.TextKind.appointments,
    label: 'Appointments',
    one: 'an appointment',
    icon: LucideMore.calendarCheck,
    about: 'Bookings and reminders: an appointment, a reservation, "reply C to confirm".',
  ),
  TextKind(
    core.TextKind.notices,
    label: 'Notifications & receipts',
    one: 'a notification',
    icon: Lucide.bell,
    about: 'Receipts, sign-in and security alerts, subscribed and unsubscribed, surveys, balances, documents ready.',
  ),
];
class KindsPlugin extends UplinkPlugin {
  const KindsPlugin()
      : super(
          id: 'kinds',
          name: 'Kinds of text',
          home: FeatureHome.messages,
          shelf: PluginShelf.organise,
          onByDefault: true,
        );

  /// The tag a text of a kind is given: `kind`, its detail the kind's id.
  static const tag = 'kind';

  @override
  String get description => 'Texts from numbers not in your contacts are sorted by what they are about, for the filter beside the tabs.';

  @override
  LucideIcon get icon => Lucide.listFilter;

  // Its card and page on the Plugins page.
  // Its tags in the Marketplace, so a search by tag finds it beside the plugins from other developers.
  @override
  List<String> get labels => const ['sorting', 'filters'];

  @override
  String get tagline => 'Texts from strangers sorted by what they are about.';

  @override
  List<String> get adds => const ['A filter beside the tabs, with a switch for each kind', 'Deliveries, sales, political texts, debt collectors and the rest, each said as it is'];

  @override
  List<PluginReach> get reaches => const [
        PluginReach(Lucide.messageSquare, 'Texts from numbers not in your contacts', 'Read on this phone to sort them. Nothing is sent, deleted or blocked.'),
        PluginReach(Lucide.contactRound, 'Your contacts, to know who is a stranger', 'Your contacts\' own texts are never sorted.'),
      ];

  /// How strict the sorting is: relaxed (strong signs only), balanced (one strong or two others), strict (one of
  /// either).
  static const levels = [
    SettingOption('relaxed', 'Relaxed', 'Only the surest signs: "paid for by", "attempt to collect a debt", "out for delivery". Less is sorted, and less by mistake.'),
    SettingOption('balanced', 'Balanced', 'One sure sign, or two lesser ones ("vote" and "election"), as the app ships.'),
    SettingOption('strict', 'Strict', 'Any one sign, sure or lesser. Sorts the most; a text now and then lands in a kind it is not.'),
  ];

  /// What the person has set, as the core asks for it.
  static core.RegistryKinds _plan(PluginPrefs prefs) => core.registryKinds(
    prefs.get('level'), [for (final k in textKinds) prefs.flag(k.rules.switchKey)],
  );

  static core.KindChoices choicesOf(PluginPrefs prefs) {
    final plan = _plan(prefs);
    return (
      on: [
        for (final i in plan.enabled)
          (kind: textKinds[i].kind, words: core.registryTerms(prefs.get(textKinds[i].rules.wordsKey))),
      ],
      lesser: plan.lesser,
      spamFirst: prefs.flag('spam_first'),
    );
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
          final kind = core.textKind(text: facts.text, senders: facts.senders, choices: choicesOf(prefs));
          return kind == null ? const [] : [Tag(tag, kind.name)];
        },
      ];

  static PluginAction _not(TextKind k, int thread) => PluginAction(
        label: 'Not ${k.one}',
        icon: Lucide.check,
        run: (host) {
          host.move(thread, null);
          host.say('Moved to Messages');
        },
      );

  @override
  List<ListSection> get sections => [
        for (final k in textKinds)
          ListSection(
            id: k.id,
            label: k.label,
            icon: k.icon,
            filter: true,
            hidden: k.hidden,
            takes: (facts, tags, prefs) => tags.detail(tag) == k.id,
            row: (facts, tags, prefs) => RowLook(caption: tags.detail(tag) == k.id ? k.label : 'Moved here by you', word: _not(k, facts.thread)),
          ),
      ];

  @override
  List<SlotFill> get slots => [
        // A conversation's long press: out of its kind for good.
        Slots.conversationMenu.fill((place, prefs) => [
              if (core.pageItem([for (final k in textKinds) k.id], place.section) case final i?) _not(textKinds[i], place.facts.thread),
            ]),
      ];

  @override
  PluginSettingsPage? get settingsPage => PluginSettingsPage(
        hue: 'slate',
        intro: 'Texts from numbers that are not in your contacts, sorted by what they are about. The filter beside the tabs shows or hides each kind.',
        summary: (prefs) {
          final plan = _plan(prefs);
          final on = plan.enabled.length;
          final level = levels[plan.level].label;
          return '$level · $on of ${textKinds.length} kinds';
        },
      );

  @override
  List<PluginSetting> get settings => [
        const PluginSetting.heading(label: 'How strict', hint: 'Each kind has sure signs and lesser ones. How many it takes to sort a text:'),
        const PluginSetting.choice(key: 'level', label: 'Strictness', options: levels, choice: 'balanced'),
        const PluginSetting.heading(label: 'Kinds', hint: 'Switch off a kind to stop sorting texts into it. Whether a kind shows in Messages is chosen in the filter beside the tabs.'),
        for (final k in textKinds) PluginSetting.toggle(key: k.rules.switchKey, label: k.label, hint: '${k.about}${k.hidden ? ' Hidden from Messages until you show it.' : ''}', icon: k.icon),
        const PluginSetting.heading(label: 'Your own words', hint: 'A text from someone not in your contacts with any of these is sorted into that kind, as a sure sign is. Commas between them.'),
        for (final k in textKinds) PluginSetting.words(key: k.rules.wordsKey, label: 'Words for ${k.label.toLowerCase()}', icon: k.icon, placeholder: _examples[k.id]),
        const PluginSetting.heading(label: 'Where it looks'),
        const PluginSetting.toggle(key: 'groups', label: 'Group chats with strangers', hint: 'A group in which nobody is in your contacts is sorted too.', icon: Lucide.users),
        const PluginSetting.toggle(key: 'networks', label: 'Signal and Telegram', hint: 'Chats there from people you have not added, as texts are.', icon: Lucide.messageSquare),
        const PluginSetting.toggle(
          key: 'spam_first',
          label: 'Spam before shown kinds',
          hint: 'A text that looks like spam is not sorted as a delivery, a reminder or an appointment, so a fake "your parcel is held, pay the fee" stays hidden in Spam.',
          icon: Lucide.shieldCheck,
        ),
        const PluginSetting.note(
          label: 'On this phone only',
          hint: 'Texts are looked at here and sent nowhere. Nothing is deleted or blocked, and your contacts are never sorted. "Not …" on a conversation puts it back in Messages for good.',
          icon: Lucide.lock,
        ),
      ];

  static const _examples = {
    'debt': 'balance owed, collections',
    'political': 'a candidate\'s name',
    'sales': 'solar, roofing',
    'scams': 'investment club',
    'reminders': 'your landlord\'s name',
    'food': 'a local restaurant',
    'deliveries': 'a courier you use',
    'appointments': 'your dentist',
    'notices': 'a service you use',
  };
}
