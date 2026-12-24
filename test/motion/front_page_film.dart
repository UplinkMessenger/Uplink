// The front page of TL;DR on film (lib/ui/tldr/tldr_front_page.dart): the cards of the studio's own conversations, one of
// them with a photo in it.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/tldr/tldr_layout.dart';
import 'package:ghost_messaging/ui/tldr/tldr_dashboard.dart';

import '../studio/fixtures.dart';
import 'film.dart';

/// The studio's phone, with a photo in one of its messages: `build/motion/in/cabin.png`, or else a face.
class _Phone implements SmsCalls, CapableCalls {
  _Phone(this.phone);
  final StudioPhone phone;

  @override
  Set<String> get caps => phone.caps;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method != 'part') return phone.invokeMethod<T>(method, arguments);
    final kept = File('../../build/motion/in/cabin.png');
    return (kept.existsSync() ? Uint8List.fromList(kept.readAsBytesSync()) : studioFace(0)) as T?;
  }
}

void main() {
  late StudioData data;
  setUpAll(() async {
    data = await filmSet();
    var id = 0;
    Map<String, Object?> said(int? who, String words, int minutes, {bool photo = false}) => {
      'id': 1000 + ++id, 'kind': 'mms', 'address': who == null ? '' : number(who), 'body': words, 'date': ago(minutes), 'outgoing': who == null, 'state': who == null ? 'delivered' : 'received',
      if (photo) 'parts': [{'id': 77, 'type': 'image/png', 'name': 'cabin.png'}],
    };
    data.phone.history[10] = [
      said(1, 'I have the keys. Who can bring wood?', 9),
      said(2, 'Jordan is bringing the speaker', 12),
      said(null, 'Count me in', 14),
      said(0, 'Two nights, and there is a fire pit', 16),
      said(0, 'The cabin is ours from Friday', 18, photo: true),
    ];
    data.phone.rows.firstWhere((r) => r['id'] == 10)
      ..['date'] = ago(9)
      ..['snippet'] = 'I have the keys. Who can bring wood?'
      ..['unread'] = true;
    Sms.calls = _Phone(data.phone);
    // Read here, where the clock is real: one read under a film's clock never lands in the next film.
    await Sms.instance.part(77);
  });

  for (final (name, slots, size) in const [
    ('front-page', '["frontPage",0,0,12,9],["needsReply",0,9,6,5],["feed",6,9,6,5]', Size(1180, 820)),
    ('front-page-small', '["frontPage",0,0,6,8],["needsReply",6,0,6,8]', Size(1180, 640)),
    ('front-page-phone', '["frontPage",0,0,12,10]', Size(390, 780)),
  ]) {
    film(name, 'The day opens as a front page', (f) async {
      f.state.set(TldrLayout.preference, '[$slots]');
      final shown = ValueNotifier(true);
      await f.open(size: size, screen: ValueListenableBuilder(valueListenable: shown, builder: (_, on, _) => on ? const TldrDashboard() : const SizedBox.expand()));
      await f.rest();
      f.hideHand();
      // Away and back, so it is seen to open.
      shown.value = false;
      await f.rest();
      await f.shoot(name, Offset.zero & size, () async {
        shown.value = true;
        // The photo is read and unpacked in real time, which a film's clock does not wait for.
        for (var i = 0; i < 4; i++) {
          await f.tester.pump();
          await f.real(90);
        }
        await f.roll(3000);
      });
    }, () => data);
  }
}
