/// Incoming messages share one language detector per device across all inbox networks.
/// The plugin is opt-in because Android may download language packs.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';

import '../sms.dart';
import '../ui/common/boned.dart';
import '../art/app_icon.dart';
import '../kit/settings_kit.dart';
import '../ui/common/common.dart' show GhostPage, push;
import 'registry.dart';
import 'shown_store.dart';
import '../l10n/words.dart';

/// The languages the phone's translation has models for (ML Kit's 59, as of translate 17.0.3): each one's tag, its
/// name in English (the app's language) and its name in itself.
final Map<String, (String, String)> translateLanguages = Map.unmodifiable({
  for (final lang in core.translationLanguages()) lang.tag: (lang.english, lang.nativeName),
});

String? languageName(String? tag) => tag == null ? null : translateLanguages[core.translationTag(tag, false)]?.$1;
String? languageTag(String said) => core.translationTag(said, true);

class TranslatePlugin extends UplinkPlugin {
  const TranslatePlugin()
      : super(
          id: 'translate',
          name: 'Translate',
          home: FeatureHome.messages,
          shelf: PluginShelf.messages,
        );

  /// Messages translated by hand, from their menu, while translating by itself is off: by their id, for the session.
  static final Set<String> asked = {};

  /// How long the app waits before asking again while a language's model is coming.
  static const fetchingAgain = Duration(seconds: 4);
  static const wifiAgain = Duration(seconds: 30);

  /// How long before a text the device could not translate just now is asked about again: the phone out of reach, a
  /// computer that has not heard what its phone can do, a translation that failed (a translator let go mid-way).
  static const retryAgain = Duration(seconds: 20);

  @override
  String get description => tagline;

  @override
  LucideIcon get icon => LucideMore.languages;

  // Its card and page on the Plugins page.
  // Its tags in the Marketplace, so a search by tag finds it beside the plugins from other developers.
  @override
  List<String> get labels => const ['language'];

  @override
  String get tagline => 'Translate messages in place on your device.'.t;

  @override
  List<String> get adds => [
        'Tap the language icon to see the original.'.t,
        'Translate and Copy translation in a message\'s menu',
        'Incoming DMs across all networks, including Signal, plus texts and spaces',
      ];

  @override
  List<PluginReach> get reaches => const [
        PluginReach(Lucide.messageSquare, 'Incoming messages', 'Language detection and translation run on this device or your linked Android phone. Your outgoing messages are skipped.'),
        PluginReach(Lucide.download, 'A language model for each language, about 30 MB', 'Downloaded once from Google, on Wi-Fi unless you say otherwise, the first time a text needs it.'),
      ];

  // --- what it shows --------------------------------------------------------------------------------------------------

  /// Whether [text] has words enough to tell its language by: not a code, a link, an address, an emoji or two, or a
  /// couple of short words ("ok lol"), which language identification mistakes for anything. Three words, two words with eight letters in total,
  /// or twelve letters, once links, addresses, handles, :shortcodes:, numbers and codes are taken out; four
  /// characters of a script written without spaces (Chinese, Japanese, Korean, Thai); and letters at least half of
  /// what is left.
  static bool worth(String text) => core.translationWorth(text);

  static String targetOf(PluginPrefs prefs, TextHost host) => core.translationTarget(prefs.get('to'), host.language);

  /// The other languages the person reads, which are never translated.
  static List<String> knownOf(PluginPrefs prefs) => [for (final w in wordsOf(prefs, 'known')) ?languageTag(w)];

  /// The rule: what a message from someone else is shown as.
  static Future<ShownText?> shown(MessageFacts facts, PluginPrefs prefs, TextHost host) async {
    final words = facts.text.trim();
    final byHand = asked.contains(ShownStore.keyOf(facts));
    final decision = core.translationDecision(
      text: words, outgoing: facts.outgoing, hasId: facts.id != null, canTranslate: host.canTranslate,
      auto: prefs.flag('auto'), asked: byHand, held: false, translated: false, flipped: false,
    );
    if (!decision.request) return null;
    final answer = await host.translate(words, to: targetOf(prefs, host), known: knownOf(prefs), fetch: true, wifiOnly: prefs.flag('wifi'));
    return shownOf(words, answer, byHand: byHand, into: targetOf(prefs, host));
  }

