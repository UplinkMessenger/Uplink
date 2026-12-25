import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../site.dart';
import '../../sms.dart';
import '../dialup/dialup.dart';
import 'buttons.dart';

/// Opens a page from the right, as Ghost Keyboard's settings pages do. Under Dial-Up it simply appears, as the era's
/// windows did.
Future<T?> push<T>(BuildContext context, WidgetBuilder builder) => pushOn<T>(Navigator.of(context), context, builder);

/// [push], on [navigator]: for what is drawn over the app's pages and so has no navigator above it (the recording's
/// pill, lib/ui/calls/recording_float.dart). [context] is only asked for the look.
Future<T?> pushOn<T>(NavigatorState navigator, BuildContext context, WidgetBuilder builder) {
  final still = isBevelChrome(context.tokens);
  return navigator.push<T>(
      PageRouteBuilder<T>(
        transitionDuration: still ? Duration.zero : const Duration(milliseconds: 260),
        reverseTransitionDuration: still ? Duration.zero : const Duration(milliseconds: 220),
        pageBuilder: (context, _, _) => builder(context),
        transitionsBuilder: (context, animation, _, child) => _PageSlide(animation: animation, child: child),
      ),
    );
}

/// A route has one animation for its lifetime. Own the directional
/// curve here so rebuilding a transition never adds a status listener.
class _PageSlide extends StatefulWidget {
  const _PageSlide({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  State<_PageSlide> createState() => _PageSlideState();
}

class _PageSlideState extends State<_PageSlide> {
  late final _curve = CurvedAnimation(parent: widget.animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
  late final _slide = Tween(begin: const Offset(1, 0), end: Offset.zero).animate(_curve);

  @override
  void dispose() {
    _curve.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SlideTransition(position: _slide, child: widget.child);
}

/// An error as words a person reads: without Dart's "Bad state: " and the like at its start.
String plainError(Object e) => '$e'.replaceFirst(RegExp(r'^(Bad state|StateError|Unsupported operation|Exception): '), '');

/// Says [message] in a toast, on the toasts nearest above [context].
void toast(BuildContext context, String message, {GlacierToastTone tone = GlacierToastTone.neutral, GlacierToastAction? action}) {
  GlacierToast.of(context).toast(message: Text(message), tone: tone, action: action);
}

/// Open the documentation in the browser. An empty [page] opens the index.
void openDocs([String page = '']) => Sms.instance.openLink('$siteUrl/docs/${page.isEmpty ? '' : '$page/'}');

/// The "?" in a screen's header that opens its page in the docs ([openDocs]).
Widget docsButton(String page, {String label = 'Help with this'}) => IconTap(icon: Lucide.info, label: label, onPressed: () => openDocs(page));
