import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../appearance/backgrounds.dart' show lookCorner;
import '../../github/github.dart';
import '../../github/link.dart';
import '../../kit/settings_type.dart';
import '../../chat/links.dart';
import '../../me/me.dart' show networkOf;
import '../../plugins/github.dart';
import '../../plugins/registry.dart';
import '../common/common.dart';
import 'github_settings.dart';
import '../people/me.dart' show NetworkMark;

/// Observe the edit, never read the clipboard. This covers a keyboard paste,
/// an editing menu and a phone keyboard inserting a link in a single edit.
class GitHubSuggestion extends StatefulWidget {
  const GitHubSuggestion({super.key, required this.controller, required this.focus});
  final TextEditingController controller;
  final FocusNode focus;
  static const dismissed = 'github_suggestion_dismissed';

  @override
  State<GitHubSuggestion> createState() => _GitHubSuggestionState();
}

class _GitHubSuggestionState extends State<GitHubSuggestion> {
  late TextEditingValue _before;
  bool _show = false;

  @override
  void initState() {
    super.initState();
    _before = widget.controller.value;
    widget.controller.addListener(_changed);
  }

  @override
  void didUpdateWidget(GitHubSuggestion old) {
    super.didUpdateWidget(old);
    if (widget.controller == old.controller) return;
    old.controller.removeListener(_changed);
    _show = false;
    _before = widget.controller.value;
    widget.controller.addListener(_changed);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final previous = _before;
    final now = _before = widget.controller.value;
    if (now.text == previous.text) return;
    if (!_show) {
      final part = core.workGithubInsertion(focus: widget.focus.hasFocus, collapsed: now.selection.isCollapsed,
          start: previous.selection.start, end: now.selection.start, length: now.text.length);
      if (part == null || !MessageLink.find(now.text.substring(part.start, part.end)).any((l) => GitHubLink.parse(l.address) != null)) return;
    }
    final show = MessageLink.find(now.text).any((l) => GitHubLink.parse(l.address) != null);
    if (_show != show) setState(() => _show = show);
  }

  @override
  Widget build(BuildContext context) {
    if (!_show) return const SizedBox.shrink();
    final app = AppState.maybeOf(context);
    final registry = PluginRegistry.instance;
    final plugin = registry.plugins.whereType<GitHubPlugin>().firstOrNull;
    if (app == null || plugin == null) return const SizedBox.shrink();
    final store = AppStore(app);
    // Respect a previous explicit removal, including one synced from another device.
    if (!core.workGithubOffer(app.flag(GitHubSuggestion.dismissed, fallback: false), store.read(PluginRegistry.switchKey(plugin)) != null)) return const SizedBox.shrink();
    final t = context.tokens;

    void install() {
      registry.setOn(plugin, store, true);
      final session = registry.prefsOf(plugin, store);
      final github = GitHub.forUser(app.choice('acct_address', ''));
      toast(
        context,
        'GitHub previews added',
        action: GlacierToastAction(
          label: 'Sign in',
          onPress: () {
            if (context.mounted && session.deviceActive) {
              push<void>(context, (_) => GitHubAccountsPage(github: github, active: () => session.deviceActive));
            }
          },
        ),
      );
    }

    return Container(
      key: const ValueKey('github-suggestion'),
      margin: EdgeInsets.all(t.space(1)),
      padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(1), t.space(1), t.space(1)),
      decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(lookCorner(t, '0.75rem'))),
      child: Row(
        children: [
          NetworkMark(networkOf('github')),
          SizedBox(width: t.space(2)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'GitHub plugin',
                  style: pageText(t, t.fontSize('sm'), color: t.color('app-ink'), weight: 'semibold'),
                ),
                Text(
                  'Get repo previews directly from GitHub.',
                  style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-2'), height: 1.35),
                ),
              ],
            ),
          ),
          GlacierPressable(
            key: const ValueKey('github-install'),
            onPressed: install,
            semanticLabel: 'Install GitHub plugin',
            builder: (context, state) => Padding(
              padding: EdgeInsets.symmetric(vertical: t.space(1), horizontal: t.space(1)),
              child: Container(
                padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
                decoration: BoxDecoration(
                  color: t.color(state.pressed ? 'app-ink-2' : 'app-ink'),
                  borderRadius: BorderRadius.circular(lookCorner(t, '1rem')),
                ),
                child: Text(
                  'Install',
                  style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-paper')),
                ),
              ),
            ),
          ),
          IconTap(
            key: const ValueKey('github-dismiss'),
            icon: Lucide.x,
            label: 'Don’t suggest GitHub again',
            onPressed: () => app.setFlag(GitHubSuggestion.dismissed, true),
            size: 16,
            box: 36,
          ),
        ],
      ),
    );
  }
}
