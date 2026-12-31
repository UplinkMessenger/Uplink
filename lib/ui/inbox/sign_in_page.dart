import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../inbox/sign_in_page.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../common/boned.dart';
import '../common/common.dart';
import '../motion/motion.dart';

/// A service's own sign-in page inside the sign-in window ([SignInWindow.page]): its address above it, the page, and
/// under it what Uplink takes and the way out to a browser. The person signs in on it as they would anywhere;
/// [onSignedIn] is told once the page has the sign-in, and the page is gone by then.
class SignInPageView extends StatefulWidget {
  const SignInPageView({super.key, required this.name, required this.page, required this.needed, this.taken, required this.onSignedIn, this.onGoogleCheckFailed, required this.onOtherWay});
  final String name;
  final SignInPage page;

  /// The cookies that make the sign-in, and those taken with them (null: all of the site's).
  final List<String> needed;
  final Set<String>? taken;
  final ValueChanged<PageSignIn> onSignedIn;
  final VoidCallback onOtherWay;
  final VoidCallback? onGoogleCheckFailed;

  static const viewType = 'ghost/sign_in_page';

  /// The view itself; a test gives its own.
  @visibleForTesting
  static Widget Function(Map<String, Object?> asked, PlatformViewCreatedCallback created)? viewForTest;

  @override
  State<SignInPageView> createState() => _SignInPageViewState();
}

class _SignInPageViewState extends State<SignInPageView> {
  MethodChannel? _channel;
  Timer? _opening;

  /// The page is made once the window has grown to its size, so it is laid out once.
  bool _open = false;
  bool _done = false;
  bool _failed = false;
  bool _checking = false;
  bool get _googleCheck => widget.page == googlePage && widget.onGoogleCheckFailed != null;

  /// Where the page is, whether it is still loading, and whether there is anywhere to go back to.
  String _host = '';
  bool _loading = true;
  bool _back = false;

  /// Each try is a page of its own.
  int _try = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _opening ??= Timer(Pace.time(context, Pace.small), () => setState(() => _open = true));
  }

  @override
  void dispose() {
    _opening?.cancel();
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  void _created(int id) {
    _channel = MethodChannel('${SignInPageView.viewType}/$id')..setMethodCallHandler(_heard);
  }

  Future<void> _heard(MethodCall call) async {
    if (!mounted || _done) return;
    switch (call.method) {
      case 'at':
        final m = call.arguments as Map;
        setState(() {
          _host = '${m['host'] ?? ''}';
          _loading = m['loading'] == true;
          _back = m['back'] == true;
        });
      case 'outside':
        toast(context, '{name} wanted to go on to {place}, which isn\'t opened here.'.tf({'name': widget.name, 'place': '${call.arguments}'}));
      case 'failed':
        setState(() => _failed = true);
      case 'checkingGoogle' when _googleCheck:
        setState(() => _checking = true);
      case 'googleCheckFailed' when _googleCheck:
        _done = true;
        widget.onGoogleCheckFailed!();
      case 'signedIn':
        _done = true;
        widget.onSignedIn(PageSignIn.of(call.arguments as Map));
    }
  }

  void _again() => setState(() {
    _failed = false;
    _checking = false;
    _loading = true;
    _host = '';
    _try++;
  });

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final asked = widget.page.asked(needed: [for (final n in widget.needed) if (n != 'token') n], taken: widget.taken);
    if (_googleCheck) asked['verifyGoogleMessages'] = true;
    final host = _host.isEmpty ? Uri.parse(widget.page.url).host : _host;
    final line = Container(height: t.len('glacier-hairline'), color: t.color('app-rule'));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // The address, always the page's own: what tells the person whose page they type in.
      Padding(
        padding: EdgeInsetsDirectional.fromSTEB(t.space(2), t.space(1), t.space(4), t.space(1)),
        child: Row(children: [
          IconTap(key: const ValueKey('sign-in-page-back'), icon: Lucide.arrowLeft, label: 'Back', size: 16, onPressed: _back && !_checking ? () => unawaited(_channel?.invokeMethod<void>('back')) : null),
          SizedBox(width: t.space(1)),
          AppIcon(Lucide.lock, size: 13, color: t.color('app-ink-3')),
          SizedBox(width: t.space(2)),
          Expanded(
            child: Semantics(
              label: 'The page\'s address'.t,
              child: Text(host, key: const ValueKey('sign-in-page-host'), textDirection: TextDirection.ltr, textAlign: TextAlign.start, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
            ),
          ),
          if (_checking) Text('Verifying…'.t, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')))
          else if (_loading && !_failed) Text('Loading…'.t, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
        ]),
      ),
      line,
      Expanded(
        child: _failed
            ? SingleChildScrollView(
                padding: EdgeInsets.all(t.space(4)),
                child: PaneSection(
                  title: 'The page didn\'t load',
                  description: Text('{name}\'s sign-in page couldn\'t be reached. Check that this computer is online.'.tf({'name': widget.name})),
                  children: [SettingRow(key: const ValueKey('sign-in-page-again'), icon: const AppIcon(Lucide.rotateCcw, size: 18), label: 'Try again', onPress: _again)],
                ),
              )
            : !_open
            ? Boned(label: 'Loading…', child: ColoredBox(color: t.color('app-paper-2'), child: const SizedBox.expand()))
            : Stack(fit: StackFit.expand, children: [
                KeyedSubtree(
                  key: ValueKey(_try),
                  child: SignInPageView.viewForTest?.call(asked, _created) ??
                      AppKitView(viewType: SignInPageView.viewType, creationParams: asked, creationParamsCodec: const StandardMessageCodec(), onPlatformViewCreated: _created),
                ),
                if (_checking)
                  ColoredBox(
                    color: t.color('app-paper'),
                    child: Center(
                      child: Text('Google is verifying this sign-in…'.t, style: pageText(t, t.fontSize('md'), color: t.color('app-ink'))),
                    ),
                  ),
              ]),
      ),
      line,
      Padding(
        padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(2)),
        child: Row(children: [
          Expanded(
            child: Text(
              'This is the real page at {site}. Uplink doesn\'t read what you type: it takes only the {name} sign-in it ends with. Passkeys don\'t work here.'.tf({'site': host, 'name': widget.name}),
              style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'), height: 1.4),
            ),
          ),
          SizedBox(width: t.space(3)),
          GlacierPressable(
            key: const ValueKey('sign-in-page-other-way'),
            onPressed: widget.onOtherWay,
            semanticLabel: 'Use my browser instead'.t,
            builder: (context, state) => Text('Use my browser instead'.t, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-ink')).copyWith(decoration: state.hovered ? TextDecoration.underline : null)),
          ),
        ]),
      ),
    ]);
  }
}
