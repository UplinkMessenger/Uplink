// Running a relay from the app and joining one (lib/ui/network/relay_host_section.dart): its address, port, pass phrase and
// invitations. A relay somebody else offers is contacted only once the person agrees.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/ui/qr.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/net/relay_choice.dart';
import 'package:ghost_messaging/relay_host/address.dart';
import 'package:ghost_messaging/relay_host/hosting.dart';
import 'package:ghost_messaging/relay_host/words.dart';
import 'package:ghost_messaging/ui/network/relay_host_section.dart';
import 'package:glacier/glacier.dart';

import '../../support/list_harness.dart';
import '../../support/relay_actions.dart';
import '../../support/settings_actions.dart';

const _local = 'ws://192.168.1.9:7787/hub';
final _direct = "ghost-relay://${'ab' * 16}?n=${'cd' * 32}";

class _Network extends Fake implements Net {
  _Network(this.relayHost);
  @override
  final _Host relayHost;
}

class _Host extends Fake with ChangeNotifier implements RelayHosting {
  @override
  bool get on => true;
  @override
  HostState get state => HostState.up;
  @override
  ViaLink get viaLink => const ViaLink(ViaKind.stays);
  @override
  String via = Net.defaultHub;
  @override
  String? get placeCity => 'Oslo';
  @override
  bool placeShown = false;
  @override
  Future<void> setPlaceShown(bool on) async {
    placeShown = on;
    notifyListeners();
  }

  @override
  bool lan = true;
  @override
  List<String> lanUrls = [_local];
  @override
  int port = 7787;
  @override
  Future<void> setLan(bool on) async {
    lan = on;
    notifyListeners();
  }

  @override
  bool get directBuilt => true;
  @override
  bool directOn = true;
  @override
  String? directUrl = _direct;
  @override
  bool get directHelped => false;
  @override
  bool get hasPass => saved != null;
  String? saved;
  @override
  String? problem;
  Completer<void>? saving;
  final submitted = <String?>[];
  @override
  Future<void> setPass(String? phrase) async {
    submitted.add(phrase);
    await saving?.future;
    if (problem != null) throw StateError(problem!);
    saved = phrase;
    notifyListeners();
  }

  @override
  Future<String?> setPort(int next) async {
    if (next < 1024 || next > 65535) return 'That port is unavailable.';
    port = next;
    notifyListeners();
    return null;
  }

  @override
  Future<String?> setVia(String typed) async {
    if (typed == 'bad') return 'Use a public address.';
    via = typed.isEmpty ? Net.defaultHub : typed;
    notifyListeners();
    return null;
  }
}

Finder _input(String control) => find.descendant(of: keyed('host-$control-field'), matching: find.byType(EditableText));

