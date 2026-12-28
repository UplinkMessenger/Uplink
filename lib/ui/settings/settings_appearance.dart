/// Appearance, looks, chat background, emoji, and effects settings sections.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../app_state.dart';
import '../../appearance/appearance.dart';
import '../../art/app_icon.dart';
import '../../chat/effects.dart';
import '../../emoji/emoji.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../me/me.dart' show Me;
import '../../packs/resource_pack.dart';
import '../../store_build.dart';
import '../shell/shell.dart' show AppShell;
import '../shop/shop_page.dart' show ShopPage;
import '../look/background_picker.dart';
import '../common/common.dart';
import '../look/custom_css_editor.dart';
import '../look/custom_theme_editor.dart';
import '../calls/hangout_screen.dart' show ChatFace;
import '../look/look_picker.dart';
import '../people/profile_card.dart' show ProfileFace;
import '../look/resource_packs_ui.dart';
import 'settings_model.dart';
import '../common/text_scale.dart';
import '../look/theme_picker.dart';

Widget _icon(LucideIcon icon) => AppIcon(icon, size: 18);

/// Feature-owned appearance sections composed by the settings catalog.
List<SettingsSection> appearanceSettings({required OpenSettingsSection openSection}) => [
  SettingsSection(
    id: 'manage-looks',
    label: 'Manage looks',
    icon: _icon(Lucide.palette),
    hue: 'graphite',
    group: 'preferences',
    page: _manageLooks,
  ),
  SettingsSection(
    id: 'appearance',
    label: 'Appearance',
    icon: _icon(Lucide.sunMoon),
    hue: 'indigo',
    group: 'look',
    summary: (m) {
      final look = m.app.look;
      final own = CustomTheme.used(m.app);
      if (own != null) return [own.name, if (m.app.font == 'readable') 'Readable font', if (m.app.textPercent != 100) '${m.app.textPercent}% text'].join(' · ');
      // The look, then the pack it is drawn with: one of its own (Uplink's Mist), or a resource pack's name.
      final used = ResourcePacks.instance.usedBy(m.app)?.entry;
      final pictures = used == null ? null : ResourcePacks.nameOf(used);
      return [
        if (look.family != Look.ghost) look.family.label,
        if (look.isPack) look.label,
        ?pictures,
        if (look.forced == null) switch (m.app.theme) { 'light' => 'Light', 'dark' => 'Dark', _ => 'System theme' },
        '${m.app.bubble == 'theme' ? (look == Look.ghost ? 'White' : look.label) : bubbleColor(m.app.bubble).name} bubbles',
        if (m.app.font == 'readable') 'Readable font',
        if (m.app.textPercent != 100) '${m.app.textPercent}% text',
      ].join(' · ');
    },
    page: (context, m) => _appearance(context, m, openSection),
  ),
  SettingsSection(
    id: 'background',
    label: 'Chat background',
    icon: _icon(Lucide.image),
    hue: 'purple',
    group: 'look',
    summary: (m) => ChatBackground.everyChat(m.app).label,
    page: (context, m) => const [],
    screen: (context, m) => const BackgroundPicker(),
  ),
  SettingsSection(
    id: 'emoji-effects',
    label: 'Emoji & effects',
    icon: _icon(Lucide.sparkles),
    hue: 'graphite',
    group: 'look',
    page: (context, m) => [..._emoji(context, m), ..._effects(context, m)],
  ),
  SettingsSection(
    id: 'emoji',
    label: 'Emoji',
    icon: _icon(LucideMore.smile),
    hue: 'amber',
    group: 'look',
    summary: (m) => emojiSetInUse(m.app.emoji).name,
    page: _emoji,
  ),
  SettingsSection(
    id: 'effects',
    label: 'Effects',
    icon: _icon(Lucide.sparkles),
    hue: 'magenta',
    group: 'look',
    summary: (m) => m.app.effects ? 'On · ${ScreenEffect.values.length} effects' : 'Off',
    page: _effects,
  ),
];