  /// What the message and its inline indicator show for what the device answered. [byHand]: the person asked for this one from its
  /// menu, so an answer of "nothing to do" is said rather than left unseen.
  static ShownText? shownOf(String words, DeviceTranslation answer, {bool byHand = false, String into = 'en'}) {
    final view = core.translationView(original: words, state: answer.state, text: answer.text, asked: byHand);
    if (view == null) return null;
    final again = view.again == null ? null : Duration(milliseconds: view.again!);
    final from = languageName(answer.from);
    if (view.note == core.TranslationNote.done) {
      final to = languageName(into);
      return ShownText(text: view.words, original: words, note: from == null ? 'Translated' : 'Translated from $from', flipNote: to == null ? 'Translation' : '$to translation', showShown: 'Swap back');
    }
    if (view.note == core.TranslationNote.retry) return ShownText.later(again!);
    final note = switch (view.note) {
      core.TranslationNote.fetching => 'Getting ${from ?? 'the language'} ready…',
      core.TranslationNote.wifi => '${from ?? 'This language'} will be ready on Wi-Fi',
      core.TranslationNote.same => 'Already in ${languageName(into) ?? 'your language'}',
      core.TranslationNote.unknown => 'Not sure which language this is',
      core.TranslationNote.unsupported => from == null ? "This language can't be translated yet" : "$from can't be translated yet",
      core.TranslationNote.unavailable => "Translation isn't available on this device",
      core.TranslationNote.needsModel => 'Download the translation languages in system settings',
      core.TranslationNote.offline => 'Your phone is out of reach',
      _ => "Couldn't translate this",
    };
    return ShownText(text: view.words, note: note, busy: view.note == core.TranslationNote.fetching, again: again);
  }

  @override
  List<TextRule> get text => const [shown];

  // --- a message's menu ---------------------------------------------------------------------------------------------

  /// The lines for one message's menu: Translate (where it is not done by itself), and once translated, Copy
  /// translation and the way round it is shown. "Show original" is the edit's own line (lib/ui/chat/thread.dart), so
  /// these say "untranslated".
  static List<PluginAction> menu(MessageFacts facts, PluginPrefs prefs) {
    final id = facts.id;
    if (id == null) return const [];
    final store = ShownStore.instance;
    final held = store.held(id);
    final choice = core.translationDecision(
      text: facts.text, outgoing: facts.outgoing, hasId: true, canTranslate: PluginRegistry.textHost.canTranslate,
      auto: prefs.flag('auto'), asked: asked.contains(id), held: held != null,
      translated: held != null && held.original != null && !held.busy, flipped: store.flipped(id),
    ).menu;
    if (choice == core.TranslationMenu.none) return const [];
    if (choice != core.TranslationMenu.ask && held != null) {
      return [
        PluginAction(label: 'Copy translation', icon: Lucide.copy, run: (host) => host.copy(held.text, say: 'Copied')),
        PluginAction(label: choice == core.TranslationMenu.showTranslation ? 'Show translated' : 'Show untranslated', icon: LucideMore.languages, run: (_) => store.flip(id)),
      ];
    }
    return [
      PluginAction(label: 'Translate', icon: LucideMore.languages, run: (_) {
        asked.add(id);
        store.again(id);
      }),
    ];
  }

  @override
  List<SlotFill> get slots => [
        Slots.messageMenu.fill((place, prefs) => menu(place.facts, prefs)),
        Slots.settings.fill((context, place, prefs) => _settingsRows(prefs)),
      ];

  // --- its settings -------------------------------------------------------------------------------------------------

  @override
  PluginSettingsPage? get settingsPage => PluginSettingsPage(
        hue: 'purple',
        intro: 'Automatically detect the language of incoming messages across all networks.',
        summary: (prefs) => 'Into ${languageName(targetOf(prefs, PluginRegistry.textHost)) ?? 'English'} · ${prefs.flag('auto') ? 'as they come' : 'from the menu'}',
      );

