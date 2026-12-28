/// Inline message translations across conversations and the Translate preview.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../app_state.dart';
import '../../appearance/backgrounds.dart' show lookCorner, theirBubble, theirRim;
import '../../kit/settings_type.dart';
import '../../plugins/plugin.dart';
import '../../plugins/registry.dart';
import '../../plugins/shown_store.dart';
import '../../plugins/translate.dart' show TranslatePlugin;
import '../common/boned.dart';
import '../common/common.dart' show MenuTarget, copyChoice, showChoices, MessageMenuScope, Choice, GhostSpinner, toast;
import '../dialup/bevel.dart' show DialupColors, isBevelChrome;
import '../motion/motion.dart';
import '../shell/nav_bar.dart' show HoverTip;
import '../../l10n/words.dart';

/// One visible wording, with the other available on demand.
@immutable
class ShownView {
  const ShownView(this.id, this.shown, {this.flipped = false});
  final String id;
  final ShownText shown;

  /// The person swapped it: the original is now visible.
  final bool flipped;

  /// There are two wordings to swap, and the plugin has finished its own.
  core.WorkTranslation get _view => core.workTranslation(text: shown.text, original: shown.original,
      busy: shown.busy, flipped: flipped, note: shown.note, flipNote: shown.flipNote, showShown: shown.showShown, showOriginal: shown.showOriginal);
  bool get canFlip => _view.canFlip;
  bool get swapped => _view.swapped;
  String get bubble => _view.bubble;
  String? get heading => _view.heading;
  String get word => _view.word;

  void flip() => ShownStore.instance.flip(id);

  /// Whether [o] would draw the same, so nothing need be built again.
  bool same(ShownView? o) => o != null && o.id == id && o.flipped == flipped && shown.same(o.shown);
}

/// Asks the plugins what [facts]' words are shown as and builds with the answer: null where they are shown as they
/// are (or [facts] is null: the person's own, one being sent, a notice). Drawn again when the answer lands, and when
/// the person swaps it.
class ShownWords extends StatefulWidget {
  const ShownWords({super.key, required this.facts, required this.builder});
  final MessageFacts? facts;
  final Widget Function(BuildContext context, ShownView? view) builder;

  @override
  State<ShownWords> createState() => _ShownWordsState();
}

class _ShownWordsState extends State<ShownWords> {
  ShownView? _last;

  @override
  void initState() {
    super.initState();
    ShownStore.instance.addListener(_changed);
  }

  @override
  void dispose() {
    ShownStore.instance.removeListener(_changed);
    super.dispose();
  }

  /// Drawn again only where this message's own answer changed, or is due to be asked again: a list of bubbles is not
  /// all drawn again for each one that lands.
  void _changed() {
    final facts = widget.facts;
    if (facts == null || !mounted) return;
    final store = ShownStore.instance;
    final id = ShownStore.keyOf(facts);
    final held = store.held(id);
    final now = held == null ? null : ShownView(id, held, flipped: store.flipped(id));
    if (store.due(id) || (now == null ? _last != null : !now.same(_last))) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final facts = widget.facts;
    // A message still being read is stand-in words in bones: nobody is asked to translate those.
    if (facts == null || Boned.within(context)) {
      _last = null;
      return widget.builder(context, null);
    }
    final store = ShownStore.instance;
    final shown = store.of(facts, AppStore(AppState.of(context)));
    if (shown == null) {
      _last = null;
    } else {
      final id = ShownStore.keyOf(facts);
      _last = ShownView(id, shown, flipped: store.flipped(id));
    }
    return widget.builder(context, _last);
  }
}

void _translationMenu(BuildContext context, ShownView view) {
  showChoices(context, choices: [
    if (!view.shown.busy) copyChoice('Copy translation', view.shown.text),
    if (view.shown.original case final original?) copyChoice('Copy original', original),
    if (view.canFlip) Choice(view.word, Lucide.rotateCcw, view.flip),
    ?MessageMenuScope.more(context),
  ]);
}

/// [child], the words of a message, with light once over them when they change under your eyes: a translation of them has
/// come, they were swapped for the original, or their writer changed them ([also]).
Widget wordsLanding(ShownView? shown, {Object? also, required Color ink, required Widget child}) {
  final now = shown == null || shown.shown.busy ? null : shown.bubble;
  return LightPass(value: now == null ? also : (also, now), radius: 6, color: ink, strength: .2, child: child);
}

/// An inline suffix, not part of the text used for links, mentions or copying.
InlineSpan translationMark(ShownView view, Color ink) => WidgetSpan(
  alignment: PlaceholderAlignment.middle,
  child: TranslationMark(view: view, ink: ink),
);

