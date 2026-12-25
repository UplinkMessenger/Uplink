// The notes a marketplace reviewer reads about a plugin (lookClosely in lib/ui/market/review_item.dart): each rule,
// link and native feature in it, so none is overlooked.

import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/ui/market/review_item.dart';

import '../../support/plugin_modules.dart' show coreBytes;

void main() {
  PluginPack example(String id) {
    final source = File('docs/plugins/examples/$id.uplinkplugin');
    return parsePack(source.readAsBytesSync(), appVersion: '0.14.5').pack!;
  }

  test('a reviewer can distinguish the native Vault feature from portable tools', () {
    final vault = parsePack(coreBytes('vault'), appVersion: '0.14.5', submission: true).pack!;
    expect(lookClosely(vault).single, contains('rules.core enables ${vault.name}'));
    expect(lookClosely(example('stagecues')), contains('rules.tool.pads[0] · Welcome · tada'));
    final music = lookClosely(example('listeningroom'));
    expect(music, contains('rules.tool.music · Spotify queue and desktop audio sharing'));
    expect(music, contains('rules.tool.buttons.Request a song · queues a track'));
    expect(lookClosely(example('roundtable')), contains('rules.tool.buttons.Add person · updates people'));
  });

  test('review shows a computed field’s input once, together with every external link', () {
    final pack = example('parcels');
    final notes = lookClosely(pack);
    expect(notes, contains('rules.messages.compute.summary · reads tag.track'));
    expect(notes, contains('links[0]: ${pack.links.single}'));
    expect(prettyPack({'icon': '??'}), contains('<icon: 2 bytes>'));
  });

  test('review identifies restrictions on who a rule applies to', () {
    final source = jsonDecode(File('test/fixtures/packs/parcels.uplinkplugin').readAsStringSync());
    source['permissions'] = ['sort', 'copy', 'write', 'move'];
    source['links'] = [];
    source['rules'].remove('incoming');
    source['rules']['actions'].removeAt(2);
    source['rules']['tags'][0]['when'] = {
      'from': ['72975'],
    };
    final pack = parsePack(utf8.encode(jsonEncode(source)), appVersion: '0.14.5').pack!;
    expect(lookClosely(pack), contains('rules.tags[0].when.from: only from 72975'));
  });
}
