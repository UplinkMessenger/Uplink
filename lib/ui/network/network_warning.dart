import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../motion/motion.dart';

/// The one warning every network is signed in to under, and shown in its Settings: short, the same for each, in the colour
/// of a warning and not of a failure. "Learn more" opens what is true of this one ([more]), and closes it again.
class NetworkWarning extends StatefulWidget {
  const NetworkWarning({super.key, required this.more});

  /// How Uplink reaches this network, and what it may do about it.
  final String more;

  static const words = 'Logging into this network through third party apps may be against their ToS';

  @override
  State<NetworkWarning> createState() => _NetworkWarningState();
}

class _NetworkWarningState extends State<NetworkWarning> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final words = (_open ? 'Show less' : 'Learn more').t;
    return Container(
      key: const ValueKey('network-warning'),
      padding: EdgeInsets.all(t.space(4)),
      decoration: BoxDecoration(
        color: t.warn.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(t.radius('lg')),
        border: Border.all(color: t.warn.withValues(alpha: .45), width: t.len('glacier-hairline')),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AppIcon(Lucide.triangleAlert, size: 20, color: t.warn),
        SizedBox(width: t.space(3)),
        Expanded(
          child: AnimatedSize(
            duration: Pace.time(context, Pace.small),
            curve: Pace.arrive,
            alignment: AlignmentDirectional.topStart,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(NetworkWarning.words.t, style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color('app-ink'), height: 1.45)),
              if (_open)
                Padding(
                  padding: EdgeInsets.only(top: t.space(2)),
                  child: Text(widget.more.t, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.45)),
                ),
              SizedBox(height: t.space(2)),
              Semantics(
                expanded: _open,
                child: GlacierPressable(
                  key: const ValueKey('network-warning-more'),
                  onPressed: () => setState(() => _open = !_open),
                  semanticLabel: words,
                  builder: (context, state) => Text(
                    words,
                    style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink')).copyWith(decoration: state.hovered || state.focused ? TextDecoration.underline : null),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}
