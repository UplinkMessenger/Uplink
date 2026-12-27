import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/link/link.dart';
import 'package:ghost_messaging/sms.dart';

void main() {
  test('remembered phone addresses retain their spelling and valid port range', () {
    const peers = {
      ' home:0001 ': 'home:1',
      '[home]:65535': 'home:65535',
      '10.0.0.8:+443': '10.0.0.8:443',
      '::1: 443': '[::1]:443',
      '[fe80::1%en0]:47811': '[fe80::1%en0]:47811',
      'name:0x50': 'name:80',
      '[]:8': null,
      ':42': null,
      'home': null,
      'home:0': null,
      'home:-1': null,
      'home:65536': null,
    };
    for (final MapEntry(:key, :value) in peers.entries) {
      expect(Peer.parse(key)?.toString(), value, reason: key);
    }
  });

  test('Google groups and unresolved placeholders never become direct SMS', () {
    const tagged = Person(address: 'A', gmGroup: 'group');
    const direct = Person(address: 'B');
    const unresolved = Person(address: ' user@RCS.GOOGLE.COM ');
    expect(gmGroupOf([]), isNull);
    expect(gmGroupOf([direct]), isNull);
    expect(gmGroupOf([tagged, tagged]), 'group');
    expect(gmGroupOf([tagged, direct]), '');
    expect(gmGroupOf([direct, tagged]), '');
    expect(gmGroupOf([unresolved]), '');
  });

  test('an untyped attachment gets its sound and picture hints from its name', () {
    const sound = Attachment(id: 1, type: 'application/octet-stream', name: 'a.OPUS');
    const image = Attachment(id: 2, type: '', name: 'p/ghost-sticker1.png');
    const video = Attachment(id: 3, type: 'video/quicktime', name: 'video.weird');
    const octet = Attachment(id: 4, type: 'video/3gpp', name: 'a.WAV');
    expect((sound.isAudio, sound.isImage, sound.ending), (true, false, 'opus'));
    expect((image.isImage, image.isSticker, image.ending), (true, true, 'png'));
    expect((video.isVideo, video.ending), (true, 'mov'));
    expect((octet.isAudio, octet.ending), (false, 'wav'));
    expect(const Attachment(id: 5, type: 'audio/amr').ending, 'amr');
    expect(const Attachment(id: 6, type: 'application/x-ogg').isAudio, isTrue);
    expect(const Attachment(id: 7, type: '', name: '.ogg').isAudio, isFalse);
  });

  test('device answers keep valid lower-case ids and SMS availability', () {
    final id = 'a1' * 16;
    final invalid = id.toUpperCase();
    final peer = E2eState.from({'state': 'on', 'id': invalid, 'others': [id, invalid, 'bad', 12, id], 'friend': 'yes', 'plain': 1});
    expect(peer.id, isNull);
    expect(peer.otherIds, [id, id]);
    expect((peer.on, peer.plainWarning, peer.isFriend, peer.offerable), (true, true, true, false));
    expect(const E2eState(hasGhost: true).offerable, isTrue);
    expect(const E2eState(hasGhost: true, declined: true).offerable, isFalse);
    expect(SmsStatus.from({'sms': true, 'bridge': true}).beside, isTrue);
    expect(SmsStatus.from({'sms': true}).usable, isFalse);
    expect(SmsStatus.from({'isDefault': true, 'sms': true, 'bridge': true}).beside, isFalse);
    expect(const MmsStatus(sim: false, dataOn: false, allowed: false).obstacle, 'There is no SIM for texts');
    expect(const MmsStatus(allowed: false, dataOn: false).obstacle, 'The carrier has picture messaging switched off for this SIM');
    expect(const MmsStatus().obstacle, isNull);
    expect(const VideoPreview(videoHeight: 479, videoWidth: 1024).small, isTrue);
    expect(const VideoPreview(videoHeight: 480, videoWidth: 1024).small, isFalse);
    expect(const VideoPreview(videoHeight: 0, videoWidth: 120).small, isFalse);
  });
}
