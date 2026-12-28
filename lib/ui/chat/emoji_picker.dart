/// The app's own emoji picker: Ghost Keyboard's emoji panel (a tab for each group, recent first, a skin tone, a
/// search by name, keyword or shortcode) as a sheet over the chat, the way the sticker sheet comes up
/// (lib/ui/chat/sticker_picker.dart). It stays up while emoji are picked, each going into the box where the cursor is; a
/// press outside it, or Escape, puts it away. The data is lib/emoji/emoji_data.dart.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import '../look/interaction_motion.dart';

import '../common/boned.dart';
import '../assistant/mcp_image_panel.dart';
import '../common/common.dart' show PopoverBody, showPanel;
import '../../analytics/analytics.dart';
import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../emoji/emoji_data.dart';
import '../../kit/graphite.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';

/// Puts [emoji] into [c] where its cursor is (in place of what is selected), the cursor after it.
void insertEmoji(TextEditingController c, String emoji) {
  final v = c.value;
  final sel = v.selection;
  final start = sel.isValid ? sel.start : v.text.length;
  final end = sel.isValid ? sel.end : v.text.length;
  final text = v.text.replaceRange(start, end, emoji);
  c.value = v.copyWith(text: text, selection: TextSelection.collapsed(offset: start + emoji.length), composing: TextRange.empty);
}

/// Shows the picker; each emoji picked goes to [onPick] (and into the recent ones). Done when it is put away.
Future<void> showEmojiPicker(BuildContext context, {required ValueChanged<String> onPick}) {
  return showPanel<void>(context, (_) => EmojiSheet(onPick: onPick), popover: true, localOnTouch: true);
}

/// The picker for one reaction (GMFB-175: the + after the reactions offered): put away as soon as one is picked, which
/// goes to [onPick].
Future<void> pickReaction(BuildContext context, {required ValueChanged<String> onPick, VoidCallback? onCreate}) async {
  final navigator = Navigator.of(context, rootNavigator: context.tokens.desktopMenus);
  var picked = false;
  var create = false;
  await showPanel<void>(context, (_) => EmojiSheet(
    onCreate: onCreate == null ? null : () {
      if (picked) return;
      picked = true;
      create = true;
      navigator.pop();
    },
    onPick: (emoji) {
      if (picked) return;
      picked = true;
      navigator.pop();
      onPick(emoji);
    },
  ), popover: true, localOnTouch: true);
  if (create && context.mounted) onCreate?.call();
}

/// The picker's sheet: the search, the groups' tabs, the skin tone, and the emoji under their headings.
class EmojiSheet extends StatefulWidget implements UsagePage {
  const EmojiSheet({super.key, required this.onPick, this.data, this.onCreate});
  final VoidCallback? onCreate;
  final ValueChanged<String> onPick;

  /// The list, where it is in hand already (a test); read from the app's assets otherwise.
  final EmojiData? data;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'picker/emoji';

  @override
  State<EmojiSheet> createState() => _EmojiSheetState();
}

class _EmojiSheetState extends State<EmojiSheet> {
  EmojiData? _data;
  final _search = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();
  // A key on each group's heading, by the group's place, for its tab to scroll to.
  final _headings = <int, GlobalKey>{};
  bool _tones = false;

  /// What the last search found, the list it was found in and the words it was for: the sheet is built again as the
  /// cursor moves in the search and as each emoji is picked, with the same words to search for.
  EmojiData? _foundIn;
  String _foundFor = '';
  List<EmojiShown> _found = const [];

