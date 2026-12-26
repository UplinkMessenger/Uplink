import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/plugins/notify_hush.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:uplink_core/uplink_core.dart' as core;

/// What Android is told of the person's choices, to keep a hidden kind's texts from notifying (lib/plugins/notify_hush.dart;
/// GMFB-18, Matt, Android 0.12.3: "If we dont have a specific kind of message enabled like political messages we shouldn't
/// get notified via sms for those messages"): and that the core, asked with it, hides what the list hides.

/// Sets of choices.
const _scenarios = <String, Map<String, String>>{
  'as the app ships': {},
  'political shown, sales off, strict, words of their own, filed by hand': {
    'filter_political': 'on',
    'plugin_kinds_kind_sales': 'off',
    'plugin_kinds_level': 'strict',
    'plugin_kinds_words_debt': 'acme recovery, balance owed',
    'plugin_spam_always_words': 'crypto club',
    'filter_deliveries': 'off',
    'plugins_filed': '41:,42:spam,43:political,44:debt',
  },
  'kinds off, spam strictest': {
    'plugin_kinds': 'off',
    'plugin_spam_level': 'strictest',
  },
};

/// The texts each set of choices is asked about.
const _texts = <Map<String, Object>>[
  {'text': 'Chip in \$5 to keep us in this race! Paid for by Friends of Pat Rivera'},
  {'text': 'Election day is Tuesday. Make a plan to vote.'},
  {'text': 'The vote on the campaign is this week', 'note': 'two lesser signs'},
  {'text': 'Who is the best candidate for the job?', 'note': 'one lesser sign'},
  {'text': 'This is an attempt to collect a debt. Call 800-555-0100.'},
  {'text': 'Hi, this is Acme Recovery about your account'},
  {'text': 'Hi neighbor! Our crew is in your neighborhood this week doing tree trimming.'},
  {'text': 'Long time no see! I sent you the pictures from the trip'},
  {'text': 'Your package is out for delivery. Tracking number 1Z999AA10123456784'},
  {'text': 'USPS: your package is on hold, pay the redelivery fee at usps-redeliver.top now', 'note': 'a fake delivery'},
  {'text': 'Congratulations! You have won a \$500 gift card, claim now at prizes.xyz'},
  {'text': 'URGENT: your account is suspended, verify your account at bit.ly/x1'},
  {'text': 'Join our crypto club today'},
  {'text': 'Your Chase verification code is 482913. If this wasn\'t you, act immediately: chase.com', 'note': 'a code'},
  {'text': 'Hey, are we still on for dinner tonight?'},
  {'text': 'See you at 7'},
  {'text': 'Paid for by Friends of Pat Rivera', 'contact': true},
  {'text': 'Paid for by Friends of Pat Rivera', 'group': true},
  {'text': 'Hello friend', 'senders': ['+447700900123', 'promo@example.com'], 'note': 'two sender signs'},
  {'text': 'Paid for by Friends of Pat Rivera', 'thread': 41},
  {'text': 'See you at 7', 'thread': 42},
  {'text': 'See you at 7', 'thread': 43},
  {'text': 'Your package is out for delivery', 'thread': 44},
];

MessageFacts _facts(Map<String, Object> c) {
  final group = c['group'] == true;
  return MessageFacts(
    thread: (c['thread'] as int?) ?? 7,
    senders: (c['senders'] as List<String>?) ?? (group ? const ['+15559870001', '+15559870002'] : const ['+15559870001']),
    text: c['text']! as String,
    contact: c['contact'] == true,
    group: group,
    outgoing: false,
  );
}

/// Whether the list puts [facts] in a kind the filter hides.
bool _hiddenByList(PluginRegistry registry, PluginStore store, MessageFacts facts) {
  final s = registry.sectionOf(facts, registry.classify(facts, store), store);
  return s != null && s.section.filter && !NotifyHush.shown(s, store);
}

void main() {
  test('the choices written out: the kinds that are on, which are hidden, Spam, and the filings', () {
    final registry = PluginRegistry(shippedPlugins);
    final ships = NotifyHush.export(registry, MemoryStore());
    final kinds = ships['kinds']! as Map<String, Object?>;
    final list = (kinds['list']! as List).cast<Map<String, Object?>>();
    expect({for (final k in list) if (k['hide'] == true) k['id']}, {'debt', 'political', 'sales', 'scams'});
    expect(list.map((k) => k['id']).first, 'debt', reason: 'in the order a text is asked about them');
    expect(kinds['weakNeeded'], 2);
    expect((ships['spam']! as Map)['hide'], isTrue);
    expect(ships['filed'], isEmpty);

    final chosen = NotifyHush.export(registry, MemoryStore(_scenarios.values.elementAt(1)));
    final chosenKinds = chosen['kinds']! as Map<String, Object?>;
    final chosenList = (chosenKinds['list']! as List).cast<Map<String, Object?>>();
    expect(chosenList.any((k) => k['id'] == 'sales'), isFalse, reason: 'a kind switched off sorts nothing');
    expect(chosenList.firstWhere((k) => k['id'] == 'political')['hide'], isFalse);
    expect(chosenList.firstWhere((k) => k['id'] == 'deliveries')['hide'], isTrue);
    expect(chosenList.firstWhere((k) => k['id'] == 'debt')['words'], ['acme recovery', 'balance owed']);
    expect(chosenKinds['weakNeeded'], 1);
    // "Not political" (the main list) lets it through; Spam and debt are hidden; political is shown here.
    expect(chosen['filed'], {'41': false, '42': true, '43': false, '44': true});

    final off = NotifyHush.export(registry, MemoryStore(_scenarios.values.elementAt(2)));
    expect(off['kinds'], isNull);
    expect((off['spam']! as Map)['base'], 1);
  });

  test('no notification is made for what the list hides, and one is for the rest', () {
    for (final e in _scenarios.entries) {
      final registry = PluginRegistry(shippedPlugins);
      final store = MemoryStore(e.value);
      final choices = jsonEncode(NotifyHush.export(registry, store));
      final hidden = <bool>{};
      for (final c in _texts) {
        final facts = _facts(c);
        final hides = _hiddenByList(registry, store, facts);
        final hushes = core.hushesText(choices: choices, thread: facts.thread, senders: facts.senders, group: facts.group, stranger: !facts.contact, text: facts.text);
        expect(hushes, hides, reason: '${e.key}: $c');
        hidden.add(hides);
      }
      expect(hidden, {true, false}, reason: e.key);
    }
  });
}