/// A short transcript in the desktop layout. Custom backgrounds and looks use
/// the full conversation preview so their wallpaper and bubbles stay visible.
class _ConversationSample extends StatelessWidget {
  const _ConversationSample();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final app = AppState.of(context);
    final (mine, onMine) = myBubble(t, app);
    Widget line(String name, String time, String message, {bool outgoing = false}) {
      final tint = outgoing && app.bubble != 'white';
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ProfileFace(name: name, picture: outgoing ? Me.instance.pictureSharp : null, size: 32),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 7, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(name, style: pageText(t, 13, weight: 'semibold')),
            Text(time, style: pageText(t, 11.5, color: t.color('app-ink-3'))),
            if (outgoing) AppIcon(Lucide.checkCheck, size: 14, color: t.color('app-ink-3'), wash: false),
          ]),
          const SizedBox(height: 2),
          Container(
            decoration: tint ? BoxDecoration(color: mine, borderRadius: BorderRadius.circular(8)) : null,
            padding: tint ? const EdgeInsets.symmetric(horizontal: 8, vertical: 3) : null,
            child: Text(message, style: pageText(t, 14, color: tint ? onMine : t.color('app-ink-2'))),
          ),
        ])),
      ]);
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: t.color('app-rule')),
        color: t.isDark ? const Color(0xff101010) : t.color('app-paper-2'),
      ),
      child: Column(children: [
        line('Maya', '6:48', 'The desktop version is ready.'.t),
        const SizedBox(height: 10),
        line('You'.t, '6:49', 'Great, I’ll share it in the launch room.'.t, outgoing: true),
      ]),
    );
  }
}

