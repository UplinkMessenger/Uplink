import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../art/loading_logo.dart';
import '../../kit/settings_type.dart';
import '../../appearance/looks.dart';
import '../common/username_spotlight.dart';
import '../orbit/orbit_scene.dart';
import '../shell/window_chrome.dart';

/// Keep the form, including its verification step, in Orbit over the night
/// scene. The app's own theme and accessible type settings remain intact.
class OrbitEntryTheme extends StatelessWidget {
  const OrbitEntryTheme({super.key, required this.builder});
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    final outer = context.tokens;
    if (outer.attrs['theme-preset'] == 'orbit') return builder(context);
    return GlacierTheme(
      sheet: outer.sheet,
      attrs: {
        ...Look.orbit.attrs(platform: outer.attrs['platform'] ?? 'mobile'),
        if (outer.attrs['font'] == 'readable') 'font': 'readable',
      },
      typography: outer.typography,
      child: Builder(builder: builder),
    );
  }
}

/// Shared first-launch, sign-in and verification layout. Only the artwork
/// animates. The whole page can scroll above a keyboard or on a short display.
class SignalEntry extends StatelessWidget {
  const SignalEntry({super.key, required this.title, required this.action, required this.children, this.compact = false, this.primary, this.footer = const []});

  final String title;
  final bool compact;
  final SignalLink? action;
  final List<Widget> children;
  final Widget? primary;
  final List<Widget> footer;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final mac = OrbitScene.compactOf(context);
    // Keep the text column clear and let the primary button extend under the banks.
    final crystalMargin = mac ? 17.0 : 0.0;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final padding = MediaQuery.paddingOf(context);
    return LayoutBuilder(builder: (context, box) {
      final width = box.maxWidth;
      final gutter = width < 380 ? 12.0 : width < 480 ? 18.0 : 32.0;
      final inset = width < 380 ? 12.0 : width < 480 ? 18.0 : 26.0;
      final fieldPadding = EdgeInsets.symmetric(horizontal: inset + crystalMargin);
      final logoSpace = (box.maxHeight * (compact ? .32 : .39) - padding.top - 60 - (mac && compact ? 26 : 0)).clamp(90.0, 330.0);
      final logo = math.min(compact ? 154.0 : 196.0, logoSpace * .88);
      return OrbitFrame(
        action: action,
        child: Padding(
          padding: EdgeInsets.only(bottom: keyboard),
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 24),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: 462 + 2 * crystalMargin),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  WindowDragArea(
                    child: SizedBox(
                      height: keyboard > 0 ? 16 : logoSpace,
                      child: keyboard > 0 ? null : Align(
                        alignment: const Alignment(0, -.55),
                        child: Semantics(
                          image: true,
                          label: 'Uplink',
                          child: LoadingLogo(width: logo, color: const Color(0xffffffff), turning: false),
                        ),
                      ),
                    ),
                  ),
                  Container(
                    padding: EdgeInsets.symmetric(vertical: width < 380 ? 16 : 24),
                    decoration: BoxDecoration(
                      color: t.color('app-paper').withValues(alpha: .94),
                      border: Border.all(color: t.color('app-ink-4').withValues(alpha: .5)),
                      borderRadius: BorderRadius.circular(26),
                      boxShadow: const [BoxShadow(color: Color(0x38030b29), blurRadius: 36, offset: Offset(0, 12))],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: fieldPadding,
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            Semantics(
                              header: true,
                              child: Text(title, style: pageText(t, t.fontSize(mac ? 'xl' : '2xl'), weight: 'bold', height: 1.2, color: t.color('app-ink'))),
                            ),
                            ...children,
                          ]),
                        ),
                        if (primary != null)
                          Padding(
                            padding: mac ? EdgeInsets.fromLTRB(8, compact ? 0 : 24, 8, 0) : fieldPadding,
                            child: primary,
                          ),
                        if (footer.isNotEmpty)
                          Padding(
                            padding: fieldPadding,
                            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: footer),
                          ),
                      ],
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      );
    });
  }
}

enum UsernameEntry { register, signIn }

/// Standalone fields in the entry form, without a settings group around them.
class EntryField extends StatelessWidget {
  const EntryField({
    super.key,
    required this.controller,
    required this.label,
    required this.icon,
    this.onSubmitted,
    this.placeholder,
    this.autofill,
    this.type = GlacierInputType.text,
    this.disabled = false,
    this.next = false,
    this.usernameEntry,
    this.autofocus = false,
    this.capitalization = TextCapitalization.none,
  });

  final TextEditingController controller;
  final String label;
  final LucideIcon icon;
  final ValueChanged<String>? onSubmitted;
  final String? placeholder, autofill;
  final GlacierInputType type;
  final bool disabled, next, autofocus;
  final UsernameEntry? usernameEntry;
  final TextCapitalization capitalization;

  @override
  Widget build(BuildContext context) => usernameEntry != null ? UsernameField(
    controller: controller,
    label: label,
    placeholder: placeholder ?? 'maya.chen',
    showLimit: usernameEntry == UsernameEntry.register,
    autofill: autofill,
    autofocus: autofocus,
    disabled: disabled,
    action: next ? TextInputAction.next : TextInputAction.done,
    onSubmitted: onSubmitted,
  ) : GlacierInput(
    controller: controller,
    placeholder: placeholder ?? label,
    ariaLabel: label,
    leadingIcon: AppIcon(icon, size: 18, color: context.tokens.color('app-ink-2'), wash: false),
    type: type,
    autoComplete: autofill,
    autoCorrect: false,
    spellCheck: false,
    autoCapitalize: capitalization,
    autoFocus: autofocus,
    disabled: disabled,
    size: GlacierFieldSize.lg,
    enterKeyHint: next ? TextInputAction.next : TextInputAction.done,
    onSubmitted: onSubmitted,
  );
}

/// Links in the header use a dark backing to stay legible over the stars.
class SignalLink extends StatelessWidget {
  const SignalLink({super.key, required this.label, required this.onPressed, this.add = false, this.back = false, this.overSky = false});

  final String label;
  final VoidCallback? onPressed;
  final bool add, back, overSky;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return GlacierPressable(
      onPressed: onPressed,
      semanticLabel: label,
      builder: (context, state) {
        final ink = overSky ? const Color(0xffffffff) : t.color(state.disabled ? 'app-ink-3' : 'app-ink');
        final link = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (add || back) ...[
              AppIcon(add ? Lucide.plus : rtl ? Lucide.arrowRight : Lucide.arrowLeft, size: 16, color: ink, wash: false),
              SizedBox(width: t.space(2)),
            ],
            Flexible(
              child: Text(
                label,
                style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink)
                    .copyWith(decoration: state.focused ? TextDecoration.underline : null),
              ),
            ),
          ],
        );
        return ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: overSky
              ? Center(
                  widthFactor: 1,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                    decoration: BoxDecoration(
                      color: t.color(state.focused ? 'app-paper-3' : 'app-paper').withValues(alpha: .86),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: Color(state.focused ? 0xffffffff : 0x66ffffff)),
                    ),
                    child: link,
                  ),
                )
              : link,
        );
      },
    );
  }
}