  @override
  List<PluginSetting> get settings => const [
        PluginSetting.toggle(
          key: 'auto',
          label: 'Translate texts as they come',
          hint: 'When this is off, you choose Translate from a text\'s menu.',
          icon: LucideMore.languages,
        ),
        PluginSetting.toggle(
          key: 'wifi',
          label: 'Get languages on Wi-Fi only',
          hint: 'Android downloads each language once, about 30 MB, when first needed.',
          icon: Lucide.wifi,
        ),
        PluginSetting.note(
          label: 'On-device translation',
          hint: 'All incoming DMs, including Signal and other integrations, use this device or your linked Android phone. Android downloads languages under Google’s terms for on-device translation. On macOS 26 and iOS 26 or later, install translation languages in system settings.',
          icon: Lucide.lock,
        ),
        PluginSetting.heading(label: 'Languages', hint: 'Texts are translated into your language. Ones in a language you also read are left as they are.'),
      ];
}

List<Widget> _settingsRows(PluginPrefs prefs) => [
      _YourLanguage(prefs: prefs),
      _AlsoRead(prefs: prefs),
      if (Sms.texts)
        _OnThePhone(prefs: prefs)
      else if (!PluginRegistry.textHost.canTranslate)
        const SettingRow(
          icon: AppIcon(Lucide.info, size: 18),
          label: 'Translation unavailable',
          hint: Tr('Pair an Android phone to translate here.'),
        ),
    ];

/// The language texts are translated into: this device's own unless one is chosen here.
class _YourLanguage extends StatelessWidget implements PaneRow {
  const _YourLanguage({required this.prefs});
  final PluginPrefs prefs;

  @override
  Widget build(BuildContext context) {
    final host = PluginRegistry.textHost;
    final to = TranslatePlugin.targetOf(prefs, host);
    final own = core.translationTarget(null, host.language);
    // "Device language" is kept as an empty choice: that is not one chosen here.
    final chosenHere = (prefs.get('to') ?? '').isNotEmpty;
    return SettingRow(
      icon: const AppIcon(Lucide.globe, size: 18),
      label: 'Your language',
      hint: Text(chosenHere ? 'Chosen here' : 'This device\'s own'),
      value: Text(languageName(to) ?? 'English'),
      onPress: () => push(context, (_) => _LanguagePage(
            title: 'Your language',
            chosen: {to},
            firstRow: ('Device language (${languageName(own)})', !chosenHere),
            onFirst: () => prefs.set('to', ''),
            onPick: (tag, _) => prefs.set('to', tag),
          )),
    );
  }
}

/// The other languages the person reads, kept a line each under `known`: texts in them are left as they came.
class _AlsoRead extends StatelessWidget implements PaneRow {
  const _AlsoRead({required this.prefs});
  final PluginPrefs prefs;

  @override
  Widget build(BuildContext context) {
    final known = TranslatePlugin.knownOf(prefs);
    return SettingRow(
      icon: const AppIcon(Lucide.bookOpen, size: 18),
      label: 'Languages you also read',
      hint: const Tr('Never translated.'),
      value: Text(known.isEmpty ? 'None' : known.map((k) => languageName(k) ?? k).join(', '), maxLines: 1, overflow: TextOverflow.ellipsis),
      onPress: () => push(context, (_) => _LanguagePage(
            title: 'Languages you also read',
            chosen: known.toSet(),
            many: true,
            onPick: (tag, on) {
              final next = {...TranslatePlugin.knownOf(prefs)};
              on ? next.add(tag) : next.remove(tag);
              prefs.set('known', next.join('\n'));
            },
          )),
    );
  }
}

/// The languages whose models are on the phone, each with Delete to give its 30 MB back.
class _OnThePhone extends StatefulWidget implements PaneRow {
  const _OnThePhone({required this.prefs});
  final PluginPrefs prefs;

  @override
  State<_OnThePhone> createState() => _OnThePhoneState();
}

class _OnThePhoneState extends State<_OnThePhone> {
  late Future<List<DeviceLanguage>> _languages = PluginRegistry.textHost.languages();

