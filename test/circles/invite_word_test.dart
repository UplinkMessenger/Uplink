import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/invite_word.dart';
import 'package:ghost_messaging/invites/invite_relay.dart' show InviteRelayError;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:uplink_crypto/crypto.dart';

import '../support/relay_words.dart';

/// A circle's invite word (lib/circles/invite_word.dart). With WORD_FIXTURE=1 it also writes build/word-check/, which
/// the site's /c/ page is checked against.
void main() {
  test('why a word can\'t be had is said in words', () {
    expect(inviteWordProblem('ab'), contains('3 to 32'));
    expect(inviteWordProblem('Support'), '"support" is kept for Uplink itself. Try another.');
    expect(inviteWordProblem('Book Club!'), isNull);
    expect(inviteWordIn('Join us: https://gogho.st/c/bookclub tonight'), 'bookclub');
  });

  test('set, found and taken through the relay\'s words, which is told only a hash', () async {
    final held = <String, ({String owner, String b})>{};
    InviteWords as(String who) => InviteWords(ask: (what) async {
          final h = what['h'] as String;
          switch (what['dir']) {
            case 'word-set':
              if (held[h] != null && held[h]!.owner != who) throw const InviteRelayError('Taken');
              held[h] = (owner: who, b: what['b'] as String);
              return {'dir': 'word-set', 'ok': true};
            case 'word':
              return {'dir': 'word', 'b': held[h]?.b};
            default:
              held.remove(h);
              return {'dir': 'word-drop', 'ok': true};
          }
        });
    final maya = Circles.forTest(signer: KeysSigner(NetKeys.generate())), sam = Circles.forTest(signer: KeysSigner(NetKeys.generate()));
    final hers = (await maya.make(name: 'Book Club'))!, his = (await sam.make(name: 'Readers'))!;
    await maya.setInviteWord(hers, 'bookclub', words: as('maya'));
    expect(maya.bySeed(hers.seed)!.inviteWord, 'bookclub');
    expect(held.keys, [inviteWordHash('bookclub')]);
    final blob = held.values.single.b;
    expect(await openInviteWord('bookclub', blob), hers.link);
    expect(await openInviteWord('bookclubs', blob), isNull);
    if (Platform.environment['WORD_FIXTURE'] == '1') {
      Directory('build/word-check/word').createSync(recursive: true);
      File('build/word-check/word/${inviteWordHash('bookclub')}').writeAsStringSync(jsonEncode({'b': blob}));
      File('build/word-check/expected.txt').writeAsStringSync(hers.link);
    }

    expect(await as('sam').resolve('bookclub', circles: sam), hers.link);
    expect(await as('sam').resolve('nobody-here', circles: sam), isNull);
    await expectLater(sam.setInviteWord(his, 'bookclub', words: as('sam')), throwsA(isA<InviteRelayError>()));
    expect(sam.bySeed(his.seed)!.inviteWord, isNull);
  });
}