List<Widget> _appearance(BuildContext context, SettingsModel m, OpenSettingsSection openSection) {
  final app = m.app;
  final t = context.tokens;
  final compact = settingsDesktop(t);
  final size = compact ? GlacierSegmentedSize.sm : GlacierSegmentedSize.md;
  final background = ChatBackground.everyChat(app);
  final palette = PhonePalette.current != null;
  final look = app.look;
  // A look of one's own in use (GMFB-41, lib/appearance/custom_theme.dart): it has one brightness, as some of the app's do.
  final own = CustomTheme.used(app);
  return [
    ThemePicker(app: app),
    PaneSection(title: 'Display', children: [
      if (own != null)
        SettingRow(
          label: 'Mode',
          hint: Text('${own.name} is always ${own.dark ? 'dark' : 'light'}, whatever the phone is set to.'),
        )
      else if (look.forced == null || app.choice(Look.pref, '').isEmpty)
        SettingRow(
          label: 'Mode',
          layout: SettingRowLayout.adaptive,
          control: GlacierSegmentedControl(
            size: size,
            fullWidth: true,
            value: app.theme,
            onValueChange: app.setTheme,
            options: [
              const GlacierSegmentedOption(value: 'system', label: Tr('System')),
              const GlacierSegmentedOption(value: 'light', label: Tr('Light')),
              const GlacierSegmentedOption(value: 'dark', label: Tr('Dark')),
            ],
          ),
        )
      else if (Look.themes.contains(look))
        SettingRow(
          label: 'Mode',
          hint: Text(look.dark ? 'Dark'.t : 'Light'.t),
          control: RowAction(
            onPress: () {
              CustomTheme.chooseLook(app, Look.ghost);
              app.setTheme('system');
              app.set(Look.pref, '');
            },
            child: const Tr('Use system theme'),
          ),
        )
      else
        SettingRow(
          label: 'Mode',
          hint: Text('${look.label} is always ${look.forced}, whatever the phone is set to.'),
        ),
      SettingRow(
        key: const ValueKey('settings-part-manage-looks'),
        label: 'Manage looks',
        onPress: () => openSection(context, m, 'manage-looks'),
      ),
      if (!StoreBuild.on && app.flag('dev_mode', fallback: false))
        SettingRow(
          key: const ValueKey('settings-shop'),
          icon: _icon(Lucide.store),
          label: 'Shop',
          onPress: () {
            final shell = AppShell.maybeOf(context);
            if (shell != null) return shell.go('shop');
            unawaited(push<void>(context, (_) => const ShopPage()));
          },
        ),
      SettingRow(
        label: 'Font',
        layout: SettingRowLayout.adaptive,
        control: GlacierSegmentedControl(
          key: const ValueKey('font-choice'),
          size: size,
          fullWidth: true,
          value: app.font,
          onValueChange: app.setFont,
          options: const [
            GlacierSegmentedOption(value: 'default', label: Tr('Default')),
            GlacierSegmentedOption(value: 'readable', label: Tr('Readable')),
          ],
        ),
      ),
      // Every word in the app, 80% to 150% (GMFB-41: "a text-size slider"; lib/ui/common/text_scale.dart). A size chosen
      // from the four there were before stands until this is moved.
      SettingRow(
        label: 'Text size',
        layout: SettingRowLayout.adaptive,
        control: Row(children: [
          Expanded(child: TextSizeSlider(key: const ValueKey('text-size'), percent: app.textPercent, onChanged: app.setTextPercent)),
          SizedBox(width: t.space(3)),
          // Its own width, whatever the size chosen: the track must not move under the finger that drags it.
          SizedBox(width: 48, child: Text('${app.textPercent}%', textAlign: TextAlign.end, textScaler: TextScaler.noScaling, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3')))),
        ]),
      ),
      SettingRow(
        key: const ValueKey('interface-motion'),
        label: 'Animations',
        hint: const Tr('Your device’s reduced motion setting takes priority.'),
        layout: SettingRowLayout.adaptive,
        control: GlacierSegmentedControl(
          size: size,
          fullWidth: true,
          value: app.motion,
          onValueChange: app.setMotion,
          options: const [
            GlacierSegmentedOption(value: 'off', label: Tr('Off')),
            GlacierSegmentedOption(value: 'subtle', label: Tr('Subtle')),
            GlacierSegmentedOption(value: 'playful', label: Tr('Playful')),
          ],
        ),
      ),
    ]),
    if (compact && background.isNone && own == null && look == Look.ghost)
      const _ConversationSample()
    else
      BackgroundPreview(background: background),
    PaneSection(title: 'Chats', children: [
      SettingRow(
        label: 'Your bubbles',
        layout: SettingRowLayout.adaptive,
        control: BubbleSwatches(compact: compact, chosen: core.inspectionBubble(app.bubble, palette), onPick: app.setBubble),
      ),
      SettingRow(
        key: const ValueKey('settings-part-background'),
        label: 'Chat background',
        value: Text(ChatBackground.everyChat(app).label),
        onPress: () => push<void>(context, (_) => const BackgroundPicker()),
      ),
      SettingRow(label: 'Emoji & effects', value: Text(emojiSetInUse(app.emoji).name), onPress: () => openSection(context, m, 'emoji-effects')),
      SettingRow(
        label: 'Profile picture borders',
        control: GlacierSwitch(key: const ValueKey('chat-picture-frames'), checked: app.flag(ChatFace.framesKey), onCheckedChange: (v) => app.setFlag(ChatFace.framesKey, v), ariaLabel: 'Profile picture borders in chats'),
      ),
    ]),
  ];
}

List<Widget> _manageLooks(BuildContext context, SettingsModel m) {
  final app = m.app;
  final own = CustomTheme.used(app);
  return [
    PaneSection(
      title: 'Look',
      footer: const Tr('Each look brings its own colour for your bubbles. Change it in Appearance.'),
      children: [
        SettingRowBox(child: LookPicker(app: app)),
        // Your own looks (GMFB-41, from the Uplink gap review: "custom CSS-style themes"): made from four colours, or
        // taken in from a code someone shared.
        SettingRow(
          key: const ValueKey('make-own-look'),
          icon: _icon(Lucide.palette),
          label: 'Make your own look',
          onPress: () => push<void>(context, (_) => CustomThemeEditor(app: app)),
        ),
        SettingRow(
          key: const ValueKey('paste-look'),
          icon: _icon(Lucide.clipboardPaste),
          label: 'Paste a look\'s code',
          onPress: () => pasteTheme(context, app),
        ),
        // A look kept as a file (GMFB-41, "Custom themes as a file you can import/share (colours and fonts)"):
        // saved from the look's own menu or its editor, taken in here.
        if (lookFilesHere)
          SettingRow(
            key: const ValueKey('import-look'),
            icon: _icon(Lucide.folderOpen),
            label: 'Open a look from a file',
            hint: const Tr('A .uplinklook someone sent you, or one you saved'),
            onPress: () => importLook(context, app),
          ),
        // CSS of one's own over the look (GMFB-41): the label and hint carry the words a search would be made with.
        SettingRow(
          key: const ValueKey('custom-css'),
          icon: _icon(Lucide.braces),
          label: 'Custom CSS',
          hint: Text(CustomCss.on(app) ? 'Your own styles are in use over this theme' : 'Write your own styles over this theme'),
          onPress: () => push<void>(context, (_) => CustomCssEditor(app: app)),
        ),
      ],
    ),
    // What the look in use is drawn with (lib/ui/look/resource_packs_ui.dart): its own, or one of its packs, where it
    // has any.
    if (own == null && app.look.family.packs.isNotEmpty) texturesSection(context, app),
  ];
}

List<Widget> _emoji(BuildContext context, SettingsModel m) {
  final t = context.tokens;
  final app = m.app;
  final selected = emojiSetInUse(app.emoji);
  return [
    PaneSection(
      title: 'Emoji set',
      footer: const Tr('How emoji are drawn in this app. What the other person sees is drawn by their own phone.'),
      children: [
        for (final set in offeredEmojiSets)
          SettingRow(
            label: set.name,
            hint: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(set.about),
              SizedBox(height: t.space(1)),
              // Each row in its own set, whichever is chosen: no fallback but the set's (or the phone's). Onto a second
              // line where a narrow page has no room for them all (Dial-Up at 360 wide).
              _EmojiFont(set.family, child: Wrap(children: [
                for (final e in emojiSample)
                  Padding(
                    padding: EdgeInsetsDirectional.only(end: t.space(2)),
                    child: Text(e, style: TextStyle(inherit: false, fontFamily: set.family, fontFamilyFallback: const [], fontSize: t.lenOf('1.35rem'), height: 1.3, color: t.color('app-ink'))),
                  ),
              ])),
            ]),
            control: Pick(checked: selected.id == set.id, label: 'Use ${set.name} emoji', onPress: () => app.setEmoji(set.id)),
          ),
      ],
    ),
    PaneSection(title: 'In a conversation', children: [
      SettingRow(
        icon: _icon(LucideMore.smile),
        label: 'Large emoji',
        hint: const Tr('A message of one to three emoji and nothing else is drawn large, with no bubble.'),
        control: GlacierSwitch(checked: app.bigEmoji, onCheckedChange: (v) => app.setFlag('big_emoji', v), ariaLabel: 'Large emoji'),
      ),
    ]),
  ];
}

