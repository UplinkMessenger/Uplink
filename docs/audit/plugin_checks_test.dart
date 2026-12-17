// Offline companion to plugins.md. Run from the Uplink checkout with
// flutter test --no-pub --reporter expanded docs/audit/plugin_checks_test.dart
// The inventory, consent comparison and fake helper counts are observations.
// The assertions validate the sample pack, controls and test setup.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/human_check.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/workspaces.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/store_build.dart';
import 'package:ghost_messaging/ui/market/market_flows.dart' show packGrew;

import '../../test/inbox_account_helper_test.dart' show FakeHelper, settle, msg;

const _appVersion = '0.14.1';

PluginPack _readPack() {
  final parsed = parsePack(File('docs/audit/myturn.uplinkplugin').readAsBytesSync(), appVersion: _appVersion);
  expect(parsed.issues.map((i) => i.message), isEmpty);
  return parsed.pack!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async => null,
    ),
  );
  test('My Turn parses without warnings and keeps texts in Messages', () {
    final pack = _readPack();
    expect(lintPack(pack).map((i) => i.message), isEmpty);
    final p = PackPlugin(pack, source: PluginSource.dev);
    expect(p.sections.single.leavesMain, isFalse);
  });
  test('report consent changes when a tab starts removing texts from Messages', () {
    final pack = _readPack();
    final change = jsonDecode(jsonEncode(pack.json)) as Map<String, dynamic>;
    change['version'] = '0.2.0';
    change['rules']['sections'][0]['leavesMain'] = true;
    final other = parsePack(utf8.encode(jsonEncode(change)), appVersion: _appVersion).pack!;
    final grew = packGrew(other, pack, here: 'phone');
    debugPrint(
      'CONSENT leavesMain ${pack.rules.sections.first.leavesMain} -> ${other.rules.sections.first.leavesMain} adds=${grew.adds.length} reaches=${grew.reaches.length}',
    );
    expect(other.rules.sections.single.leavesMain, isTrue);
  });
  test('compare My Turn alone and alongside all built-ins', () {
    final pack = _readPack();
    final p = PackPlugin(pack, source: PluginSource.dev);
    final reg = PluginRegistry([...shippedPlugins, p]);
    final store = MemoryStore({PluginRegistry.switchKey(p): 'on'});
    final cases = {
      'Your table is now ready. Please return within 10 minutes.': '10 min',
      'Your table is ready. Please return within 10 minutes.': '10 min',
      'YOUR TABLE IS READY! We will hold your table for 5 minutes.': '5 min',
      'A spot has opened up. Claim it within 15 minutes.': '15 min',
      'You are off the waitlist, please respond within 30 minutes.': '30 min',
      'Your turn is up. Check in within 9 minutes.': '9 min',
      'Your spot is ready. We can hold it for 12 minutes.': '12 min',
      'Your table is ready.': null,
      'Your table is ready. Return within 100 minutes.': null,
      'Your order is ready. Please return within 10 minutes.': null,
      'When your table is ready, please return within 10 minutes.': null,
      'Your table is ready. Return within 10 minutes. Offer has expired.': null,
      'Your table is ready. Return within 10 minutes. Your verification code is 481953.': null,
      'Please check in within 10 minutes.': null,
    };
    final builtIns = PluginRegistry(shippedPlugins);
    for (final c in cases.entries) {
      final t = tryPack(pack, text: c.key, beside: builtIns, store: store);
      if (t.shadowedBy != null) debugPrint('Built-in took “${c.key}” first in ${t.shadowedBy}');
      expect(t.row?.value, c.value, reason: c.key);
      expect(t.incoming, isEmpty);
      expect(t.actions, isEmpty);
      final f = MessageFacts(thread: 1, senders: const ['72975'], text: c.key, contact: false, outgoing: false, unread: true);
      final winner = reg.sectionOf(f, reg.classify(f, store), store);
      expect(winner?.plugin == p, c.value != null && t.shadowedBy == null, reason: c.key);
      if (c.value != null && t.shadowedBy != null) {
        final withoutAppointments = MemoryStore({PluginRegistry.switchKey(p): 'on', 'plugin_kinds_kind_appointments': 'off'});
        expect(reg.sectionOf(f, reg.classify(f, withoutAppointments), withoutAppointments)?.plugin, p);
      }
    }
    for (final network in ['sms', 'slack', 'discord']) {
      final f = MessageFacts(
        thread: 1,
        senders: const ['72975'],
        text: cases.keys.first,
        contact: false,
        outgoing: false,
        network: network,
      );
      expect(reg.sectionOf(f, reg.classify(f, store), store)?.plugin == p, network == 'sms');
    }
    for (final s in packSamples) {
      expect(
        tryPack(pack, text: s.text, from: s.from).section,
        isNull,
        reason: s.id,
      );
    }
    debugPrint('SAMPLES ${packSamples.length}');
  });
  test('catalog inventory', () {
    final slots = {
      for (final slot in Slots.all)
        slot.name: [
          for (final p in shippedPlugins)
            if (p.slots.any((s) => s.slot == slot)) p.id,
        ],
    };
    debugPrint('INVENTORY total=${shippedPlugins.length} on=${shippedPlugins.where((p) => p.onByDefault).map((p) => p.id).toList()}');
    debugPrint('INVENTORY slots=$slots');
    debugPrint('INVENTORY circle=${shippedPlugins.where((p) => p.scopes.contains(PluginScope.circle)).map((p) => p.id).toList()}');
    debugPrint('INVENTORY store exclusions=${StoreBuild.pluginsLeftOut.keys} and ${StoreBuild.networkPluginPrefix}*');
  });
  for (final (service, team, chat) in [(slackService, 'T1', 'T1-C1'), (discordService, '100', 'guild:100:1')]) {
    for (final groups in [false, true]) {
      test('fake ${service.id} channel eligibility, groups $groups', () async {
        final dir = Directory.systemTemp.createTempSync('uplink-channel-eligibility');
        final time = DateTime(2026, 12, 1);
        final at = time.millisecondsSinceEpoch + 1000;
        final m = {...msg(chat, '100', 'Can we meet?', ts: at), 'group': true, 'team': team, 'kind': 'channel'};
        final helper = FakeHelper()..linked = true;
        helper.answer = (r) => switch (r['op']) {
          'workspaces' => [
            {'id': team, 'name': 'Acme', 'me': '9', 'connected': true},
          ],
          'channels' || 'chats' => [],
          'history' => {
            'messages': [m],
            'more': false,
          },
          'send' => {'id': '101', 'ts': at + 100},
          _ => null,
        };
        final n = AccountHelper(service, link: () async => helper, folder: dir.path);
        addTearDown(() async {
          n.dispose();
          await settle();
          await dir.delete(recursive: true);
        });
        await n.start(AppState());
        await settle();
        expect(n.state, InboxState.ready);
        final guard = HumanCheck(
          choices: () => HumanCheckChoices(networks: {service.id}, groups: groups),
          read: (_) => '',
          write: (_, _) {},
          now: () => time,
        );
        addTearDown(guard.dispose);
        // Establish a baseline without any chats, then introduce a new channel.
        guard.review(n);
        helper.event({
          'ev': 'chat',
          'id': chat,
          'title': '#general',
          'name': 'general',
          'team': team,
          'kind': 'channel',
          'group': true,
          'member': true,
          'last': at,
          'unread': 1,
        });
        helper.event(m);
        await settle();
        expect(n.kindOf(chat), WorkspaceChatKind.channel);
        expect(n.chats.single.group, isTrue);
        guard.review(n);
        await settle();
        await settle();
        final sends = helper.asked.where((a) => a['op'] == 'send' && a['to'] == chat).length;
        expect(sends, 0);
        expect(guard.recordOf(n.id, chat), isNull);
        debugPrint('OBSERVED ${n.id} group toggle=$groups fake channel sends=$sends status=${guard.recordOf(n.id, chat)?.state}');
      });
    }
  }
}