void main() {
  late _Host host;
  late ListPhone phone;
  final shared = <Object?>[];
  setUp(() {
    shared.clear();
    phone = ListPhone([])..install();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (
      call,
    ) async {
      if (call.method == 'shareText') shared.add((call.arguments as Map)['text']);
      return null;
    });
    host = _Host();
    addTearDown(host.dispose);
  });
  Future<void> draw(WidgetTester tester) async {
    final net = _Network(host);
    await drawSettings(
      tester,
      ListenableBuilder(
        listenable: host,
        builder: (context, _) => SingleChildScrollView(child: Column(children: relayHostMoreSections(context, net, via: true))),
      ),
      size: const Size(560, 2600),
    );
  }

  Future<void> dismissToast(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
  }

  testWidgets('changing the public relay reports validation, succeeds on correction and can return to the default', (tester) async {
    await draw(tester);
    await tester.enterText(_input('via'), 'bad');
    await press(tester, keyed('host-via-use'));
    expect(find.text('Use a public address.'), findsOneWidget);
    expect(host.via, Net.defaultHub);
    await tester.enterText(_input('via'), 'wss://relay.example.org/hub');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(host.via, 'wss://relay.example.org/hub');
    expect(keyed('host-via-problem'), findsNothing);
    expect(find.textContaining('relay.example.org now'), findsOneWidget);
    await dismissToast(tester);
    await tester.enterText(_input('via'), '');
    await press(tester, keyed('host-via-use'));
    expect(host.via, Net.defaultHub);
  });
  testWidgets('the city appears only after opting in, and turning off LAN access removes its links', (tester) async {
    await draw(tester);
    expect(find.textContaining('Oslo'), findsNothing);
    Finder toggle(String key) => find.descendant(of: keyed(key), matching: find.byType(GlacierSwitch));
    await press(tester, toggle('host-place'));
    expect(host.placeShown, isTrue);
    expect(find.textContaining('Oslo'), findsOneWidget);
    await press(tester, toggle('host-lan'));
    expect(host.lan, isFalse);
    expect(keyed('host-lan-qr'), findsNothing);
    expect(keyed('host-port'), findsNothing);
    expect(keyed('host-direct-qr'), findsOneWidget);
  });
  for (final kind in ['lan', 'direct']) {
    final lan = kind == 'lan';
    final address = lan ? _local : _direct;
    testWidgets('$kind copy, system share and QR use the displayed relay address', (tester) async {
      await draw(tester);
      await press(tester, keyed(lan ? 'host-lan-0' : 'host-direct'));
      expect(phone.copied, [address]);
      await dismissToast(tester);
      await press(tester, find.text('Share the link').at(lan ? 0 : 1));
      expect(shared, [relayLink(address)]);
      await press(tester, keyed('host-$kind-qr'));
      expect(tester.widget<QrView>(keyed('host-code')).data, relayLink(address));
      await popPage(tester);
      expect(keyed('host-code'), findsNothing);
    });
    testWidgets('$kind retains the visible QR target if the network changes before the view rebuilds', (tester) async {
      await draw(tester);
      // Address availability may change in the frame between the last build and the gesture.
      host.lanUrls = [];
      host.directUrl = null;
      await tester.tap(keyed('host-$kind-qr'));
      await settle(tester);
      expect(tester.widget<QrView>(keyed('host-code')).data, relayLink(address));
    });
  }
  testWidgets('Direct distinguishes disabled, awaiting an address, and missing helper', (tester) async {
    host.directOn = false;
    await draw(tester);
    expect(find.text(directOffWords), findsOneWidget);
    host.directOn = true;
    host.directUrl = null;
    await host.setLan(true);
    await settle(tester);
    expect(find.text('Bringing Direct up…'), findsOneWidget);
    expect(keyed('host-direct-qr'), findsNothing);
    host.directUrl = _direct;
    await host.setLan(true);
    await settle(tester);
    expect(keyed('host-direct-helper'), findsOneWidget);
    expect(keyed('host-direct-qr'), findsOneWidget);
  });
  testWidgets('LAN port errors can be corrected from the keyboard without changing a valid port early', (tester) async {
    await draw(tester);
    await tester.enterText(_input('port'), '');
    await press(tester, keyed('host-port'));
    expect(find.textContaining('1024 to 65535'), findsOneWidget);
    await tester.enterText(_input('port'), '900');
    await press(tester, keyed('host-port'));
    expect(find.text('That port is unavailable.'), findsOneWidget);
    expect(host.port, 7787);
    await tester.enterText(_input('port'), '9999');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(host.port, 9999);
    expect(keyed('host-port-problem'), findsNothing);
    expect(find.textContaining('use port 9999 now'), findsOneWidget);
  });
  testWidgets('failed pass phrase save preserves input and re-enables retry and removal', (tester) async {
    host.problem = 'Cannot write the relay folder';
    await draw(tester);
    await tester.enterText(_input('pass'), '  ');
    await press(tester, keyed('host-pass-set'));
    expect(host.submitted, isEmpty);
    await tester.enterText(_input('pass'), 'example pass');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.text(host.problem!), findsOneWidget);
    expect(tester.widget<EditableText>(_input('pass')).controller.text, 'example pass');
    expect(host.hasPass, isFalse);
    await dismissToast(tester);
    host.problem = null;
    await press(tester, keyed('host-pass-set'));
    expect(host.saved, 'example pass');
    expect(tester.widget<EditableText>(_input('pass')).controller.text, isEmpty);
    await dismissToast(tester);
    await press(tester, keyed('host-pass-clear'));
    expect(host.hasPass, isFalse);
    expect(host.submitted, ['example pass', 'example pass', null]);
  });
  testWidgets('a pending pass phrase save prevents repeat submissions and leaves later edits intact', (tester) async {
    host.saving = Completer<void>();
    await draw(tester);
    await tester.enterText(_input('pass'), 'first pass');
    await press(tester, keyed('host-pass-set'));
    await tester.enterText(_input('pass'), 'next pass');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(host.submitted, ['first pass']);
    host.saving!.complete();
    await settle(tester);
    expect(host.saved, 'first pass');
    expect(tester.widget<EditableText>(_input('pass')).controller.text, 'next pass');
  });
  testWidgets('an incomplete link explains the problem, while a valid invitation can be declined before any connection', (tester) async {
    await draw(tester);
    final context = tester.element(keyed('host-via'));
    await askToUseRelay(context, 'ghostmsg://relay');
    await settle(tester);
    expect(find.textContaining('complete. Ask for it again.'), findsOneWidget);
    await dismissToast(tester);
    final net = RelayChoices();
    addTearDown(net.dispose);
    final pending = askToUseRelay(context, relayLink(_local), net: net);
    await settle(tester);
    expect(find.text('Check this relay?'), findsOneWidget);
    await popPage(tester);
    await pending;
    expect(net.checked, isEmpty);
    expect(find.text('Check this relay?'), findsNothing);
  });
  testWidgets('an accepted invitation checks that address before asking to move and transmitting the pass phrase', (tester) async {
    await draw(tester);
    final net = RelayChoices()
      ..answer = RelayCheck.answered(
        const Duration(milliseconds: 10),
        hosted: true,
        asksPass: true,
        relay: HubRelay(id: 'r', key: 'k', url: _local, fed: true),
      );
    addTearDown(net.dispose);
    final pending = askToUseRelay(tester.element(keyed('host-via')), relayLink(_local), net: net);
    await settle(tester);
    expect(net.checked, isEmpty);
    await selectText(tester, 'Check it');
    expect(net.checked, [_local]);
    expect(net.hubUrl, Net.defaultHub);
    await tester.enterText(find.descendant(of: keyed('relay-pass'), matching: find.byType(EditableText)), '  pass phrase  ');
    await selectText(tester, 'Use this relay');
    await pending;
    expect(net.hubUrl, _local);
    expect(net.pass, 'pass phrase');
    expect(find.textContaining('Using '), findsOneWidget);
  });
  testWidgets('the explicit Check action grants permission to contact a relay', (tester) async {
    await draw(tester);
    final allowed = checkFirst(tester.element(keyed('host-via')), _local);
    await settle(tester);
    await selectText(tester, 'Check it');
    expect(await allowed, isTrue);
  });
}
