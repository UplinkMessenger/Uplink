// Render Uplink layouts with example data. No network, wallet or payment links.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/appearance/accent.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/kit/settings_css.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/main.dart' show InkOverrides, ghostTypography;
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/common/text_scale.dart';
import 'package:glacier/glacier.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:ghost_messaging/kit/settings_kit.dart';
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/desktop/ui/qr.dart';
import 'package:ghost_messaging/ui/people/premium_mark.dart';
import 'package:ghost_messaging/sms.dart' show Person;

const _phone = Size(390, 844), _computer = Size(1100, 720);
Future<void> _fonts() async {
  Future<void> family(String name, String file) async {
    final loader = FontLoader(name)..addFont(File(file).readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
    await loader.load();
  }

  await family('Inter Variable', 'assets/fonts/InterVariable-latin.ttf');
  await family('JetBrains Mono Variable', 'assets/fonts/JetBrainsMonoVariable-latin.ttf');
  await family('Arimo', 'assets/fonts/ArimoVariable.ttf');
  await family('Ghost Emoji Noto', 'assets/emoji/NotoColor.ttf');
}

/// The app's stylesheets, as it reads them when it starts (lib/main.dart).
Future<AccentSheets> _sheets(WidgetTester tester) async {
  final accents = (await tester.runAsync(AccentSheets.load))!;
  installSettingsStyles(accents.base);
  return accents;
}

AppState _dark() => AppState()
  ..setTheme('dark')
  ..set(NavStyle.pref, NavStyle.classic.name);

/// Draws [screen] as the app would, dark, on a phone (3x) or a computer's window (2x).
Future<void> _pump(WidgetTester tester, AccentSheets accents, Widget screen, AppState state, {bool computer = false, Size? size, Object? key}) async {
  final at = size ?? (computer ? _computer : _phone);
  const ratio = 1.0;
  tester.view.physicalSize = at * ratio;
  tester.view.devicePixelRatio = ratio;

  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: ListenableBuilder(
        listenable: state,
        builder: (context, _) => WidgetsApp(
          color: const Color(0xFF4F5BD5),
          debugShowCheckedModeBanner: false,
          pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => b(c)),
          builder: (context, child) => GlacierTheme(
            sheet: accents.of(state),
            attrs: ghostAttrs(state, computer ? 'desktop' : 'mobile'),
            typography: ghostTypography('noto'),
            child: InkOverrides(
              child: GlacierToastProvider(child: AppTextScale(child: child!)),
            ),
          ),
          home: KeyedSubtree(key: ValueKey(key ?? screen.runtimeType), child: screen),
        ),
      ),
    ),
  );
  await _settle(tester, 20);
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await tester.pump(const Duration(milliseconds: 500));
}