  void _reload() {
    final languages = PluginRegistry.textHost.languages();
    setState(() {
      _languages = languages;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final host = PluginRegistry.textHost;
    final to = TranslatePlugin.targetOf(widget.prefs, host);
    return FutureBuilder<List<DeviceLanguage>>(
      future: _languages,
      builder: (context, snap) {
        final here = [for (final l in snap.data ?? const <DeviceLanguage>[]) if (l.downloaded || l.fetching) l];
        if (snap.connectionState != ConnectionState.done && !snap.hasData) {
          return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: BonedRow.many(2, icon: const AppIcon(Lucide.download, size: 18), label: 8, hint: 26, said: 'Looking…'));
        }
        if (here.isEmpty) {
          return const SettingRow(
            icon: AppIcon(Lucide.download, size: 18),
            label: 'Languages on this phone',
            hint: Text('None yet. A language is fetched the first time a text needs it.'),
          );
        }
        final rule = BorderSide(color: t.color('app-rule'), width: t.len('glacier-hairline'));
        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < here.length; i++)
            DecoratedBox(
              // The card's own hairline between rows, as it draws between two of its rows (PaneSection).
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(border: i == 0 ? null : Border(top: rule)),
              child: SettingRow(
                icon: const AppIcon(Lucide.download, size: 18),
                label: languageName(here[i].tag) ?? here[i].tag,
                hint: Text(here[i].fetching && !here[i].downloaded ? 'Getting it ready…' : 'On this phone · about 30 MB'),
                // English (every translation goes through it) and your own are what the next text needs: they stay.
                control: here[i].tag == 'en' || here[i].tag == to || !here[i].downloaded
                    ? null
                    : RowAction(
                        onPress: () async {
                          await host.model(here[i].tag, delete: true);
                          if (mounted) _reload();
                        },
                        child: const Tr('Delete'),
                      ),
              ),
            ),
        ]);
      },
    );
  }
}

/// A searchable list of the languages there are models for: one picked ([many] false) or several.
class _LanguagePage extends StatefulWidget {
  const _LanguagePage({required this.title, required this.chosen, required this.onPick, this.many = false, this.firstRow, this.onFirst});
  final String title;
  final Set<String> chosen;
  final bool many;
  final void Function(String tag, bool on) onPick;

  /// A row before the languages, with whether it is the one chosen: the device's own language.
  final (String, bool)? firstRow;
  final VoidCallback? onFirst;

  @override
  State<_LanguagePage> createState() => _LanguagePageState();
}

class _LanguagePageState extends State<_LanguagePage> {
  String _query = '';
  late final Set<String> _chosen = {...widget.chosen};
  late bool _first = widget.firstRow?.$2 ?? false;

  /// With many, a tap ticks or unticks and the page stays; with one, it is chosen and the page closes.
  void _pick(String tag) {
    if (widget.many) {
      final on = !_chosen.contains(tag);
      setState(() => on ? _chosen.add(tag) : _chosen.remove(tag));
      widget.onPick(tag, on);
      return;
    }
    widget.onPick(tag, true);
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final q = _query.trim().toLowerCase();
    final list = [
      for (final e in translateLanguages.entries)
        if (q.isEmpty || e.key == q || e.value.$1.toLowerCase().contains(q) || e.value.$2.toLowerCase().contains(q)) e,
    ]..sort((a, b) => a.value.$1.compareTo(b.value.$1));
    return GhostPage(
      title: widget.title,
      body: ListView(
        padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(8) + MediaQuery.paddingOf(context).bottom),
        children: [
          GlacierSearchField(placeholder: 'Search languages'.t, onValueChange: (v) => setState(() => _query = v)),
          SizedBox(height: t.space(3)),
          if (widget.firstRow != null && q.isEmpty) ...[
            PaneSection(children: [
              SettingRow(
                label: widget.firstRow!.$1,
                control: Pick(
                  checked: _first,
                  label: widget.firstRow!.$1,
                  onPress: () {
                    setState(() => _first = true);
                    widget.onFirst?.call();
                    Navigator.of(context).maybePop();
                  },
                ),
              ),
            ]),
            SizedBox(height: t.space(3)),
          ],
          if (list.isEmpty)
            Padding(
              padding: EdgeInsets.all(t.space(6)),
              child: Text('No language matches "$_query".', textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
            )
          else
            PaneSection(children: [
              for (final e in list)
                SettingRow(
                  label: e.value.$1,
                  hint: e.value.$2 == e.value.$1 ? null : Text(e.value.$2),
                  control: Pick(checked: (!_first || widget.many) && _chosen.contains(e.key), label: e.value.$1, onPress: () => _pick(e.key)),
                ),
            ]),
        ],
      ),
    );
  }
}
