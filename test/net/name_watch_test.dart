import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/people.dart' show quietly;
import 'package:uplink_core/uplink_core.dart' show NameChange, NameKind;

import '../support/relay_app.dart';
import '../support/relay_net.dart';

/// The watch on names over a relay with its directory (docs/network/open-network.md, section 3). The core has its rules, and
/// their tests (native/core/src/people/name_watch.rs).
void main() {
  test('a friend\'s username the relay gives to another account now is said of them, and they are told; not once nobody holds it', () async {
    final net = RelayNet();
    final relay = net.relay('a.test');
    final alex = RelayApp(net, 'alex', relay);
    // A notice is a dated envelope. All three devices live through the same days as the name watch.
    final maya = RelayApp(net, 'maya', relay, now: alex.time.now), mallory = RelayApp(net, 'mallory', relay, now: alex.time.now);
    final notices = <NameChange>[];
    final sub = Buddies.nameNotices.listen(notices.add);
    addTearDown(() async {
      await sub.cancel();
      await Future.wait([alex.stop(), maya.stop(), mallory.stop()]);
    });
    await Future.wait([alex.start(), maya.start(), mallory.start()]);
    await alex.buddies.add('maya');
    await until(() => maya.buddies.requests.isNotEmpty, 'the request never reached Maya');
    await maya.buddies.accept(maya.buddies.requests.single);
    await until(() => alex.buddies.friends.isNotEmpty, 'her yes never reached Alex');
    const day = Duration(days: 1);
    await alex.time.pass(day);
    expect(alex.buddies.names.value!.watched, 1);
    expect(alex.buddies.names.value!.friends, isEmpty);

    maya.hub.sayHandles({'dir': 'release', 'name': 'maya'});
    await until(() => relay.hub.handles!.usernameOf(maya.id) == null, 'Maya never let go of it');
    mallory.hub.sayHandles({'dir': 'claim', 'name': 'maya'});
    await until(() => relay.hub.handles!.usernameOf(mallory.id) == 'maya', 'Mallory never got the username');
    // Compare the first warning to the list before the following day's repeat
    // updates its receipt time. Only the first should have raised a notice.
    await alex.time.pass(day);
    final (:friend, :change) = alex.buddies.names.value!.friends.single;
    expect((friend, change.username, change.other, change.kind), (maya.id, 'maya', mallory.id, NameKind.friend));
    await until(() => notices.isNotEmpty, 'she was never told');
    expect(notices.single, maya.buddies.names.value!.told.single);
    expect((notices.single.kind, notices.single.by, notices.single.other), (NameKind.told, alex.id, mallory.id));
    await alex.time.pass(day);
    expect(notices, hasLength(1));
    expect(alex.buddies.byId(maya.id)!.state, 'yes', reason: 'who she is to him is as it was');

    mallory.hub.sayHandles({'dir': 'release', 'name': 'maya'});
    await until(() => relay.hub.handles!.usernameOf(mallory.id) == null, 'Mallory never let go of it');
    await alex.time.pass(day * 2);
    expect(alex.buddies.names.value!.friends, isEmpty);
  });

  test('what checks the relay starts quietly: nothing it throws, at once or later, stops what starts after it', () async {
    var after = false;
    await Future<void>.value()
        .then((_) => quietly(() => throw StateError('at once')))
        .then((_) => quietly(() async {
              await Future<void>.delayed(Duration.zero);
              throw StateError('later');
            }))
        .then((_) => after = true);
    expect(after, isTrue);
  });
}