class TranslationMark extends StatelessWidget {
  const TranslationMark({super.key, required this.view, required this.ink});
  final ShownView view;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final quiet = ink.withValues(alpha: 0.68);
    // Keep actionable failures and download progress readable without a card.
    if (!view.canFlip) {
      return Padding(
        padding: EdgeInsetsDirectional.only(start: t.space(1)),
        child: Text.rich(TextSpan(children: [
          if (view.shown.busy) const WidgetSpan(alignment: PlaceholderAlignment.middle, child: GhostSpinner(size: 12)),
          if (view.heading case final note?) TextSpan(text: ' $note'),
        ]), style: pageText(t, t.fontSize('xs'), color: quiet, height: 1.3)),
      );
    }
    final label = [?view.heading, view.word.t].join(' · ');
    return HoverTip(
      message: label,
      child: MenuTarget(
        open: () => _translationMenu(context, view),
        child: GlacierPressable(
          semanticLabel: label,
          onPressed: view.flip,
          onLongPress: () => _translationMenu(context, view),
          builder: (context, state) => SizedBox.square(
            dimension: 24,
            child: Center(child: AppIcon(view.swapped ? Lucide.rotateCcw : LucideMore.languages,
              size: 14, strokeWidth: 2, wash: false, color: state.pressed ? ink : quiet)),
          ),
        ),
      ),
    );
  }
}

/// The same inline treatment as the chat, with no live message behind it.
class TranslatePreview extends StatelessWidget {
  const TranslatePreview({super.key});

  static const _view = ShownView('preview', ShownText(text: 'Are you still coming to dinner on Saturday?', original: '¿Sigues viniendo a la cena del sábado?', note: 'Translated from Spanish', flipNote: 'English translation', showShown: 'Swap back'));

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (isBevelChrome(t)) {
      final c = DialupColors.of(t);
      return IgnorePointer(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text.rich(
            TextSpan(children: [
              TextSpan(text: 'Lucía: ', style: TextStyle(color: c.nameTheirs, fontWeight: FontWeight.w700)),
              TextSpan(text: _view.bubble),
              translationMark(_view, c.onChrome),
            ]),
            style: pageText(t, 15, color: c.onChrome, height: 1.35),
          ),
        ]),
      );
    }
    return LayoutBuilder(builder: (context, box) {
      final maxWidth = box.maxWidth * 0.86;
      final round = Radius.circular(lookCorner(t, '1.125rem', most: 1));
      return IgnorePointer(
        child: Container(
          constraints: BoxConstraints(maxWidth: maxWidth),
          padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
          decoration: BoxDecoration(color: theirBubble(t, onBackground: false), border: theirRim(t), borderRadius: BorderRadius.all(round)),
          child: Text.rich(TextSpan(children: [TextSpan(text: _view.bubble), translationMark(_view, t.color('app-ink'))]), style: pageText(t, t.fontSize('md'), color: t.color('app-ink'), height: 1.3)),
        ),
      );
    });
  }
}

/// The Translate plugin's lines for a message's menu, for the conversations that build their menus themselves
/// (Telegram and Signal, a space's chat): Translate, Copy translation, and the way round it is shown. None while the
/// plugin is off. A text's own conversation has them through its plugins' menu slot (lib/plugins/conversation.dart).
List<Choice> translateChoices(BuildContext context, MessageFacts? facts) {
  if (facts == null) return const [];
  final registry = PluginRegistry.instance;
  final plugin = registry.plugins.whereType<TranslatePlugin>().firstOrNull;
  if (plugin == null) return const [];
  final store = AppStore(AppState.of(context));
  if (!registry.isOn(plugin, store)) return const [];
  final host = _MenuHost(context, registry.prefsOf(plugin, store));
  return [
    for (final b in registry.actionsOf(Slots.messageMenu, MessagePlace(facts, TagSet.none), store, plugin))
      Choice(b.action.label, b.action.icon, () => b.action.run(host), danger: b.action.danger),
  ];
}

/// What a menu line of the Translate plugin may do away from a text's conversation: say something, and copy.
class _MenuHost implements PluginHost {
  _MenuHost(this.context, this.prefs);
  final BuildContext context;
  @override
  final PluginPrefs prefs;

  @override
  void say(String words) {
    if (context.mounted) toast(context, words);
  }

  @override
  void copy(String text, {String? say}) {
    Clipboard.setData(ClipboardData(text: text));
    if (say != null) this.say(say);
  }

  // The rest need a conversation's page under them: nothing here.
  @override
  void open(int thread) {}
  @override
  Future<void> markRead(int thread) async {}
  @override
  void move(int thread, String? section) {}
  @override
  void write(String text) {}
  @override
  void present(WidgetBuilder page) {}
  @override
  Future<void> deleteThread(int thread) async {}
  @override
  Future<void> reload() async {}
}