/// Asks for [family]'s font as [child], drawn in it, is built. A browser fetches it then, and never for a page only read
/// through, as the search reads every one: the four are eleven megabytes. On devices with bundled fonts the loader
/// does nothing. The system set has no font to request.
class _EmojiFont extends StatelessWidget {
  const _EmojiFont(this.family, {required this.child});
  final String? family;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (family case final family?) unawaited(ensureEmojiFont(family));
    return child;
  }
}

/// Settings › Effects: the switch for message effects, and every effect listed.
List<Widget> _effects(BuildContext context, SettingsModel m) {
  final app = m.app;
  return [
    PaneSection(children: [
      SettingRow(
        icon: _icon(Lucide.sparkles),
        label: 'Message effects',
        hint: const Tr('Confetti for "Congratulations", balloons for "Happy birthday", and more, as a message arrives or is sent.'),
        control: GlacierSwitch(checked: app.effects, onCheckedChange: app.setEffects, ariaLabel: 'Message effects'),
      ),
    ]),
    PaneSection(
      title: 'Every effect',
      description: const Tr('Each with what sets it off. Tap one to play it here.'),
      footer: const Tr('An effect plays once, as its message arrives or is sent while the conversation is open. A message\'s menu can play it again.'),
      children: [
        for (final effect in ScreenEffect.values)
          SettingRow(
            label: effectLabel(effect),
            hint: Text(effectTriggers(effect)),
            onPress: () => EffectsHost.maybeOf(context)?.play(effect),
          ),
      ],
    ),
  ];
}