  @override
  void initState() {
    super.initState();
    _data = widget.data ?? EmojiData.loaded;
    if (_data == null) {
      EmojiData.load().then((d) {
        if (mounted) setState(() => _data = d);
      });
    }
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// An emoji pressed: counted among the recent ones and handed on. The sheet stays up for the next.
  void _pick(String emoji, EmojiChoices choices) {
    HapticFeedback.selectionClick();
    choices.used(emoji);
    widget.onPick(emoji);
    setState(() {});
  }

  /// A tab pressed: scrolls to that group's heading, where it has been built.
  void _jump(int section) {
    final there = _headings[section]?.currentContext;
    if (there != null) Scrollable.ensureVisible(there, duration: UiMotion.of(context).time(240), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final choices = EmojiChoices(AppState.of(context));
    final screen = MediaQuery.sizeOf(context);
    final data = _data;
    final query = core.chatEmojiSearch(_search.text);
    final tone = choices.tone;
    final recent = choices.recent;
    final cell = t.lenOf('2.75rem');
    final face = pageText(t, t.lenOf('1.6rem'), color: t.color('app-ink'), height: 1.15);

    final highlight = BoxDecoration(color: t.color('app-paper-3'), borderRadius: BorderRadius.circular(t.radius('md')));
    Widget emojiCell(String e, String label) {
      final glyph = Center(child: Text(e, style: face, textScaler: TextScaler.noScaling));
      // Only a cell that has been pressed needs a ticker. Keep the tween
      // mounted through release so the return to full size is animated too.
      var animated = false;
      return GlacierPressable(
        key: ValueKey('emoji-$e'),
        onPressed: () => _pick(e, choices),
        semanticLabel: label,
        builder: (context, state) {
          final child = state.pressed ? DecoratedBox(decoration: highlight, child: glyph) : glyph;
          if (!animated && !state.pressed) return child;
          animated = true;
          return TweenAnimationBuilder<double>(
            tween: Tween(begin: 1, end: state.pressed ? 0.86 : 1),
            duration: const Duration(milliseconds: 100),
            builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
            child: child,
          );
        },
      );
    }

    SliverGrid grid(int count, Widget Function(int) buildCell) => SliverGrid(
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: cell, mainAxisSpacing: 2, crossAxisSpacing: 2),
          // Cells hold only transient press state. Neither they nor their
          // glyphs request keep-alive when scrolled away.
          delegate: SliverChildBuilderDelegate((context, i) => buildCell(i), childCount: count, addAutomaticKeepAlives: false),
        );

    // Apply the tone as cells enter the viewport. The same group index
    // serves every tone, including changes while the sheet stays open.
    SliverGrid entries(List<EmojiShown> items) => grid(items.length, (i) => emojiCell(items[i].toned(tone), items[i].label));

    Widget heading(int section, String words) => SliverToBoxAdapter(
          child: Padding(
            key: _headings.putIfAbsent(section, GlobalKey.new),
            padding: EdgeInsetsDirectional.fromSTEB(t.space(1), t.space(3), t.space(1), t.space(1)),
            child: Text(words.toUpperCase(), style: pageText(t, t.fontSize('xs'), weight: 'bold', color: t.color('app-ink-3'))),
          ),
        );

    final slivers = <Widget>[];
    if (data != null && query.isNotEmpty) {
      if (!identical(data, _foundIn) || query != _foundFor) {
        _found = data.search(query);
        _foundIn = data;
        _foundFor = query;
      }
      final found = _found;
      if (found.isEmpty) {
        slivers.add(SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(t.space(6)),
            child: Text('No emoji for "$query"', textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
          ),
        ));
      } else {
        slivers.add(entries(found));
      }
    } else if (data != null) {
      if (recent.isNotEmpty) {
        slivers
          ..add(heading(-1, 'Recent'))
          ..add(grid(recent.length, (i) => emojiCell(recent[i], recent[i])));
      }
      for (final (group, _, name) in EmojiData.groups) {
        slivers
          ..add(heading(group, name))
          ..add(entries(data.inGroup(group)));
      }
    }

    // Before they are read: the same headings over the same cells, as many as a sheet shows.
    if (data == null) {
      slivers
        ..add(heading(-2, EmojiData.groups.first.$3))
        ..add(grid(120, (_) => Center(child: Text('😀', style: face, textScaler: TextScaler.noScaling))));
    }

    // The tabs: recent (where there are any), then each group by its emoji.
    final tabs = <(int, Widget, String)>[
      if (recent.isNotEmpty && query.isEmpty) (-1, AppIcon(Lucide.clock, size: 18, color: t.color('app-ink-2')), 'Recent'),
      if (query.isEmpty) for (final (group, mark, name) in EmojiData.groups) (group, Text(mark, style: pageText(t, t.lenOf('1.15rem'), color: t.color('app-ink')), textScaler: TextScaler.noScaling), name),
    ];

    const hands = ['✋', '✋🏻', '✋🏼', '✋🏽', '✋🏾', '✋🏿'];
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop()},
      child: Focus(
        autofocus: true,
        child: PopoverBody(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(t.radius('xl')),
            child: ColoredBox(
              key: const ValueKey('emoji-sheet'),
              color: t.color('app-paper-2'),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: t.lenOf('30rem'), maxHeight: (screen.height * 0.55).clamp(300.0, 480.0)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (widget.onCreate case final create?) McpImageEntry(onCreate: create, reaction: true),
                  // The search, and the skin tone: a hand in it, which offers the six.
                  Padding(
                    padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(3), t.space(3), t.space(1)),
                    child: Row(children: [
                      Expanded(
                        child: GlacierInput(
                          key: const ValueKey('emoji-search'),
                          controller: _search,
                          focusNode: _focus,
                          placeholder: 'Search emoji'.t,
                          ariaLabel: 'Search emoji',
                          autoCorrect: false,
                          size: GlacierFieldSize.sm,
                        ),
                      ),
                      SizedBox(width: t.space(2)),
                      GlacierPressable(
                        key: const ValueKey('emoji-tone'),
                        onPressed: () => setState(() => _tones = !_tones),
                        semanticLabel: 'Skin tone',
                        builder: (context, state) => Container(
                          width: t.lenOf('2.25rem'),
                          height: t.lenOf('2.25rem'),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: _tones || state.pressed ? t.color('app-paper-3') : const Color(0x00000000), borderRadius: BorderRadius.circular(t.radius('md'))),
                          child: Text(hands[tone], style: pageText(t, t.lenOf('1.25rem'), color: t.color('app-ink')), textScaler: TextScaler.noScaling),
                        ),
                      ),
                    ]),
                  ),
                  if (_tones)
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: t.space(3)),
                      child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                        for (final (i, h) in hands.indexed)
                          GlacierPressable(
                            key: ValueKey('emoji-tone-$i'),
                            onPressed: () => setState(() {
                              choices.tone = i;
                              _tones = false;
                            }),
                            semanticLabel: i == 0 ? 'No skin tone' : 'Skin tone $i',
                            builder: (context, state) => Container(
                              width: t.lenOf('2.25rem'),
                              height: t.lenOf('2.25rem'),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: i == tone ? t.color('app-paper-3') : const Color(0x00000000),
                                borderRadius: BorderRadius.circular(t.radius('md')),
                                border: i == tone ? Border.all(color: t.color('app-ink-3')) : null,
                              ),
                              child: Text(h, style: pageText(t, t.lenOf('1.2rem'), color: t.color('app-ink')), textScaler: TextScaler.noScaling),
                            ),
                          ),
                      ]),
                    ),
                  if (tabs.isNotEmpty)
                    SizedBox(
                      height: t.lenOf('2.5rem'),
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: EdgeInsets.symmetric(horizontal: t.space(2)),
                        children: [
                          for (final (i, (section, mark, name)) in tabs.indexed)
                            GlacierPressable(
                              key: ValueKey('emoji-tab-$section'),
                              onPressed: () => _jump(section),
                              semanticLabel: name,
                              builder: (context, state) => Container(
                                width: t.lenOf('2.5rem'),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(color: state.pressed ? t.color('app-paper-3') : const Color(0x00000000), borderRadius: BorderRadius.circular(t.radius('md'))),
                                child: MotionCue(delay: i * 20, ms: 150, child: mark),
                              ),
                            ),
                        ],
                      ),
                    ),
                  Container(height: 1, color: t.color('app-rule')),
                  Expanded(
                    child: _bonesWhile(
                      data == null,
                      CustomScrollView(
                            controller: data == null ? null : _scroll,
                            // Keep one row warm beyond the visible grid.
                            scrollCacheExtent: ScrollCacheExtent.pixels(cell),
                            slivers: [for (final s in slivers) SliverPadding(padding: EdgeInsets.symmetric(horizontal: t.space(2)), sliver: s), SliverToBoxAdapter(child: SizedBox(height: t.space(2)))],
                          ),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Widget _bonesWhile(bool waiting, Widget child) => waiting ? Boned(label: 'Loading', child: child) : child;