Future<void> _settle(WidgetTester tester, [int frames = 12]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

const _g = SizedBox(height: 22);
const _s = SizedBox(height: 12);
void _tap() {}
SettingRow _item(String label, {LucideIcon? icon, String? value, String? hint, bool open = false, Color? accent}) => SettingRow(
  label: label,
  icon: label.startsWith('@')
      ? null
      : icon == null
      ? null
      : icon == LucideMore.badgeCheck
      ? const PremiumMark(size: 22)
      : AppIcon(icon, size: 18, color: accent),
  labelAfter: label.startsWith('@') ? const Padding(padding: EdgeInsets.only(left: 3), child: PremiumMark(size: 21)) : null,
  labelColor: accent,
  value: value == null ? null : Text(value),
  hint: hint == null ? null : Text(hint),
  onPress: open ? _tap : null,
);
Widget _screen(BuildContext context, int index) {
  final t = context.tokens;
  final accent = t.color('app-accent');
  final dim = t.color('app-ink-2');
  Widget note(String text) => Text(
    text,
    style: pageText(t, 14, color: dim, height: 1.45),
    textAlign: TextAlign.center,
  );
  Widget hero(String name, String hint, LucideIcon icon) => Column(
    children: [
      Container(
        width: 64,
        height: 64,
        alignment: Alignment.center,
        decoration: BoxDecoration(shape: BoxShape.circle, color: accent.withValues(alpha: .14)),
        child: icon == LucideMore.badgeCheck ? const PremiumMark(size: 44) : AppIcon(icon, size: 32, color: accent),
      ),
      _s,
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(name, style: pageText(t, 27, weight: 'semibold')),
          if (index == 4 || index == 5) ...[const SizedBox(width: 4), const PremiumMark(size: 30)],
        ],
      ),
      const SizedBox(height: 5),
      note(hint),
    ],
  );
  Widget action(String text, LucideIcon icon) => GlacierPressable(
    onPressed: _tap,
    builder: (context, state) => Container(
      height: 50,
      decoration: BoxDecoration(color: t.color('app-ink'), borderRadius: BorderRadius.circular(t.radius('lg'))),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          AppIcon(icon, size: 19, color: t.color('app-paper')),
          const SizedBox(width: 8),
          Text(
            text,
            style: pageText(t, 15, weight: 'semibold', color: t.color('app-paper')),
          ),
        ],
      ),
    ),
  );
  Widget page(String title, List<Widget> children) => GhostPage(
    title: title,
    onBack: _tap,
    body: ListView(primary: false, padding: const EdgeInsets.fromLTRB(18, 14, 18, 16), children: children),
  );
  Widget handle(String name, {bool premium = true, double size = 17}) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(name, style: pageText(t, size, weight: 'semibold')),
      if (premium) ...[const SizedBox(width: 3), PremiumMark(size: size * 1.25)],
    ],
  );
  Widget face(String who, [double size = 48]) => Avatar(
    people: [Person(address: 'demo-$who', name: who)],
    size: size,
    presence: false,
  );
  Widget person(String who, String tag, {bool premium = false, String? time, String? preview}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 13),
    child: Row(
      children: [
        face(who),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  handle(tag, premium: premium),
                  const Spacer(),
                  if (time != null) Text(time, style: pageText(t, 13, color: dim)),
                ],
              ),
              const SizedBox(height: 3),
              Text(preview ?? who, style: pageText(t, 15, color: dim)),
            ],
          ),
        ),
      ],
    ),
  );
  Widget line() => Container(margin: const EdgeInsets.only(left: 62), height: 0.5, color: t.color('app-ink').withValues(alpha: .1));
  if (index == 9) {
    return page('Messages', [
      const GlacierInput(leadingIcon: AppIcon(Lucide.search, size: 18), placeholder: 'Search', ariaLabel: 'Search'),
      _s,
      person('Maya Chen', '@maya', premium: true, time: '1:42 PM', preview: 'I’ll send the photos tonight!'),
      line(),
      person('Owen Brooks', '@owen#3614', time: '1:18 PM', preview: 'Sounds good to me.'),
      line(),
      person('Leila Flores', '@leila', premium: true, time: '12:07 PM', preview: 'See you by the lake'),
      line(),
      person('Jordan Li', '@jordan#4429', time: '11:14 AM', preview: 'Are we still on for Saturday?'),
      line(),
      person('Tae Park', '@tae#9514', time: '10:37 AM', preview: 'Loved the album.'),
      line(),
      person('Sasha Ives', '@sasha', premium: true, time: 'Yesterday', preview: 'Thanks for sharing this!'),
      line(),
      person('Yara Wells', '@yara#1835', time: 'Yesterday', preview: 'Just got here.'),
    ]);
  }
  if (index == 10) {
    return page('Find people', [
      const GlacierInput(leadingIcon: AppIcon(Lucide.search, size: 18), defaultValue: 'maya', ariaLabel: 'Search'),
      _g,
      Text('On Uplink', style: pageText(t, 18, weight: 'semibold')),
      person('Maya Chen', '@maya', premium: true),
      line(),
      person('Maya Reeves', '@maya#1084'),
      line(),
      person('Maya Miles', '@maya#1532'),
      line(),
      person('Maya Chen', '@maya.chen', premium: true),
      _g,
      PaneSection(
        title: 'About this checkmark',
        children: [
          SettingRow(
            icon: const PremiumMark(size: 24),
            label: 'Premium username',
            hint: const Text('This account holds the registered name on Monad. The check only applies to that username.'),
          ),
        ],
      ),
    ]);
  }
  if (index == 11) {
    return page('Profile', [
      _s,
      Center(child: face('Maya Chen', 94)),
      _s,
      Center(
        child: Text('Maya Chen', style: pageText(t, 26, weight: 'semibold')),
      ),
      const SizedBox(height: 5),
      Center(child: handle('@maya', size: 19)),
      _g,
      note('On a walk'),
      _g,
      PaneSection(
        children: [
          _item('Message', icon: Lucide.messageSquare, open: true),
          _item('Start a call', icon: Lucide.phone, open: true),
          _item('Share profile', icon: Lucide.share2, open: true),
        ],
      ),
      _g,
      PaneSection(
        title: 'Registered usernames',
        footer: const Text('Both usernames reach this account.'),
        children: [
          _item('@maya', value: 'Primary', open: true),
          _item('@maya.chen', value: 'Alias', open: true),
        ],
      ),
    ]);
  }
  if (index == 6) {
    return page('Profile', [
      const SizedBox(height: 8),
      GlacierSegmentedControl(
        fullWidth: true,
        value: 'profile',
        options: const [
          GlacierSegmentedOption(value: 'profile', label: Text('Profile')),
          GlacierSegmentedOption(value: 'appearance', label: Text('Appearance')),
          GlacierSegmentedOption(value: 'identity', label: Text('Identity')),
        ],
        onValueChange: (_) {},
      ),
      _g,
      PaneSection(
        title: 'Username',
        children: [
          _item('Change username', icon: Lucide.atSign, value: '@maya#1023', open: true),
          _item('Register premium username', icon: LucideMore.badgeCheck, hint: 'Get @maya without the number', value: '1 MON + gas', open: true),
        ],
      ),
      _g,
      PaneSection(
        title: 'What friends see',
        children: [
          _item('Display name', icon: Lucide.userRound, value: 'Maya Chen', open: true),
          _item('Status', icon: Lucide.messageSquare, value: 'On a walk', open: true),
          _item('Profile photo', icon: Lucide.image, open: true),
        ],
      ),
    ]);
  }
  if (index == 7) {
    return page('Register @maya', [
      const SizedBox(height: 8),
      GlacierSegmentedControl(
        fullWidth: true,
        value: 'phone',
        options: const [
          GlacierSegmentedOption(value: 'this', label: Text('This Mac')),
          GlacierSegmentedOption(value: 'phone', label: Text('Uplink on phone')),
          GlacierSegmentedOption(value: 'wallet', label: Text('External wallet')),
        ],
        onValueChange: (_) {},
      ),
      _g,
      const Center(child: QrView(data: 'Uplink design preview. No payment or reservation.', size: 210)),
      _g,
      note('Scan with Uplink on your paired phone to review and sign.'),
      _g,
      PaneSection(
        footer: const Text('No payment is sent until you sign on your phone.'),
        children: [
          _item('Reservation expires in', icon: Lucide.clock, value: '09:42'),
          _item('Registration', value: '1 MON'),
          _item('Estimated network fee', value: '0.026 MON'),
          _item('Total', value: '1.026 MON'),
        ],
      ),
    ]);
  }
  switch (index) {
    case 0:
      return page('Profile', [
        hero('Maya Chen', '@maya#1023', Lucide.userRound),
        _g,
        PaneSection(
          title: 'Username',
          children: [
            _item('Change username', icon: Lucide.atSign, open: true),
            _item('Register premium username', icon: LucideMore.badgeCheck, hint: 'Get @maya without the number', open: true, accent: accent),
          ],
        ),
        _g,
        PaneSection(
          title: 'What friends see',
          children: [
            _item('Display name', icon: Lucide.userRound, value: 'Maya Chen', open: true),
            _item('Status', icon: Lucide.messageSquare, value: 'On a walk', open: true),
            _item('Profile photo', icon: Lucide.image, open: true),
          ],
        ),
        _g,
        PaneSection(
          title: 'Share',
          children: [_item('Share profile', icon: Lucide.share2, open: true)],
        ),
      ]);
    case 1:
      return page('Premium username', [
        hero('@maya', 'Your current username is @maya#1023.', LucideMore.badgeCheck),
        _g,
        GlacierInput(defaultValue: 'maya', ariaLabel: 'Username', placeholder: 'Username', leadingIcon: const AppIcon(Lucide.atSign, size: 18)),
        _s,
        PaneSection(
          children: [_item('You have priority', icon: Lucide.circleCheck, hint: 'You have 90 days from launch to register @maya before anyone else.')],
        ),
        _g,
        PaneSection(
          title: 'Registration',
          footer: const Text('You’ll see the network fee before you sign.'),
          children: [
            _item('One-time fee', value: '1 MON'),
            _item('Network', value: 'Monad'),
          ],
        ),
        _g,
        action('Reserve for 10 minutes', Lucide.clock),
        _s,
        note('The hold is free. If it expires, you keep @maya#1023.'),
      ]);
    case 2:
      return page('Review payment', [
        hero('@maya', 'Reserved for you  ·  09:42 left', Lucide.clock),
        _g,
        PaneSection(
          title: 'Pay with',
          children: [
            _item('Uplink wallet', icon: Lucide.lockKeyhole, value: '0x81b4…c2fa', open: true),
            _item('Network', value: 'Monad'),
          ],
        ),
        _g,
        PaneSection(
          title: 'Payment',
          children: [
            _item('Registration', value: '1 MON'),
            _item('Estimated network fee', value: '0.026 MON'),
            _item('Total', value: '1.026 MON'),
          ],
        ),
        _g,
        action('Sign and pay 1.026 MON', Lucide.penLine),
        _s,
        PaneSection(children: [_item('Approve on another device', icon: Lucide.smartphone, open: true)]),
      ]);
    case 3:
      return page('Approve on another device', [
        const SizedBox(height: 12),
        GlacierSegmentedControl(
          fullWidth: true,
          value: 'uplink',
          options: const [
            GlacierSegmentedOption(value: 'uplink', label: Text('Uplink')),
            GlacierSegmentedOption(value: 'wallet', label: Text('External wallet')),
          ],
          onValueChange: (_) {},
        ),
        _g,
        Center(
          child: Text('Register @maya', style: pageText(t, 23, weight: 'semibold')),
        ),
        _s,
        note('Scan with your paired phone to review the payment in Uplink.'),
        _g,
        const Center(child: QrView(data: 'Uplink design preview. No payment or reservation.', size: 226)),
        _g,
        PaneSection(
          children: [
            _item('Registration', value: '1 MON + gas'),
            _item('Time left', icon: Lucide.clock, value: '09:42'),
          ],
        ),
        _s,
        note('Scanning won’t sign the transaction.'),
      ]);
    case 4:
      return page('My usernames', [
        hero('@maya', 'Primary username  ·  Maya Chen', Lucide.userRound),
        _g,
        PaneSection(
          title: 'On this account',
          footer: const Text('People can find your profile with either name.'),
          children: [
            _item('@maya', icon: Lucide.circleCheck, value: 'Primary', open: true, accent: accent),
            _item('@maya.chen', icon: Lucide.atSign, value: 'Alias', open: true),
            _item('Register another name', icon: Lucide.plus, open: true),
          ],
        ),
        _g,
        PaneSection(
          title: 'Manage @maya.chen',
          children: [
            _item('Make primary', icon: Lucide.check, open: true),
            _item('Send as a gift', icon: Lucide.send, hint: 'No Uplink fee. Network gas applies.', open: true),
            _item('Sell directly', icon: Lucide.tag, open: true),
          ],
        ),
      ]);
    default:
      return page('Sell directly', [
        hero('@maya.chen', 'Your primary username stays @maya.', Lucide.tag),
        _g,
        PaneSection(
          title: 'Buyer',
          children: [_item('Jordan', icon: Lucide.userRound, value: '0xba36…e9fa', open: true)],
        ),
        _g,
        GlacierSegmentedControl(
          fullWidth: true,
          value: 'mon',
          options: const [
            GlacierSegmentedOption(value: 'mon', label: Text('MON')),
            GlacierSegmentedOption(value: 'usdc', label: Text('USDC')),
          ],
          onValueChange: (_) {},
        ),
        _s,
        PaneSection(
          children: [
            _item('Sale price', value: '20 MON', open: true),
            _item('Uplink fee (3%)', value: '0.6 MON'),
            _item('You receive', value: '19.4 MON'),
          ],
        ),
        _g,
        action('Review offer', Lucide.arrowRight),
        _s,
        note('You get paid in the same transaction that transfers the name.'),
      ]);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_fonts);
  for (final (index, name) in ['register', 'manage', 'desktop', 'themes'].indexed) {
    testWidgets(name, (tester) async {
      const panel = Size(420, 766);
      const key = ValueKey('board');
      final accents = await _sheets(tester);
      final themes = [
        _dark()..setBubble('ink'),
        AppState()
          ..setTheme('light')
          ..setBubble('purple'),
        _dark()..setBubble('ghost'),
      ];
      await _pump(
        tester,
        accents,
        RepaintBoundary(
          key: key,
          child: ColoredBox(
            color: const Color(0xff28292e),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                for (int i = 0; i < (index == 2 ? 2 : 3); i++)
                  SizedBox.fromSize(
                    size: index == 2 ? const Size(560, 696) : panel,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(23),
                      child: Builder(
                        builder: (context) => MediaQuery(
                          data: MediaQuery.of(context).copyWith(size: index == 2 ? const Size(560, 696) : panel),
                          child: Builder(
                            builder: (context) => index != 3
                                ? _screen(context, index * 3 + i)
                                : GlacierTheme(
                                    sheet: accents.of(themes[i]),
                                    attrs: ghostAttrs(themes[i], 'mobile'),
                                    typography: ghostTypography('noto'),
                                    child: InkOverrides(child: Builder(builder: (c) => _screen(c, 9 + i))),
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        _dark(),
        computer: index == 2,
        size: index == 2 ? const Size(1180, 736) : const Size(1340, 806),
      );
      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
      await tester.runAsync(() async {
        final shot = await boundary.toImage(pixelRatio: 1.2);
        final png = await shot.toByteData(format: ui.ImageByteFormat.png);
        final folder = await Directory('build/username-concepts').create(recursive: true);
        await File('${folder.path}/$name.png').writeAsBytes(png!.buffer.asUint8List());
        shot.dispose();
      });
    });
  }
}
