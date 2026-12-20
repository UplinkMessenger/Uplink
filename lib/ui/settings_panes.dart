/// Settings' sections and what is on each one's page (the frame is settings.dart). A page is a list of the kit's
/// cards and rows, handed over plain, so the search can read every setting's name off it.
library;

import 'dart:async';

import 'boned.dart';
import 'hangout_screen.dart' show ChatFace;
import 'whats_new.dart' show showWhatsNew;
import '../api/remote.dart';
import '../api/server.dart';
import 'setup.dart' show TextsStep;
import 'api_pane.dart';
import 'test_status_pane.dart' show testStatusHue, testStatusPane, testStatusSummary;
import 'sync_watch.dart' show chooseSync;
import 'app_lock_ui.dart' show AppLockPane, appLockSummary;
import '../inbox/inbox.dart';
import 'blocking.dart';
import 'report_sheet.dart' show ReportsMadeList, reportsMadeKey;
import '../safety/abuse_report.dart' show MadeReport;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import '../app_state.dart';
import '../me/me.dart' show Me;

import '../art/app_icon.dart';
import '../art/lucide.g.dart';
import '../art/lucide_more.dart';
import '../backgrounds.dart';
import '../effects.dart';
import '../emoticons.dart';
import '../emoji_sets.dart';
import '../ai/qwen.dart';
import '../ai/summary_language.dart';
import '../ai/summary_pacer.dart';
import '../ai/summary_sync.dart';
import '../files/file_kinds.dart' show fileSize;
import '../platform_info.dart';
import '../kit/settings_kit.dart';
import '../plugins/catalog.dart';
import '../plugins/registry.dart' show PluginRegistry, AppStore;
import '../plugins/settings.dart';
import '../kit/settings_type.dart';
import '../custom_css.dart';
import '../custom_theme.dart';
import '../looks.dart';
import '../sms.dart';
import '../sounds.dart';
import 'settings_sound_previews.dart';
import 'message_banner.dart' show NoticeWords;
import 'background_picker.dart';
import '../desktop/platform.dart' show computerWord;
import 'profile_card.dart' show ProfileFace;
import '../voice/voice_settings.dart';
import 'common.dart';
import 'gm_guide_screen.dart';
import 'gm_web_screen.dart';
import 'look_picker.dart';
import 'theme_picker.dart';
import 'resource_packs_ui.dart';
import '../packs/resource_pack.dart';
import 'market/dev_plugins.dart' show devPluginsPane;
import 'rcs_setup.dart';
import 'voice_pane.dart';
import 'voice_screen.dart' show VolumeSlider;
import 'text_scale.dart';
import 'computers.dart';
import 'conversations.dart';
import 'encryption.dart';
import 'hide_from_relay.dart';
import 'ip_mask.dart';
import 'me.dart';
import 'post_quantum.dart';
import 'security_page.dart';
import 'wallet/wallet_screen.dart' show WalletScreen, walletSummary;
import 'vpn_page.dart';
import 'host_relay.dart' show hostRelayPage, hostRelaySummary;
import 'network.dart';
import 'settings.dart';
import 'account_screens.dart' show DevicesScreen;
import '../account/account.dart' show Account;
import 'settings_shortcuts.dart';
import 'custom_css_editor.dart';
import 'custom_theme_editor.dart';
import 'nav_style.dart';
import 'tips_ui.dart' show PayToDmPane, payToDmHere, payToDmSummary;
import '../summaries.dart';
import '../keep_running.dart';
import '../net/net.dart' show Net;
import '../net/tunnel/tunnel.dart' show Tunnel, TunnelWay;
import '../l10n/words.dart';
import '../analytics/analytics.dart';
import '../store_build.dart';

/// A row's icon at the size every settings row uses.
Widget _icon(LucideIcon icon) => AppIcon(icon, size: 18);

String _onOff(bool on) => on ? 'On' : 'Off';

/// Every section, in the order of the list. Rows with the same group share a card.
/// Read each time Settings is drawn: the app's own sections, with those that come from outside round them
/// (SettingsSources: a plugin's page, a computer's own), and those for another kind of device left out.
List<SettingsSection> get settingsSections => settingsSectionsOn(Sms.remote ? SettingsWhere.computer : SettingsWhere.phone);

String settingsGroupLabel(String group) => switch (group) {
      'me' => 'You',
      'preferences' => 'Preferences',
      'system' => 'App & connections',
      'app' => Sms.remote ? 'This $computerWord' : 'App',
      'plugins' => 'Extras',
      pluginPagesGroup => 'Plugins',
      _ => group,
    };

/// Collect the platform sources before grouping them. In particular, "phone"
/// is a provider on desktop and a collection of Android controls on mobile.
List<SettingsSection> settingsSectionsOn(SettingsWhere here) {
  final all = SettingsSources.around([...pluginsSettings(), ..._sectionsEach()], here: here);
  final each = {for (final s in all) s.id: s};
  final parts = <SettingsSection>[];
  final listed = <SettingsSection>[];

  SettingsSection? part(String id, String parent, {bool inline = false}) {
    final section = each.remove(id);
    if (section == null) return null;
    final child = section.within(parent, apart: !inline);
    parts.add(child);
    return child;
  }

  SettingsSection folder(String id, String label, LucideIcon icon, String group, List<String> ids, {Set<String> inline = const {}}) {
    final children = [for (final key in ids) ?part(key, id, inline: inline.contains(key))];
    return settingsFolded(id: id, label: label, icon: _icon(icon), hue: 'graphite', group: group, parts: children);
  }

  if (here == SettingsWhere.phone) {
    each['phone'] = folder('phone', 'This phone', LucideMore.smartphone, 'system', ['texts', 'android'], inline: {'texts', 'android'});
  }
  if (each.containsKey('developer')) {
    final developer = each.remove('developer')!;
    final links = [for (final id in ['api', 'tests', ...FeatureHome.developer.pages]) ?part(id, 'developer')];
    each['developer'] = SettingsSection(
      id: developer.id, label: developer.english, icon: developer.icon, hue: developer.hue, group: developer.group,
      when: developer.when, summary: developer.summary,
      page: (context, model) => [
        ...settingsPartsPage(context, model, [for (final p in links) if (settingsHere(p, model)) p]),
        ...developer.page(context, model),
      ],
    );
  }
  final callFeatures = [for (final id in FeatureHome.calls.pages) ?part(id, 'voice')];
  final voice = each.remove('voice')!;
  listed.addAll([
    folder('you', 'Profile & account', Lucide.userRound, 'me', ['me', 'friends-joining', 'wallet'], inline: {'me'}),
    if (FeatureHome.presence.pages.any(each.containsKey))
      folder('presence', 'Presence', Lucide.userRound, 'me', FeatureHome.presence.pages.toList()),
    folder('conversations', 'Messages', LucideMore.messageCircle, 'preferences', ['messages', 'receipts', 'archived', ...FeatureHome.messages.pages], inline: {'messages', 'receipts'}),
    folder('alerts', 'Notifications & sounds', Lucide.bell, 'preferences', ['notifications', 'sounds'], inline: {'notifications', 'sounds'}),
    SettingsSection(id: voice.id, label: voice.english, icon: voice.icon, hue: voice.hue, group: voice.group,
      when: voice.when, summary: voice.summary, page: (context, model) => [
        ...settingsPartsPage(context, model, [for (final p in callFeatures) if (settingsHere(p, model)) p]),
        ...voice.page(context, model),
      ]),
    folder('look', 'Appearance', Lucide.palette, 'preferences', ['appearance'], inline: {'appearance'}),
    folder('security', 'Privacy & security', Lucide.shieldCheck, 'system', ['security-switches', ...FeatureHome.safety.pages, 'encryption', if (Sms.browser) 'vpn', 'blocked', 'pay-to-dm', 'reports', 'usage'], inline: {'security-switches', 'usage'}),
    if (FeatureHome.storage.pages.any(each.containsKey))
      folder('storage', 'Storage', Lucide.trash2, 'system', FeatureHome.storage.pages.toList()),
    folder('devices', StoreBuild.on ? 'Devices' : 'Devices & chat apps', Lucide.link, 'system', ['computers', 'phone', 'account-sessions', 'rcs', 'gmessages', 'connections', 'keyboard']),
    folder('network', StoreBuild.on ? 'Routes' : 'Routes & VPN', Lucide.route, 'system', ['routes-switches', 'vpn', 'host-relay'], inline: {'routes-switches'}),
    folder('about-app', 'General', Lucide.slidersHorizontal, 'system', ['language', 'shortcuts', 'kept', 'updates', 'mac-updates', 'about', 'mac-about', 'browser-about', 'developer']),
  ]);
  for (final id in ['manage-looks', 'background', 'emoji-effects', 'emoji', 'effects']) {
    part(id, 'look');
  }
  part('processing', 'voice');
  part('plugin-quiet', 'alerts', inline: false);
  part('message-marks', 'conversations');
  part('android-alerts', 'alerts');
  // Existing direct links, including the former Privacy page, stay valid.
  final security = listed.firstWhere((s) => s.id == 'security');
  parts.add(SettingsSection(id: 'privacy', label: 'Privacy', icon: security.icon, hue: security.hue, group: security.group,
      listed: false, inside: security.id, page: (_, _) => const []));
  for (final id in ['encryption-method', 'ip-mask', 'app-lock']) {
    part(id, 'security');
  }
  for (final id in routesPageIds) {
    part(id, 'network');
  }
  for (final id in each.keys.where((id) => id.startsWith('inbox-')).toList()) {
    part(id, 'devices');
  }
  // Leave unrelated sources in their original position and plugin pages in
  // their existing alphabetical order, including plugins that come and go.
  return [
    for (final s in all)
      if (s.id == 'me') ...[...listed, ...parts] else if (each.containsKey(s.id)) s,
  ];
}

/// Each of the app's sections as it stands alone, before [settingsSectionsOn] folds them.
List<SettingsSection> _sectionsEach() => [
  SettingsSection(
    id: 'me',
    label: 'Me',
    icon: _icon(Lucide.userRound),
    hue: 'blue',
    group: 'me',
    summary: meSummary,
    page: mePane,
  ),
  SettingsSection(
    id: 'friends-joining',
    label: 'Find friends',
    icon: _icon(Lucide.userPlus),
    hue: 'green',
    group: 'me',
    summary: friendsSummary,
    page: friendsPane,
  ),
  SettingsSection(
    id: 'manage-looks', label: 'Manage looks', icon: _icon(Lucide.palette), hue: 'graphite', group: 'preferences', page: _manageLooks,
  ),
  SettingsSection(
    id: 'message-marks', label: 'What the marks mean', icon: _icon(Lucide.checkCheck), hue: 'graphite', group: 'preferences',
    where: SettingsWhere.phone, page: _messageMarks,
  ),
  SettingsSection(
    id: 'android-alerts', label: 'Android alerts', icon: _icon(Lucide.smartphone), hue: 'graphite', group: 'preferences',
    where: SettingsWhere.phone, page: _androidAlerts,
  ),
  if (!StoreBuild.on)
    SettingsSection(
      id: 'rcs', label: 'Phone messaging', icon: _icon(Lucide.messageSquare), hue: 'graphite', group: 'system',
      where: SettingsWhere.phone, page: _rcs,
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
    page: _appearance,
  ),
  // The app's language, a section of its own (Matt, 2026-11-26: "make sure there is a language section in the
  // settings"), now that there are twenty.
  SettingsSection(
    id: 'language',
    label: 'Language',
    icon: _icon(LucideMore.languages),
    hue: 'cyan',
    group: 'look',
    summary: (m) => languageWords(m.app.choice(Words.key, Words.automatic)),
    page: _language,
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
    id: 'emoji-effects', label: 'Emoji & effects', icon: _icon(Lucide.sparkles), hue: 'graphite', group: 'look',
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
  SettingsSection(
    id: 'shortcuts',
    label: 'Keyboard shortcuts',
    icon: _icon(LucideMore.keyboard),
    hue: 'slate',
    group: 'me',
    summary: shortcutsSummary,
    page: shortcutsPane,
  ),
  SettingsSection(
    id: 'sounds',
    label: 'Sounds',
    icon: _icon(Lucide.audioLines),
    hue: 'mint',
    group: 'look',
    summary: (m) => !Sounds.instance.on
        ? 'Off'
        : 'On · ${Sounds.instance.quiet}%',
    page: _sounds,
  ),
  SettingsSection(
    id: 'messages',
    label: 'Messages',
    icon: _icon(Lucide.messageSquare),
    hue: 'blue',
    group: 'messages',
    summary: (m) => m.app.enterSends ? 'Enter sends' : 'Enter starts a new line',
    page: _messages,
  ),
  SettingsSection(
    id: 'receipts',
    // What the phone asks of the carrier: the phone's own.
    where: SettingsWhere.phone,
    label: 'Receipts',
    icon: _icon(Lucide.checkCheck),
    hue: 'cyan',
    group: 'messages',
    summary: (m) => 'Delivery ${_onOff(m.app.flag('delivery_reports')).toLowerCase()} · read ${_onOff(m.app.readReports).toLowerCase()}',
    page: _receipts,
  ),
  SettingsSection(
    id: 'notifications',
    // Android's notifications: the phone's own.
    where: SettingsWhere.phone,
    label: 'Notifications',
    icon: _icon(Lucide.bell),
    hue: 'coral',
    group: 'messages',
    summary: (m) => m.status == null ? (m.waiting('status') ? settingsWaiting : '') : (m.status!.notifications ? (m.app.flag('notif_preview') ? 'Allowed · previews shown' : 'Allowed · previews hidden') : 'Off in Android'),
    page: _notifications,
  ),
  // Calls (lib/voice/voice_settings.dart; Matt, 2026-11-15: "voice settings to change all kinds of things like bitrates
  // and sound input devices etc etc"), on the phone and on a computer alike.
  SettingsSection(
    id: 'voice',
    // Nothing to set where there are no calls (a browser, for now).
    when: (m) => Sms.callsHere,
    label: 'Voice & video',
    icon: _icon(LucideMore.headphones),
    hue: 'mint',
    group: 'preferences',
    summary: (m) {
      final v = VoiceSettings.of(m.app);
      return '${v.audioKbps} kb/s${v.stereo ? ' stereo' : ''} · ${v.video}p';
    },
    page: (context, m) => [VoicePane(
      processing: () => _openSection(context, m, 'processing'),
      shortcuts: Sms.computer ? () => _openSection(context, m, 'shortcuts', seek: 'Push to talk'.t) : null,
    )],
  ),
  SettingsSection(
    id: 'processing', label: 'Audio processing', icon: _icon(Lucide.slidersHorizontal), hue: 'graphite',
    group: 'preferences', when: (m) => Sms.callsHere, page: (context, m) => audioProcessing(context, m.app),
  ),
  // Security's own page: the shield and a switch for each protection (lib/ui/security_page.dart).
  SettingsSection(
    id: 'security-switches',
    label: 'Security',
    icon: _icon(Lucide.shieldCheck),
    hue: 'purple',
    group: 'privacy',
    summary: (m) => securitySummary(),
    page: (context, m) => securityPage(context, open: (id, {seek}) => _openSection(context, m, id, seek: seek)),
  ),
  // The VPN's page: its switch, the relays, this month's data and the wallet that signs (lib/ui/vpn_page.dart).
  SettingsSection(
    id: 'vpn',
    label: 'VPN',
    icon: _icon(Lucide.globe),
    hue: 'cyan',
    group: 'messages',
    summary: (m) => vpnSummary(),
    page: (context, m) => vpnPage(context),
  ),
  // The wallet's page: the Uplink wallet made from the account, and connecting another over WalletConnect.
  SettingsSection(
    id: 'wallet',
    label: 'Wallet',
    icon: _icon(LucideMore.wallet),
    hue: 'amber',
    group: 'messages',
    summary: (m) => walletSummary(),
    page: (context, m) {
      final r = PluginRegistry.instance;
      final wallet = r.plugins.where((p) => p.id == 'wallet').firstOrNull;
      final store = AppStore(m.app);
      return [
        if (wallet != null) PaneSection(children: [
          SettingRow(label: 'Wallet in chats', hint: const Tr('Show wallet actions in supported conversations. You confirm each transaction.'),
              control: GlacierSwitch(checked: r.isOn(wallet, store), ariaLabel: 'Wallet in chats', onCheckedChange: (on) => r.setOn(wallet, store, on))),
        ]),
        const WalletScreen(pane: true),
      ];
    },
  ),
  // The app's own lock (GMFB-46; lib/app_lock, lib/ui/app_lock_ui.dart): a PIN, and the fingerprint or face where the
  // device has one. Not in a browser, which keeps nothing a lock could stand on.
  SettingsSection(
    id: 'app-lock',
    label: 'Lock the app',
    icon: _icon(Lucide.keyRound),
    hue: 'slate',
    group: 'privacy',
    when: (m) => !Sms.browser,
    summary: (m) => appLockSummary(),
    page: (context, m) => const [AppLockPane()],
  ),
  // Texts sealed between two phones that have Uplink (lib/ui/encryption.dart): a page of its own off Security's.
  SettingsSection(
    id: 'encryption',
    label: 'Encrypted texts',
    icon: _icon(Lucide.messageSquare),
    hue: 'green',
    group: 'privacy',
    summary: (m) {
      if (m.waiting('e2e')) return settingsWaiting;
      final on = m.e2e.where((e) => e.on).length;
      final waiting = m.e2e.length - on;
      if (m.e2e.isEmpty) return 'Off';
      return [if (on > 0) 'On with $on ${on == 1 ? 'person' : 'people'}', if (waiting > 0) '$waiting waiting'].join(' · ');
    },
    page: _encryption,
  ),
  // How a message's key is agreed: P-256, or ML-KEM-768 beside it (lib/ui/post_quantum.dart, docs/POST_QUANTUM.md;
  // Matt, 2026-12-05).
  SettingsSection(
    id: 'encryption-method',
    label: 'Encryption method',
    icon: _icon(Lucide.squareRadical),
    hue: 'purple',
    group: 'privacy',
    summary: (m) => encryptionMethodSummary(),
    page: (context, m) => encryptionMethodPage(),
  ),
  // Masking this device's network address from everyone, friends too (lib/ui/ip_mask.dart; Matt, 2026-12-04).
  SettingsSection(
    id: 'ip-mask',
    label: ipMaskLabel,
    icon: _icon(Lucide.shieldCheck),
    hue: 'mint',
    group: 'privacy',
    summary: (m) => switch (Tunnel.instance.way) {
      TunnelWay.tor => 'On · Through Tor',
      TunnelWay.hop => 'On · Through another relay',
      TunnelWay.off => _onOff(Net.instance.masked),
    },
    page: _ipMask,
  ),
  SettingsSection(
    id: 'blocked',
    label: 'Blocked',
    icon: _icon(Lucide.ban),
    hue: 'red',
    group: 'privacy',
    // Numbers and Telegram and Signal people together (lib/ui/blocking.dart).
    summary: (m) {
      if (m.waiting('blocked')) return settingsWaiting;
      final n = m.blocked.length + Inbox.instance.networks.fold<int>(0, (a, x) => a + (x.soon ? 0 : x.blockedPeople.length));
      return n == 0 ? 'None' : '$n ${n == 1 ? 'person' : 'people'}';
    },
    page: _blocked,
  ),
  // Usage events to PostHog are opt-in on the App Store.
  SettingsSection(
    id: 'usage',
    label: 'Share usage',
    icon: _icon(Lucide.activity),
    hue: 'blue',
    group: 'privacy',
    when: (m) => Analytics.projectKey.isNotEmpty,
    summary: (m) => _onOff(Analytics.sharing(m.app)),
    page: _usage,
  ),
  // Pay to DM me (GMFB-161; lib/stardust/pay_to_dm.dart): a price someone new pays for their request to reach
  // Messages. Matt, 2026-12-12, chose it here ("Settings › Privacy"). Not where Stardust isn't spent.
  SettingsSection(
    id: 'pay-to-dm',
    label: 'Pay to DM me',
    icon: _icon(Lucide.sparkles),
    hue: 'amber',
    group: 'privacy',
    when: (m) => payToDmHere,
    summary: (m) => payToDmSummary(),
    page: (context, m) => const [PayToDmPane()],
  ),
  // Reports you've made (GMFB-40): kept on this device alone (lib/ui/report_sheet.dart).
  SettingsSection(
    id: 'reports',
    label: 'Reports you\'ve made',
    icon: _icon(Lucide.flag),
    hue: 'amber',
    group: 'privacy',
    summary: (m) {
      final n = MadeReport.readAll(m.app.choice(reportsMadeKey, '[]')).length;
      return n == 0 ? 'None' : '$n';
    },
    page: (context, m) => const [ReportsMadeList()],
  ),
  SettingsSection(
    id: 'archived',
    label: 'Archived',
    icon: _icon(Lucide.archive),
    hue: 'slate',
    group: 'privacy',
    summary: (m) => m.waiting('archived') ? settingsWaiting : m.archived == 0 ? 'Nothing archived' : '${m.archived} ${m.archived == 1 ? 'conversation' : 'conversations'}',
    page: (context, m) => const [],
    screen: (context, m) => const ConversationsScreen(archived: true),
  ),
  // No "Your number" here: the phone's own number is Me › Number's, verified there and told to Android's side
  // (Matt, 2026-11-19: "remove the duplicate "your number" setting it's already handled under me").
  // Settings › Texts, while texts are off: passed by as the app first started (lib/first_start.dart; Matt, 2026-11-20:
  // "rework the onboarding on mobile so that SMS is not required and you can 'skip this step'"), turned on here.
  SettingsSection(
    id: 'texts',
    where: SettingsWhere.phone,
    label: 'Texts',
    icon: _icon(Lucide.messageSquare),
    hue: 'green',
    group: 'phone',
    when: (m) => Sms.textsOff && !Sms.remote && !Sms.standalone,
    summary: (m) => 'Off',
    page: _texts,
  ),
  SettingsSection(
    id: 'android',
    // The phone's own.
    where: SettingsWhere.phone,
    label: 'Android',
    icon: _icon(LucideMore.smartphone),
    hue: 'lime',
    group: 'phone',
    summary: (m) => m.status == null ? (m.waiting('status') ? settingsWaiting : '') : (m.status!.isDefault ? 'Default SMS app' : 'Not the default SMS app'),
    page: _android,
  ),
  SettingsSection(
    id: 'keyboard',
    // The phone's own.
    where: SettingsWhere.phone,
    label: 'Ghost Keyboard',
    icon: _icon(LucideMore.keyboard),
    hue: 'yellow',
    group: 'phone',
    summary: (m) => !m.app.flag('kbd_codes') ? 'Sign-in codes not offered' : m.waiting('keyboardHere') ? settingsWaiting : (m.keyboardHere ? 'Offers it sign-in codes' : 'Not on this phone'),
    page: _keyboard,
  ),
  SettingsSection(
    id: 'account-sessions', label: 'Account sessions', icon: _icon(Lucide.circleUser),
    group: 'phone', hue: 'graphite',
    when: (_) => Sms.ownNetwork && Account.instance.address != null,
    screen: (_, _) => const DevicesScreen(), page: (_, _) => const [],
  ),
  SettingsSection(
    id: 'computers',
    // The computers paired with the phone: a computer has "Your phone" (lib/desktop/ui/desk_settings.dart).
    where: SettingsWhere.phone,
    label: 'Computers',
    icon: _icon(Lucide.laptop),
    hue: 'blue',
    group: 'phone',
    summary: (m) {
      if (m.waiting('computers')) return settingsWaiting;
      if (m.computers.isEmpty) return 'None paired';
      final on = m.computers.where((c) => c.via != null).length;
      final names = m.computers.length == 1 ? m.computers.first.name : '${m.computers.length} computers';
      return on > 0 ? '$names · connected' : names;
    },
    page: computersPane,
  ),
  SettingsSection(
    id: 'routes-switches',
    // The routes run wherever the app's own network does: the phone, and a computer or an iPhone of its own, or one
    // paired that took the phone's identity for its own network (Sms.ownNetwork). A computer that only follows its
    // phone speaks through it and has none. It was the phone's alone, so a computer that runs its routes (Direct on by
    // default since 0.12.87, LoRa by USB since 0.12.88) could neither see nor switch them (Matt, 2026-12-01: "routes
    // doesn't show up on desktop"). Not in a browser, whose routes aren't the person's to choose.
    when: _routesHere,
    // "Routes", not "Network": Connections is your linked accounts, and this is how messages travel (Matt, 2026-11-19:
    // "Rename 'Network' to 'Routes'").
    label: 'Routes',
    icon: _icon(Lucide.network),
    hue: 'blue',
    group: 'app',
    summary: (m) => networkSummary(),
    page: networkPane,
  ),
  // Routes' own pages, each opened by its row there (lib/ui/network.dart).
  SettingsSection(id: 'routes-relay', label: 'Relay server', icon: _icon(Lucide.globe), hue: 'blue', group: 'app', when: (m) => _routesHere(m) && Net.instance.board?.carrier('hub') != null, page: routesRelayPage),
  SettingsSection(id: 'routes-direct', label: 'Direct', icon: _icon(Lucide.link2), hue: 'blue', group: 'app', when: (m) => _routesHere(m) && (Net.instance.directOffered || Net.instance.board?.carrier('p2p') != null), page: routesDirectPage),
  SettingsSection(id: 'routes-lan', label: 'Local network', icon: _icon(Lucide.wifi), hue: 'blue', group: 'app', when: (m) => _routesHere(m) && Net.instance.board?.carrier('lan') != null, page: routesLanPage),
  SettingsSection(id: 'routes-sms', label: 'SMS', icon: _icon(Lucide.messageSquare), hue: 'blue', group: 'app', when: (m) => _routesHere(m) && Net.instance.board?.carrier('sms') != null, page: routesSmsPage),
  SettingsSection(id: 'routes-lora', label: 'LoRa', icon: _icon(Lucide.waves), hue: 'blue', group: 'app', when: (m) => _routesHere(m) && Net.instance.board != null, page: routesLoraPage),
  // Settings › Host Relay (lib/ui/host_relay.dart; docs/CIRCLE_RELAYS.md, section 1; Matt, 2026-12-06: "a new section in
  // the settings called "Host Relay""): the Mac, Windows, Linux and Android, where the app makes a relay host; never an
  // iPhone or a browser.
  SettingsSection(id: 'host-relay', label: 'Host Relay', icon: _icon(Lucide.hardDrive), hue: 'blue', group: 'app', when: (m) => _routesHere(m) && Net.instance.board != null && Net.instance.relayHost != null, summary: (m) => hostRelaySummary(Net.instance.relayHost), page: hostRelayPage),
  SettingsSection(id: 'routes-check', label: 'Checking the relay', icon: _icon(Lucide.shieldCheck), hue: 'blue', group: 'app', when: (m) => _routesHere(m) && Net.instance.board != null, page: routesCheckPage),
  SettingsSection(id: 'routes-people', label: 'People you can reach', icon: _icon(Lucide.users), hue: 'blue', group: 'app', when: _routesHere, page: routesPeoplePage),
  SettingsSection(id: 'routes-lately', label: 'Lately', icon: _icon(Lucide.history), hue: 'blue', group: 'app', when: _routesHere, page: routesLatelyPage),
  SettingsSection(
    id: 'updates',
    // The phone app's updates; a computer's are under "This Mac".
    where: SettingsWhere.phone,
    label: 'Updates',
    icon: _icon(Lucide.download),
    hue: 'mint',
    group: 'app',
    summary: (m) => m.waiting('update') ? settingsWaiting : updateSummary(m.update),
    page: _updates,
  ),
  SettingsSection(
    id: 'developer',
    // Hidden until developer mode is on, on the phone and the computer alike: twelve taps on Settings › About ›
    // Version turn it on (Matt, 2026-11-20: "make it enabled by tapping the version number 12 times"), and its own
    // switch turns it off again.
    when: (m) => m.app.flag('dev_mode', fallback: false),
    label: 'Developer',
    icon: _icon(Lucide.terminal),
    hue: 'graphite',
    group: 'app',
    summary: (m) => m.waiting('log') ? settingsWaiting : m.devLines.isEmpty ? 'Nothing in the log' : '${m.devLines.length} ${m.devLines.length == 1 ? 'line' : 'lines'} in the log',
    page: _developer,
  ),
  // Settings › API, in developer mode (lib/ui/api_pane.dart; Matt, 2026-11-17: "a API section of the settings that
  // shows up when developer mode is enabled").
  SettingsSection(
    id: 'api',
    where: SettingsWhere.phone,
    label: 'API',
    icon: _icon(Lucide.braces),
    hue: 'indigo',
    group: 'app',
    when: (m) => m.app.flag('dev_mode', fallback: false),
    summary: (m) => [if (ApiServer.on(m.app)) 'On this phone', if (ApiRemote.on(m.app)) 'Through the relay'].join(' · ').ifEmptyThen('Off'),
    page: apiPane,
  ),
  // Settings › E2E & Unit Tests, in developer mode on every device (lib/ui/test_status_pane.dart; Matt, 2026-12-11: "as
  // you're writing them I want to maintain a section in the app when developer is enabled that says "E2E & Unit Tests"
  // and it shows the status of every test in segmented progress bars"): the last runs, bundled with the build.
  SettingsSection(
    id: 'tests',
    label: 'E2E & Unit Tests',
    icon: _icon(Lucide.flaskConical),
    hue: testStatusHue,
    group: 'app',
    when: (m) => m.app.flag('dev_mode', fallback: false),
    summary: testStatusSummary,
    page: testStatusPane,
  ),
  SettingsSection(
    id: 'about',
    // The phone app's; a computer's is under "This Mac". The App Store build's iPhone has it too (lib/store_build.dart):
    // where its privacy policy and terms are.
    where: StoreBuild.on ? SettingsWhere.everywhere : SettingsWhere.phone,
    label: 'About',
    icon: _icon(Lucide.info),
    hue: 'graphite',
    group: 'app',
    summary: (m) => 'Uplink ${m.update.current.isEmpty ? appVersion : m.update.current}',
    page: _about,
  ),
    ];

/// Settings › About › Sealed, end to end: where texts stay and which relay the rest goes through. It named satellite.im's
/// whatever relay the app used (GMFB-25).
String sealedWords(String hubUrl) {
  final u = Uri.tryParse(hubUrl);
  final host = hubUrl == Net.defaultHub || u == null || u.host.isEmpty ? 'uplinkmessenger.com' : u.host;
  final through = hubUrl == Net.defaultHub ? 'Uplink\'s relay' : 'the relay you chose ($host)';
  // The App Store build has no texts (lib/store_build.dart).
  if (StoreBuild.on) return 'Friends, circles and spaces go through $through, sealed so it can\'t read them.';
  return 'Your texts stay on this phone. Friends, circles and spaces go through $through, sealed so it can\'t read them.';
}

/// The version this build is, where Android has not said (the screens drawn in tests). What's New is shown once this
/// differs from the last version seen (lib/ui/whats_new.dart), so it goes with pubspec.yaml's version: a release
/// refuses one where they differ (tool/lib/notes.mjs; 0.12.55 and 0.12.56 went out still saying 0.12.54).
const appVersion = '0.15.12';

// --- Language ---------------------------------------------------------------------------------------------------------

/// Settings › Language (GMFB-32, lib/l10n/words.dart): Automatic (the device's own where the app has it) or one of
/// the twenty, each named in itself, the one in use ticked.
List<Widget> _language(BuildContext context, SettingsModel m) {
  final app = m.app;
  final chosen = app.choice(Words.key, Words.automatic);
  Widget row(String code, String name, {String? hint}) => SettingRow(
        key: ValueKey('language-$code'),
        label: name,
        hint: hint == null ? null : Text(hint),
        value: chosen == code ? AppIcon(Lucide.check, size: 18, color: context.tokens.color('app-ink')) : null,
        onPress: () => app.set(Words.key, code),
      );
  return [
    PaneSection(
      title: 'Language',
      footer: Text(languageHint(Words.instance.language)),
      children: [
        row(Words.automatic, 'Automatic'.t, hint: Words.languages[Words.meant(Words.automatic)]),
        for (final e in Words.languages.entries) row(e.key, e.value),
      ],
    ),
  ];
}

// --- Appearance -------------------------------------------------------------------------------------------------------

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

List<Widget> _appearance(BuildContext context, SettingsModel m) {
  final app = m.app;
  final t = context.tokens;
  final compact = settingsDesktop(t);
  final size = compact ? GlacierSegmentedSize.sm : GlacierSegmentedSize.md;
  final background = ChatBackground.everyChat(app);
  final palette = PhonePalette.current != null;
  final look = app.look;
  // A look of one's own in use (GMFB-41, lib/custom_theme.dart): it has one brightness, as some of the app's do.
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
          value: Text(look.dark ? 'Dark'.t : 'Light'.t),
          control: RowAction(
            onPress: () {
              CustomTheme.chooseLook(app, Look.ghost);
              app.setTheme('system');
              app.set(Look.pref, '');
            },
            child: const Tr('Use system'),
          ),
        )
      else
        SettingRow(
          label: 'Mode',
          hint: Text('${look.label} is always ${look.forced}, whatever the phone is set to.'),
        ),
      SettingRow(
        key: const ValueKey('settings-part-manage-looks'),
        label: 'Look',
        value: Text(own?.name ?? look.label),
        onPress: () => _openSection(context, m, 'manage-looks'),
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
      // Every word in the app, 80% to 150% (GMFB-41: "a text-size slider"; lib/ui/text_scale.dart). A size chosen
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
        control: BubbleSwatches(compact: compact, chosen: app.bubble == 'wallpaper' && !palette ? 'white' : app.bubble, onPick: app.setBubble),
      ),
      SettingRow(
        key: const ValueKey('settings-part-background'),
        label: 'Chat background',
        value: Text(ChatBackground.everyChat(app).label),
        onPress: () => push<void>(context, (_) => const BackgroundPicker()),
      ),
      SettingRow(label: 'Emoji & effects', value: Text(emojiSetInUse(app.emoji).name), onPress: () => _openSection(context, m, 'emoji-effects')),
      // Matt, 2026-12-03: "always show avatar frames unless disabled in apperance".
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
      footer: const Tr('How the whole app looks. Each look brings its own colour for your bubbles, which you can change in Appearance. Make your own from four colours and a font, and share it as a code or a file.'),
      children: [
        SettingRowBox(child: LookPicker(app: app)),
        // Your own looks (GMFB-41, from the Uplink gap review: "custom CSS-style themes"): made from four colours, or
        // taken in from a code someone shared.
        SettingRow(
          key: const ValueKey('make-own-look'),
          icon: _icon(Lucide.palette),
          label: 'Make your own look',
          hint: const Tr('Choose the background, surface, text and accent colours'),
          onPress: () => push<void>(context, (_) => CustomThemeEditor(app: app)),
        ),
        SettingRow(
          key: const ValueKey('paste-look'),
          icon: _icon(Lucide.clipboardPaste),
          label: 'Paste a look\'s code',
          hint: const Tr('One someone shared with you'),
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
        // CSS of one's own over the look (GMFB-41; Matt, 2026-11-25: "if I search css or styles i don't see anything
        // in settings"): the label and hint carry the words a search would be made with.
        SettingRow(
          key: const ValueKey('custom-css'),
          icon: _icon(Lucide.braces),
          label: 'Custom CSS',
          hint: Text(CustomCss.on(app) ? 'Your own styles are in use over this theme' : 'Write your own styles over this theme'),
          onPress: () => push<void>(context, (_) => CustomCssEditor(app: app)),
        ),
      ],
    ),
    // What the look in use is drawn with (lib/ui/resource_packs_ui.dart): its own, or one of its packs. A look of
    // one's own has none.
    if (own == null) texturesSection(context, app),
  ];
}

// --- Emoji ------------------------------------------------------------------------------------------------------------

/// [set], its font asked for where sets are fetched only once wanted (a browser: [ensureEmojiFont]).
EmojiSet _fetched(EmojiSet set) {
  if (set.family != null) ensureEmojiFont(set.family!);
  return set;
}

List<Widget> _emoji(BuildContext context, SettingsModel m) {
  final t = context.tokens;
  final app = m.app;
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
              Wrap(children: [
                for (final e in emojiSample)
                  Padding(
                    padding: EdgeInsetsDirectional.only(end: t.space(2)),
                    child: Text(e, style: TextStyle(inherit: false, fontFamily: set.family, fontFamilyFallback: const [], fontSize: t.lenOf('1.35rem'), height: 1.3, color: t.color('app-ink'))),
                  ),
              ]),
            ]),
            // In a browser each set is fetched as its row is first shown, and the one drawn where none was chosen is ticked.
            control: Pick(checked: PlatformInfo.isWeb ? emojiFamilyOf(app.emoji) == _fetched(set).family : app.emoji == set.id, label: 'Use ${set.name} emoji', onPress: () => app.setEmoji(set.id)),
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

// --- Effects ----------------------------------------------------------------------------------------------------------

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

// --- Sounds -----------------------------------------------------------------------------------------------------------

SettingRow _previewSwitch(AppState app) => SettingRow(
  label: 'Message previews',
  hint: app.flag('notif_preview') ? null : const Tr('The sender’s name stays visible.'),
  control: GlacierSwitch(checked: app.flag('notif_preview'), onCheckedChange: (v) => app.setFlag('notif_preview', v), ariaLabel: 'Message previews'),
);

List<SettingRow> _activitySwitches(AppState app) => [
  // Matt, 2026-11-19: "Add mentions support to spaces and circles with the @user prefix".
  SettingRow(
    label: 'Mentions in spaces',
    control: GlacierSwitch(checked: app.flag('notif_mentions'), onCheckedChange: (v) => app.setFlag('notif_mentions', v), ariaLabel: 'Mentions in spaces'),
  ),
  // Matt, 2026-11-19: "add join notifications for memebers in circles".
  SettingRow(
    label: 'Joins in circles',
    control: GlacierSwitch(checked: app.flag('notif_joins'), onCheckedChange: (v) => app.setFlag('notif_joins', v), ariaLabel: 'Joins in circles'),
  ),
];

List<Widget> _sounds(BuildContext context, SettingsModel m) {
  final s = Sounds.instance;
  final t = context.tokens;
  final quiet = pluginPages().where((p) => p.id == 'plugin-quiet' && settingsHere(p, m)).firstOrNull;
  return [
    if (Sms.remote) ...[
      _NotificationSample(showMessage: m.app.flag('notif_preview')),
      PaneSection(title: 'Notifications', children: [
        _previewSwitch(m.app),
        ..._activitySwitches(m.app),
        SettingRow(
          label: 'In-app notifications',
          control: GlacierSwitch(checked: m.app.flag('notif_island'), onCheckedChange: (v) => m.app.setFlag('notif_island', v), ariaLabel: 'In-app notifications'.t),
        ),
      ]),
    ],
    PaneSection(title: 'Sounds', children: [
      SettingRow(
        label: 'In-app sounds',
        control: GlacierSwitch(checked: s.on, onCheckedChange: s.setOn, ariaLabel: 'In-app sounds'),
      ),
      if (s.on) SettingRow(
        label: 'Other sounds',
        hint: const Tr('Other sounds are relative to new messages and ringing.'),
        layout: SettingRowLayout.adaptive,
        control: Row(children: [
          Expanded(child: VolumeSlider(value: s.quiet / 100, max: 1, label: 'Loudness of the other sounds', onChanged: (x) => s.setQuiet((x * 100).round()))),
          SizedBox(width: t.space(3)),
          SizedBox(width: t.lenOf('3rem'), child: Text('${s.quiet}%', textAlign: TextAlign.end, style: pageText(t, 13, color: t.color('app-ink-3')))),
        ]),
      ),
      if (quiet != null)
        SettingRow(
          label: 'Quiet hours', icon: _icon(Lucide.clock),
          value: Text(quiet.summary?.call(m) ?? ''),
          onPress: () => _openSection(context, m, quiet.id),
        ),
    ]),
    if (s.on) const SoundPreviews(),
  ];
}

// --- Messages ---------------------------------------------------------------------------------------------------------

/// Settings › Messages: RCS where it is offered, how writing behaves, summaries of unread conversations, and
/// whether reaction texts are hung on their messages.
List<Widget> _messages(BuildContext context, SettingsModel m) {
  final app = m.app;
  final q = Qwen.instance;
  final status = q.summaryReady ? 'available' : Summaries.instance.status;
  final desktop = SummarySync.instance.desktop;
  final send = desktop && app.flag(SummarySync.sendKey, fallback: false);
  final receive = (PlatformInfo.isAndroid || PlatformInfo.isIOS) && app.flag(SummarySync.receiveKey);
  final canSummarize = receive || const {'available', 'downloading', 'downloadable', 'unknown'}.contains(status);
  return [
    PaneSection(title: 'Writing', children: [
      SettingRow(
        label: 'Enter sends',
        hint: app.enterSends ? const Tr('Shift + Enter starts a new line.') : const Tr('Enter starts a new line.'),
        control: GlacierSwitch(checked: app.enterSends, onCheckedChange: (v) => app.setFlag('enter_sends', v), ariaLabel: 'Enter sends'),
      ),
      // GMFB-128 (tintin): ":D" and the like become emoji as they are typed (lib/emoticons.dart). On unless switched off.
      SettingRow(
        label: 'Faces to emoji',
        control: GlacierSwitch(key: const ValueKey('emoticons'), checked: app.flag(Emoticons.key, fallback: true), onCheckedChange: (v) => app.setFlag(Emoticons.key, v), ariaLabel: 'Faces to emoji'),
      ),
      SettingRow(
        label: 'Attach reactions to messages',
        control: GlacierSwitch(checked: app.foldReactions, onCheckedChange: (v) => app.setFlag('fold_reactions', v), ariaLabel: 'Attach reactions to messages'),
      ),
      SettingRow(
        label: 'Confirm swipe to delete',
        hint: app.flag('delete_ask', fallback: true) ? null : const Tr('Swiping all the way deletes immediately.'),
        control: GlacierSwitch(checked: app.flag('delete_ask', fallback: true), onCheckedChange: (v) => app.setFlag('delete_ask', v), ariaLabel: 'Confirm swipe to delete'),
      ),
    ]),
    PaneSection(
      title: 'Summaries',
      footer: Text(switch (status) {
        'available' when q.summaryReady => '{name} runs on this device for unread summaries, TL;DR, and the chat map.'.tf({'name': q.summaryModel?.label ?? 'Qwen'}),
        'available' when send || receive => 'Summaries are generated on your devices.'.t,
        'downloading' || 'downloadable' when send || receive => 'This device is preparing its local model.'.t,
        // A Mac's or an iPhone's are Apple Intelligence's (lib/local_ai.dart, macos/Runner/LocalAi.swift).
        'available' => 'Several unread texts in a row, or one long one, are summed up in a line in the list, marked with a brain icon. They are made on this ${Sms.remote ? 'device by Apple Intelligence' : 'phone by Android\'s own model'}; nothing is sent anywhere.',
        'downloading' || 'downloadable' => Sms.remote ? 'Apple Intelligence is still fetching its model. Summaries begin once it is here; nothing is sent anywhere.' : 'Android is fetching its on-phone model for this, over Wi-Fi. Summaries begin once it is here; nothing is sent anywhere.',
        'unknown' => 'Looking for this device\'s own model.',
        _ when receive => 'This phone can display matching desktop summaries without a local model.'.t,
        _ when Qwen.deviceRunsIt => 'Choose Lightweight under Summary quality to download Qwen2.5 1.5B for summaries.'.t,
        _ => Sms.remote ? 'Summaries are made by Apple Intelligence on a Mac or an iPhone that has it switched on, or by Android\'s own model on your phone.' : 'This phone has no on-phone model for summaries (Android\'s Gemini Nano, on newer phones). The list shows the texts as they came.',
      }),
      children: [
        SettingRow(
          label: 'Summarize unread conversations',
          disabledReason: canSummarize ? null : Qwen.deviceRunsIt ? 'Choose Lightweight under Summary quality' : Sms.remote ? 'Not on this device' : 'Not on this phone',
          control: GlacierSwitch(checked: Summaries.chosen(app), onCheckedChange: (v) => app.setFlag('summaries', v), ariaLabel: 'Summarize unread conversations'),
        ),
        _summaryLanguageRow(context, app),
        SettingRow(
          key: const ValueKey('summary-pacing'),
          icon: _icon(Lucide.gauge),
          label: 'Pace summaries',
          hint: Qwen.deviceRunsIt
              ? const Tr('Pause between automatic summaries to keep the app responsive. Qwen uses smaller batches and up to two CPU threads, including for replies that share the model.')
              : const Tr('Pause between automatic summaries to keep the app responsive.'),
          control: GlacierSwitch(checked: app.flag(SummaryPacer.key, fallback: true), onCheckedChange: (v) => app.setFlag(SummaryPacer.key, v), ariaLabel: 'Pace summaries'),
        ),
        // The map can show excerpts even when summaries are switched off.
        SettingRow(
          key: const ValueKey('settings-map-summaries'),
          icon: _icon(Lucide.listTree),
          label: 'Summaries on the chat map',
          hint: const Tr('Prepare topic summaries on this device before you open recent chats and channels.'),
          disabledReason: Summaries.chosen(app) && canSummarize ? null : 'Needs summaries on',
          control: GlacierSwitch(checked: Summaries.chosen(app) && Summaries.mapChosen(app), onCheckedChange: (v) => app.setFlag('chat_map_summaries', v), ariaLabel: 'Summaries on the chat map'),
        ),
        if (Qwen.deviceRunsIt)
          SettingRow(
            key: const ValueKey('summary-quality'),
            label: 'Summary quality',
            icon: _icon(Lucide.brain),
            hint: Text(q.summaryFailure?.t ?? _summaryHint(q)),
            value: Text(_qualityName(q.summaryOverride)),
            disabled: q.busy || q.state == QwenState.unsupported,
            onPress: () => _chooseQuality(context),
          ),
        if (desktop && Qwen.deviceRunsIt)
          for (final model in QwenModel.values)
            if (model.summaryOnly && (q.stateOf(model) != QwenState.absent || q.partialBytes(model) > 0))
              _modelRow(context, model),
        if (desktop && Sms.ownNetwork)
          SettingRow(
            key: const ValueKey('summary-send'),
            label: 'Send summaries to phone',
            icon: _icon(Lucide.smartphone),
            hint: const Tr('Send encrypted summaries through Uplink relays. Your phone can be on another network. Only matching chats use them.'),
            disabledReason: Summaries.chosen(app) ? null : 'Needs summaries on',
            control: GlacierSwitch(checked: send && Summaries.chosen(app), onCheckedChange: (v) => app.setFlag(SummarySync.sendKey, v), ariaLabel: 'Send summaries to phone'),
          ),
        if ((PlatformInfo.isAndroid || PlatformInfo.isIOS) && Sms.ownNetwork)
          SettingRow(
            key: const ValueKey('summary-receive'),
            label: 'Use desktop summaries',
            icon: _icon(Lucide.laptop),
            hint: const Tr('Wait briefly for matching summaries from a computer on this account. Your phone uses its built-in AI for the rest when available.'),
            control: GlacierSwitch(checked: receive, onCheckedChange: (v) => app.setFlag(SummarySync.receiveKey, v), ariaLabel: 'Use desktop summaries'),
          ),
      ],
    ),
    if (Qwen.deviceRunsIt)
      PaneSection(
        key: const ValueKey('settings-qwen'),
        title: 'On-device model',
        description: const Tr('Choose a model for suggested replies here. Summary quality controls summaries separately.'),
        footer: const Tr('Models process messages on this device. Larger models use more memory and may take longer to respond.'),
        children: [for (final model in QwenModel.values) if (!model.summaryOnly) _modelRow(context, model)],
      )
    else if (Qwen.canManageFiles && QwenModel.values.any((m) => q.stateOf(m) == QwenState.ready || q.partialBytes(m) > 0))
      PaneSection(
        title: 'Previous downloads',
        description: PlatformInfo.isMacOS
            ? const Tr('Apple Intelligence handles summaries and suggested replies. You can remove these unused downloads.')
            : const Tr('This phone now uses built-in AI. You can remove these unused models to free space.'),
        children: [for (final model in QwenModel.values) if (q.stateOf(model) == QwenState.ready || q.partialBytes(model) > 0) _modelRow(context, model)],
      ),
    if (!Sms.remote && !StoreBuild.on)
      PaneSection(children: [
        SettingRow(label: 'Phone messaging', icon: _icon(Lucide.smartphone), value: const Text('RCS'), onPress: () => _openSection(context, m, 'rcs')),
      ]),
  ];
}

String _qualityName(QwenModel? model) => switch (model) {
  QwenModel.qwen25 => 'Lightweight'.t,
  QwenModel.qwen35Nine => 'Very high'.t,
  QwenModel.qwen35TwentySeven => 'Ultra'.t,
  QwenModel.qwen35Four => 'High'.t,
  QwenModel.qwen35Two => 'Balanced'.t,
  _ => 'Automatic'.t,
};

String get _automaticHint => 'Use only the built-in AI on this device.'.t;

String _summaryHint(Qwen q) {
  final model = q.summaryModel;
  if (model == null) return _automaticHint;
  if (model == QwenModel.qwen25) return model.label;
  final name = q.usingOllama ? 'Qwen 3.5 · 27B · Ollama' : model.label;
  return '{name} can increase CPU and memory use. Automatic is recommended.'.tf({'name': name});
}

void _selectSummary(BuildContext context, QwenModel model, {bool ollama = false}) {
  final q = Qwen.instance;
  if (model == QwenModel.qwen25) {
    unawaited(q.useForSummaries(model));
    return;
  }
  showChoices(context, title: 'Larger models can use more CPU, memory and battery for background summaries. We recommend Automatic.'.t, choices: [
    Choice('Cancel'.t, Lucide.x, () {}),
    Choice('Use {name} anyway'.tf({'name': ollama ? 'Ollama' : model.label}), Lucide.triangleAlert, () async {
      if (!ollama) return q.useForSummaries(model);
      await q.useOllamaForSummaries();
      if (context.mounted && !q.usingOllama) {
        toast(context, 'Start Ollama with Qwen 3.5 27B installed.'.t, tone: GlacierToastTone.danger);
      }
    }),
  ]);
}

SettingRow _summaryLanguageRow(BuildContext context, AppState app) {
  final labels = {
    SummaryLanguage.original: 'Conversation language'.t,
    SummaryLanguage.appLanguage: 'App language'.t,
    ...Words.languages,
  };
  final choice = app.choice(SummaryLanguage.key, SummaryLanguage.original);
  return SettingRow(
    key: const ValueKey('summary-language'),
    label: 'Summary language',
    icon: _icon(Lucide.globe),
    value: Text(labels[choice] ?? labels[SummaryLanguage.original]!),
    hint: const Tr('Applies to TL;DR, unread messages, chat maps and new call summaries. Available languages depend on your device.'),
    onPress: () => showChoices(context, title: 'Summary language'.t, choices: [
      for (final e in labels.entries)
        Choice(e.value, Lucide.globe, () => app.set(SummaryLanguage.key, e.key), selected: choice == e.key),
    ]),
  );
}

void _chooseQuality(BuildContext context) {
  final q = Qwen.instance;
  showChoices(context, title: 'Summary quality'.t, choices: [
    Choice('Automatic'.t, q.summaryOverride == null ? Lucide.check : Lucide.brain, () => unawaited(q.useForSummaries(null)),
        hint: _automaticHint),
    for (final model in QwenModel.values.where((m) => m.supportedHere))
      Choice(_qualityName(model), !q.usingOllama && q.summaryOverride == model ? Lucide.check : q.stateOf(model) == QwenState.ready ? Lucide.brain : Lucide.download,
          () => _selectSummary(context, model),
          hint: [
            model.label,
            if (q.stateOf(model) != QwenState.ready) 'Download {size}'.tf({'size': fileSize(model.bytes)}),
            if (model == QwenModel.qwen35TwentySeven) 'High memory use'.t,
          ].join(' · ')),
    if (QwenModel.qwen35TwentySeven.supportedHere)
      Choice('Ultra · Ollama'.t, q.usingOllama ? Lucide.check : Lucide.brain,
          () => _selectSummary(context, QwenModel.qwen35TwentySeven, ollama: true),
          hint: 'Use your installed Qwen 3.5 27B. High memory use.'.t),
  ]);
}

SettingRow _modelRow(BuildContext context, QwenModel model) {
  final q = Qwen.instance;
  final state = q.stateOf(model);
  final active = q.active == model;
  final installed = state == QwenState.ready;
  final downloading = state == QwenState.downloading;
  final partial = q.partialBytes(model);
  final size = fileSize(model.bytes);
  final detail = switch (state) {
    QwenState.downloading when q.got >= model.bytes => 'Verifying download…'.t,
    QwenState.downloading => '{got} of {all}'.tf({'got': fileSize(q.got), 'all': size}),
    QwenState.ready => active ? 'In use'.t : model == q.summaryModel && !q.usingOllama ? 'Used for summaries'.t : 'On this device'.t,
    _ when partial > 0 => '{got} of {all}'.tf({'got': fileSize(partial), 'all': size}),
    _ => switch (model) {
      QwenModel.qwen25 => 'Smallest download'.t,
      QwenModel.qwen35Two => 'Balanced'.t,
      QwenModel.qwen35Four => 'High quality'.t,
      QwenModel.qwen35Nine => 'Detailed summaries'.t,
      QwenModel.qwen35TwentySeven => 'High memory use'.t,
    },
  };
  final action = switch (state) {
    QwenState.downloading => 'Stop'.t,
    QwenState.ready => 'Use'.t,
    QwenState.failed => 'Try again'.t,
    _ => partial > 0 ? 'Resume'.t : 'Download'.t,
  };
  return SettingRow(
    key: ValueKey('qwen-${model.name}'),
    label: model.label,
    icon: _icon(active ? Lucide.circleCheck : Lucide.brain),
    disabled: state == QwenState.unsupported || (q.busy && !downloading),
    hint: Text([if (!downloading && partial == 0) size, detail, ?q.errorFor(model)?.t].join(' · ')),
    value: Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
      if (Qwen.deviceRunsIt && !active && !(model.summaryOnly && model == q.summaryOverride && !q.usingOllama))
        RowAction(
          key: ValueKey('qwen-action-${model.name}'),
          onPress: downloading ? q.stop : model.summaryOnly || q.forSummaries(model)
              ? () => _selectSummary(context, model)
              : () => unawaited(installed ? q.use(model) : q.download(model)),
          child: Text(action),
        ),
      if (installed || (!downloading && partial > 0))
        IconTap(
          key: ValueKey('qwen-delete-${model.name}'),
          icon: Lucide.trash2, size: 16,
          label: 'Delete {name}'.tf({'name': model.label}),
          onPressed: () => showChoices(context,
            title: 'Delete {name} from this device?'.tf({'name': model.label}),
            choices: [Choice('Delete'.t, Lucide.trash2, () => unawaited(q.delete(model)), danger: true)],
          ),
        ),
    ]),
  );
}

List<Widget> _rcs(BuildContext context, SettingsModel m) => [
    // RCS through Google Messages, on the phone (lib/ui/rcs_setup.dart; Matt, 2026-11-15: "add a button under messages
    // settings to setup RCS if on an android phone and walk the user through how to enable the rcs sidecar").
    if (!Sms.remote)
      PaneSection(title: 'RCS', children: [
        bonedWhile(m.waiting('status'), SettingRow(
          icon: _icon(Lucide.messageSquare),
          label: m.status?.beside ?? false ? 'RCS is on, through Google Messages' : 'Set up RCS',
          hint: Text(m.status?.beside ?? false
              ? 'Uplink works beside Google Messages: RCS chats and texts in Uplink, Uplink\'s notifications. Open to check each step.'
              : 'Typing dots, read receipts, full-size pictures and group chats over the internet, through Google Messages. A few steps, one at a time.'),
          onPress: () => push(context, (_) => const RcsSetupScreen()),
        )),
        // Google Messages' web connection on the phone (lib/ui/gm_web_screen.dart; Matt, 2026-11-15: "Can you build the
        // on phone google messages connection too?").
        SettingRow(
          icon: _icon(Lucide.link),
          label: 'Google Messages connection',
          hint: const Tr('Pictures, reactions and read marks for RCS chats in Uplink, without Google Messages\' notifications. Paired once with another screen\'s help.'),
          onPress: () => push(context, (_) => const GmWebScreen()),
        ),
        // The same on a Mac or a PC, kept running (lib/ui/gm_guide_screen.dart; Matt, 2026-11-15: "Tell me how to setup
        // the sidecar on mac and PC in a guide found in settings").
        SettingRow(
          icon: _icon(Lucide.laptop),
          label: 'On a Mac or PC',
          hint: const Tr('How to run the Google Messages helper on your computer, and keep it running.'),
          onPress: () => push(context, (_) => const GmGuideScreen()),
        ),
      ]),
  ];

// --- Receipts ---------------------------------------------------------------------------------------------------------

/// Settings › Receipts: delivery reports and read receipts, and what each tick beside a message means.
List<Widget> _receipts(BuildContext context, SettingsModel m) {
  final app = m.app;
  return [
    PaneSection(
      title: 'Text messages',
      children: [
        SettingRow(
          label: 'Delivery reports',
          control: GlacierSwitch(checked: app.flag('delivery_reports'), onCheckedChange: (v) => app.setFlag('delivery_reports', v), ariaLabel: 'Delivery reports'),
        ),
        SettingRow(
          label: 'Read receipts',
          hint: const Tr('On picture and group messages.'),
          control: GlacierSwitch(checked: app.readReports, onCheckedChange: app.setReadReports, ariaLabel: 'Read receipts'),
        ),
        SettingRow(label: 'What the marks mean', icon: _icon(Lucide.checkCheck), onPress: () => _openSection(context, m, 'message-marks')),
      ],
    ),
  ];
}

List<Widget> _messageMarks(BuildContext context, SettingsModel m) {
  return [
    PaneSection(title: 'The ticks', children: [
      SettingRow(icon: _icon(Lucide.clock), label: 'A clock', hint: const Tr('Sending.')),
      SettingRow(icon: _icon(Lucide.check), label: 'One tick', hint: const Tr('Sent.')),
      SettingRow(icon: _icon(Lucide.checkCheck), label: 'Two ticks', hint: const Tr('Delivered. In colour: read.')),
      SettingRow(icon: _icon(Lucide.lock), label: 'A lock', hint: const Tr('It went encrypted (Settings › Encryption).')),
    ]),
  ];
}

// --- Notifications ----------------------------------------------------------------------------------------------------

/// Settings › Notifications › Bubbles' switch (android Bubbles.PREF): on unless switched off.
const bubblesKey = 'notif_bubbles';

/// Android's own bubble setting for the app ([SmsStatus.bubbles]), in a word or two.
String bubbleSettingWords(String? system) => switch (system) {
      'all' => 'All conversations',
      'selected' => 'Chosen conversations',
      'none' => 'Off',
      _ => '',
    };

/// What Android's bubble setting means for Uplink's bubbles, under its row.
String bubbleSettingHint(String? system, {required bool on}) {
  if (!on) return 'Uplink\'s bubbles are switched off above. This is Android\'s page for them, where it decides which conversations may bubble.';
  return switch (system) {
    'all' => 'Every conversation can bubble. Tap to change it on Android\'s page.',
    'none' => 'Android has bubbles off for Uplink, so none show. Tap to turn them on.',
    _ => 'Only the conversations you choose bubble: press a notification\'s bubble button. Tap to let every one bubble.',
  };
}

/// What the Language row says it is set to: Automatic, or the language chosen, named in itself.
String languageWords(String choice) => choice == Words.automatic || !Words.languages.containsKey(choice) ? 'Automatic'.t : Words.languages[choice]!;

/// Under the Language row: what changes, and what stays English.
String languageHint(String language) => language == 'en'
    ? 'The words of the app. Automatic follows your device\'s language where the app has it.'.t
    : 'The words of the app. What it puts together as it goes, like a name or a count, stays in English for now.'.t;

/// Settings › Notifications › While the app is closed (GMFB-28; lib/keep_running.dart): the switch that keeps the app
/// connected after its screen is closed, so a friend's call rings, and beside it, once it is on, whether Android lets
/// the app run while the phone sleeps ([battery]; null where that can't be told), with a press that asks.
PaneSection reachSection(AppState app, {required bool? battery, required void Function() askBattery}) {
  final on = KeepRunning.wanted(app);
  return PaneSection(
    title: 'While the app is closed',
    children: [
      SettingRow(
        key: const ValueKey('stay-reachable'),
        icon: _icon(LucideMore.phoneCall),
        label: KeepRunning.reachLabel,
        hint: const Text(KeepRunning.reachHint),
        control: GlacierSwitch(
          checked: on,
          ariaLabel: KeepRunning.reachLabel,
          onCheckedChange: (v) {
            app.setFlag(KeepRunning.key, v);
            // Asked at once where Android would hold the app back: without its leave a call can't ring on a sleeping phone.
            if (v && battery == false) askBattery();
          },
        ),
      ),
      if (on && battery != null)
        SettingRow(
          key: const ValueKey('stay-reachable-sleep'),
          icon: _icon(Lucide.sunMoon),
          label: KeepRunning.sleepLabel,
          hint: Text(battery ? KeepRunning.sleepAllowedHint : KeepRunning.sleepHint),
          value: Text(battery ? 'Allowed' : 'Not allowed'),
          onPress: battery ? null : askBattery,
        ),
    ],
  );
}

List<Widget> _notifications(BuildContext context, SettingsModel m) {
  final app = m.app;
  final s = m.status;
  return [
    if (!StoreBuild.on && s?.notifications == false)
      PaneSection(children: [
        SettingRow(
          icon: _icon(Lucide.bell),
          label: 'Open Android settings',
          hint: const Tr('Off in Android'),
          onPress: () => Sms.instance.notificationSettings(),
        ),
      ])
    else
      _NotificationSample(showMessage: app.flag('notif_preview')),
    PaneSection(
      title: 'Notifications',
      children: [
        _previewSwitch(app),
        SettingRow(
          label: 'Copy code button',
          control: GlacierSwitch(checked: app.flag('notif_code'), onCheckedChange: (v) => app.setFlag('notif_code', v), ariaLabel: 'Copy code button'),
        ),
        ..._activitySwitches(app),
        if (!StoreBuild.on)
          SettingRow(
            label: 'Android alerts', icon: _icon(Lucide.smartphone),
            value: s == null ? null : Text((s.notifications ? 'Allowed' : 'Off').t),
            onPress: () => _openSection(context, m, 'android-alerts'),
          ),
      ],
    ),

    if (s != null && !Sms.remote && PlatformInfo.isAndroid) reachSection(app, battery: s.battery, askBattery: () => Sms.instance.askBattery()),
    if (m.status?.beside ?? false)
      PaneSection(
        title: 'Beside Google Messages',
        footer: const Tr('Keep Google Messages\' notifications allowed (set them to Silent): Uplink reads them to see RCS chats. Turned off completely, Uplink sees nothing new.'),
        children: [
          SettingRow(
            icon: _icon(Lucide.bell),
            label: 'Uplink\'s notifications in place of Google Messages\'',
            hint: const Tr('Each Google Messages notification is hidden as it comes and Uplink shows its own. Replying from it goes through Google Messages, as RCS where the chat is RCS.'),
            control: GlacierSwitch(checked: app.flag('gm_proxy', fallback: true), onCheckedChange: (v) => app.setFlag('gm_proxy', v), ariaLabel: 'Uplink\'s notifications in place of Google Messages\''),
          ),
          SettingRow(
            icon: _icon(LucideMore.vibrate),
            label: 'Make Google Messages\' silent',
            hint: const Tr('Which of its notifications still make a sound, as of their last message, each with the way to silence it: its Incoming messages, and any conversation with a sound of its own.'),
            onPress: () => push(context, (_) => const RcsSetupScreen()),
          ),
        ],
      ),
  ];
}

class _NotificationSample extends StatelessWidget {
  const _NotificationSample({required this.showMessage});
  final bool showMessage;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final sounds = Sounds.instance;
    return Semantics(
      liveRegion: true,
      label: 'Message previews'.t,
      child: Container(
        key: const ValueKey('settings-notification-preview'),
        padding: EdgeInsets.all(t.space(4)),
        decoration: BoxDecoration(
          color: t.color('app-paper-2'),
          borderRadius: BorderRadius.circular(t.radius('lg')),
          border: Border.all(color: t.color('app-rule')),
        ),
        child: Row(children: [
          ProfileFace(name: 'Maya', size: 38, ground: t.color('app-paper-3')),
          SizedBox(width: t.space(3)),
          Expanded(child: NoticeWords(title: 'Maya Chen', body: showMessage ? 'The desktop version is ready.'.t : 'New message'.t)),
          if (sounds.on && sounds.enabled(UiSound.messageIn))
            ValueListenableBuilder(
              valueListenable: sounds.previewing,
              builder: (context, playing, _) => IconTap(
                key: const ValueKey('notification-sample-play'),
                label: '${'Preview'.t} ${'New message'.t}',
                icon: playing == UiSound.messageIn ? Lucide.square : Lucide.volume2,
                onPressed: () => sounds.preview(UiSound.messageIn),
                filled: true,
              ),
            ),
        ]),
      ),
    );
  }
}

List<Widget> _androidAlerts(BuildContext context, SettingsModel m) {
  final app = m.app;
  final s = m.status;
  return [
    PaneSection(title: 'Android', children: [
      SettingRow(
        icon: _icon(Lucide.bell),
        label: 'Notifications',
        hint: s != null && !s.notifications ? const Tr('Android isn\'t letting this app notify you. Tap to allow it.') : null,
        value: s == null && m.waiting('status') ? const BonedText('Allowed', label: null) : Text(s == null ? '' : (s.notifications ? 'Allowed' : 'Off')),
        onPress: s == null || s.notifications
            ? null
            : () async {
                await Sms.instance.requestPermissions();
                m.refresh();
              },
      ),
      SettingRow(
        icon: _icon(LucideMore.vibrate),
        label: 'Sound and vibration',
        hint: const Tr('Android\'s own page for this app: the sound, vibration, the lock screen and Do Not Disturb.'),
        onPress: () => Sms.instance.notificationSettings(),
      ),
    ]),
    // Android 11 and later, where system notifications may bubble.
    if (s?.bubbles != null)
      PaneSection(
        title: 'Bubbles',
        footer: const Tr('A conversation\'s notification has a bubble button: press it to keep that conversation on the side of the screen. Drag a bubble to the X to put it away.'),
        children: [
          SettingRow(
            icon: _icon(LucideMore.messageCircle),
            label: 'Conversation bubbles',
            hint: const Tr('A conversation can sit on the side of the screen as a bubble and open over whatever you\'re doing.'),
            control: GlacierSwitch(checked: app.flag(bubblesKey), onCheckedChange: (v) => app.setFlag(bubblesKey, v), ariaLabel: 'Conversation bubbles'),
          ),
          SettingRow(
            icon: _icon(Lucide.settings),
            label: 'Android\'s bubble setting',
            hint: Text(bubbleSettingHint(s!.bubbles, on: app.flag(bubblesKey))),
            value: Text(bubbleSettingWords(s.bubbles)),
            // Asked again as the app comes back from Android's page (SettingsScreen.didChangeAppLifecycleState).
            onPress: () => Sms.instance.bubbleSettings(),
          ),
        ],
      ),
    // Beside Google Messages (android GmBridge.kt; Matt, 2026-11-15: "I can turn off notifications from google messages
    // or hide them and proxy everything through ghost").

  ];
}

// --- Encryption -------------------------------------------------------------------------------------------------------

/// Settings › Encryption: what it is and isn't, finding people who have the app, where it stands with each person,
/// and this phone's key.
List<Widget> _encryption(BuildContext context, SettingsModel m) {
  String stateLine(E2eState e) => switch (e.state) {
        'on' => e.verified ? 'On · verified' : 'On · not verified yet',
        'pending' => e.changed ? 'Sent a NEW key: review it' : 'Wants to encrypt: waiting for your yes',
        'offered' => 'Your key was sent: waiting for them',
        _ => 'Off',
      };
  return [
    PaneSection(
      title: 'What it is',
      children: [
        SettingRow(
          icon: _icon(Lucide.lock),
          label: 'Encrypted texts',
          hint: const Tr('With someone who also has Uplink, your texts go sealed so only your two phones can read them. Not your carrier, and not another app on either phone.'),
        ),
        SettingRow(
          icon: _icon(Lucide.info),
          label: 'What it doesn\'t cover',
          hint: const Tr('One person at a time: group conversations and pictures go as they always have. The keys travel by text, so compare the safety number in person or on a call to be sure nobody swapped one. There is no forward secrecy: this is not Signal\'s protocol. A sealed text is longer, so it can cost more texts. To any other app a sealed text is a line of letters.'),
        ),
      ],
    ),
    // The hello that finds people and the key are the phone's: a computer leaves them to it, and says so.
    if (!Sms.remote)
    PaneSection(
      title: 'Finding each other',
      footer: const Tr('The hello is three invisible characters at the end of a text, now and then, and only where they add nothing to what the text costs. Every other app draws them as nothing. Nothing else is sent: encryption starts only when one of you taps Turn on, which sends a key, and the other accepts. The safety number is how you check nobody is in the middle.'),
      children: [
        SettingRow(
          icon: _icon(Lucide.sparkles),
          label: 'Find people who have Uplink',
          hint: const Tr('When someone you text has Uplink too, the two phones recognise each other, and the conversation shows a banner offering to encrypt it. Off, your phone says nothing of itself, and you turn encryption on from a conversation\'s header.'),
          control: GlacierSwitch(checked: m.app.flag('e2e_detect'), onCheckedChange: (v) => m.app.setFlag('e2e_detect', v), ariaLabel: 'Find people who have Uplink'),
        ),
      ],
    ),
    PaneSection(
      title: 'People',
      footer: m.e2e.isEmpty && !m.waiting('e2e') ? const Tr('Nobody yet. A conversation with someone who has Uplink offers it in a banner, or open any conversation, tap the name at the top, and choose Encryption.') : null,
      children: [
        if (m.waiting('e2e')) ...BonedRow.many(3, icon: _icon(Lucide.lock), label: 14, hint: 24, press: true),
        for (final e in m.e2e)
          SettingRow(
            icon: _icon(e.on ? (e.verified ? Lucide.shieldCheck : Lucide.lock) : Lucide.keyRound),
            label: (e.person ?? Person(address: e.address)).label,
            hint: Text(stateLine(e)),
            onPress: () => showEncryptionChoices(context, e.person ?? Person(address: e.address), e, m.refresh),
          ),
      ],
    ),
    if (Sms.remote)
      PaneSection(children: [
        SettingRow(
          icon: _icon(Lucide.keyRound),
          label: 'Your phone holds the key',
          hint: const Tr('The key, a new one, and finding people who have Uplink are set on the phone, under Settings › Security › Encrypted texts.'),
        ),
      ]),
    if (!Sms.remote)
    PaneSection(
      title: 'This phone',
      footer: const Tr('A new key ends encryption with everyone. Each conversation is exchanged again to go on, and texts sealed under the old key can no longer be opened.'),
      children: [
        bonedWhile(m.waiting('myKey'), SettingRow(
          icon: _icon(Lucide.keyRound),
          label: 'This phone\'s key',
          hint: Text(m.myKey == null ? 'Made the first time you send your key to someone.' : 'A short name for it. The private half never leaves this phone.'),
          value: m.myKey == null ? (m.waiting('myKey') ? const Text('ABCD EFGH') : null) : Text(m.myKey!),
        )),
        SettingRow(
          icon: _icon(Lucide.rotateCcw),
          label: 'New key for this phone',
          disabledReason: m.myKey == null ? 'There is no key yet.' : null,
          onPress: () => showChoices(
            context,
            title: 'Make a new key for this phone? Encryption ends with everyone until each conversation is exchanged again, and texts sealed under the old key can\'t be opened afterwards.',
            choices: [
              Choice('Make a new key', Lucide.rotateCcw, () async {
                await Sms.instance.e2eReset();
                await m.refresh();
                if (context.mounted) toast(context, 'This phone has a new key');
              }, danger: true),
            ],
          ),
        ),
      ],
    ),
  ];
}

// --- Blocked: numbers, and Telegram and Signal people (lib/ui/blocking.dart) -----------------------------------------

List<Widget> _blocked(BuildContext context, SettingsModel m) => const [BlockedList()];

/// Opens [id]'s own page over the one drawn, at [seek] where given: a part with a page of its own, from a row on its
/// section's page that leads there (Security's switches).
/// Whether Routes is there: wherever the app's own network runs, but not in a browser.
bool _routesHere(SettingsModel m) => Sms.ownNetwork && !Sms.browser;

void _openSection(BuildContext context, SettingsModel m, String id, {String? seek}) {
  final s = settingsSections.where((s) => s.id == id && settingsHere(s, m)).firstOrNull;
  if (s != null) push<void>(context, (context) => SectionPage(section: s, model: m, seek: seek));
}

/// Settings › Security › Mask my IP address: the mask, and hiding the address from the relay too. Its cards are a
/// [PaneLive] and a [PaneFindable], so Settings' search finds each row (Matt, 2026-12-05: "Searching for Tor in the
/// settings yields nothing").
List<Widget> _ipMask(BuildContext context, SettingsModel m) => [
      PaneLive(
        listenable: Net.instance,
        cards: () => PaneSection(
          footer: Text(ipMaskFooter()),
          children: [
            SettingRow(
              key: const ValueKey('ip-mask-switch'),
              icon: _icon(Lucide.shieldCheck),
              label: ipMaskLabel,
              hint: Text(ipMaskHint()),
              control: GlacierSwitch(checked: Net.instance.masked, onCheckedChange: (v) => setIpMask(context, v), ariaLabel: ipMaskLabel),
            ),
          ],
        ),
      ),
      // From the relay too: through another relay, or Tor (lib/ui/hide_from_relay.dart; Matt, 2026-12-04).
      if (hideFromRelayOffered()) const HideFromRelaySection(),
    ];

/// Settings › Share usage: whether what's pressed and opened goes to PostHog, under the username (lib/analytics).
List<Widget> _usage(BuildContext context, SettingsModel m) {
  final app = m.app;
  return [
    PaneSection(
      footer: StoreBuild.on
          ? const Tr('If you turn this on, Uplink sends PostHog the pages you open, buttons you press, feature use, launch times and errors. These are linked to your username or installation ID and include your device type, system and app versions, language, region and time zone. You can turn sharing off here at any time.')
          : const Tr('Sent with your username: which buttons you press and which pages you open, your device type and the app version. Never what you write, your files, your contacts or anyone else\'s name.'),
      children: [
        SettingRow(
          icon: _icon(Lucide.activity),
          label: 'Share usage',
          hint: const Tr('Helps us see what\'s used and what\'s confusing.'),
          control: GlacierSwitch(checked: Analytics.sharing(app), onCheckedChange: (v) => app.setFlag(Analytics.shareKey, v), ariaLabel: 'Share usage'),
        ),
      ],
    ),
  ];
}

// --- Android ----------------------------------------------------------------------------------------------------------

/// 12345 as 12,345.
String _thousands(int n) => n.toString().replaceAllMapped(RegExp(r'(?<=\d)(?=(\d{3})+$)'), (_) => ',');

/// Texts off: what Uplink does without them, and the step to turn them on (lib/ui/setup.dart).
List<Widget> _texts(BuildContext context, SettingsModel m) => [
      PaneSection(
        title: 'Texts are off',
        description: const Tr('Uplink works without your texts: friends, circles, Telegram and Signal. Turn texts on to read and send your texts here too, as your texting app or beside Google Messages.'),
        children: [
          SettingRowBox(
            child: Padding(
              padding: EdgeInsets.all(context.tokens.space(3)),
              child: TextsStep(
                hue: context.tokens.color('app-accent'),
                onDone: () {
                  Sms.textsOff = false;
                  toast(context, 'Texts are on');
                  m.refresh();
                },
              ),
            ),
          ),
        ],
      ),
    ];

/// Settings › Android: how texts reach this phone (beside Google Messages, or coming from another app), picture
/// messages and a report on them, Android's store of texts, and what Android has allowed.
List<Widget> _android(BuildContext context, SettingsModel m) {
  final s = m.status;
  final a = m.arriving;
  // What Android's store holds, said so a person can tell "nothing was read" from "there was little to read".
  final held = a.texts == null
      ? null
      : '${_thousands(a.texts!)} ${a.texts == 1 ? 'text' : 'texts'}'
          '${a.pictures == null ? '' : ', ${_thousands(a.pictures!)} picture ${a.pictures == 1 ? 'message' : 'messages'}'}'
          '${a.recentTexts == null ? '' : ' · ${_thousands(a.recentTexts!)} in the last 30 days'}';
  return [
    // Beside Google Messages (android GmBridge.kt; Matt, 2026-11-15: "I'd like to have a way that people can reliably
    // get text in and out of ghost without needing to switch the default messaging app").
    if (s != null && (s.beside || (!s.isDefault && s.gmInstalled)))
      PaneSection(
        title: 'Beside Google Messages',
        description: const Tr('Google Messages is the default SMS app and keeps RCS. Uplink reads your texts from Android and RCS chats from Google Messages\' notifications, and replies through it.'),
        footer: const Tr('Not seen: chats muted in Google Messages, or open there when a message comes. RCS chats from before aren\'t brought over, and RCS pictures stay in Google Messages. New group chats and pictures open Google Messages to send.'),
        children: [
          SettingRow(
            icon: _icon(s.bridge ? Lucide.circleCheck : Lucide.triangleAlert),
            label: s.bridge ? 'Reading Google Messages\' notifications' : 'Notification access is off',
            hint: Text(s.bridge ? 'Only Google Messages\' notifications are read. Every other app\'s are ignored.' : 'Without it RCS chats don\'t reach Uplink. Turn it on for Uplink.'),
            onPress: () => Sms.instance.openBridgeAccess(),
          ),
          SettingRow(
            icon: _icon(Lucide.rotateCcw),
            label: 'Make Uplink the default instead',
            hint: const Tr('Everything then goes through Uplink, pictures and group chats too, and RCS is turned off for your number.'),
            onPress: () => Sms.instance.openDefaultApps(),
          ),
        ],
      ),
    if (a.rcsLikely && !(s?.beside ?? false))
      PaneSection(
        title: 'Coming from ${a.app}',
        description: Text('Android can\'t tell this app whether RCS chats are on for your number. ${a.app} is on this phone, and RCS chats are on there unless you turned them off.'),
        footer: const Tr('After RCS is off, people\'s phones go back to sending you texts. It can take a few minutes to a few hours for their phones to notice.'),
        children: [
          SettingRow(
            icon: _icon(Lucide.triangleAlert),
            label: 'Texts from some people not arriving',
            hint: Text('While RCS chats are on in ${a.app}, people who use RCS keep sending you chats there, not texts. They never reach this app. Turn RCS chats off one of the two ways below.'),
          ),
          SettingRow(
            icon: _icon(Lucide.keyRound),
            label: 'Turn RCS off with a code',
            hint: const Tr('Google\'s page asks for your number and texts you a six-digit code. The text arrives here. Type the code there and RCS is off for your number. No need to switch apps.'),
            onPress: () => Sms.instance.openRcsOff(),
          ),
          SettingRow(
            icon: _icon(Lucide.rotateCcw),
            label: 'Or turn it off in ${a.app}',
            hint: Text('Make ${a.app} the default SMS app again here, open its settings, switch off RCS chats, then come back and make Uplink the default.'),
            onPress: () => Sms.instance.openDefaultApps(),
          ),
          SettingRow(
            icon: _icon(Lucide.messageSquare),
            label: 'Your old chats',
            hint: Text('RCS chats are kept inside ${a.app}, where Android lets no other app read them. They are not deleted: they show again whenever ${a.app} is the default. Texts and picture messages are Android\'s, and all of them show here.'
                '${a.samsungChats != null && a.samsungChats! > 0 ? ' Samsung Messages is keeping ${_thousands(a.samsungChats!)} RCS chat messages.' : ''}'),
          ),
        ],
      ),
    // Picture messages: what would stop them, how the last ones went, and all of it to copy (Matt, 2026-11-13: "It
    // seems like picture sending is also not working at all almost like MMS isn't working").
    PaneSection(
      title: 'Picture messages',
      description: const Tr('Pictures, stickers and group messages travel as picture messages (MMS), over mobile data even when the phone is on Wi-Fi.'),
      footer: const Tr('A picture message that fails says why under it in the conversation. If they keep failing, copy the report and send it to whoever is helping.'),
      children: [
        bonedWhile(m.waiting('mms'), SettingRow(
          icon: _icon(m.mms.obstacle == null ? Lucide.image : Lucide.triangleAlert),
          label: m.mms.obstacle == null ? 'Nothing seen to stop them' : 'They can\'t go just now',
          hint: Text(m.mms.obstacle == null
              ? 'Mobile data is ${m.mms.dataOn == null ? 'not reported' : 'on'}${m.mms.carrier == null ? '' : ' with ${m.mms.carrier}'}'
                  '${m.mms.maxBytes == null ? '' : ', which carries up to ${m.mms.maxBytes! ~/ 1024} KB a message'}.'
              : '${m.mms.obstacle}.'),
        )),
        if (m.mms.lastSend != null)
          SettingRow(icon: _icon(m.mms.lastSend!.ok ? Lucide.check : Lucide.circleAlert), label: 'Last one sent', hint: Text('${m.mms.lastSend!.ok ? 'Went' : 'Did not go'}: ${m.mms.lastSend!.detail} · ${listWhen(m.mms.lastSend!.at)}')),
        if (m.mms.lastDownload != null)
          SettingRow(icon: _icon(m.mms.lastDownload!.ok ? Lucide.check : Lucide.circleAlert), label: 'Last one received', hint: Text('${m.mms.lastDownload!.ok ? 'Came' : 'Did not come'}: ${m.mms.lastDownload!.detail} · ${listWhen(m.mms.lastDownload!.at)}')),
        if (m.mms.waiting > 0)
          SettingRow(
            icon: _icon(Lucide.rotateCcw),
            label: '${m.mms.waiting} waiting to be fetched',
            hint: const Tr('Announced by the carrier and not yet fetched. They are asked for again each time the app opens; tap to ask now.'),
            onPress: () async {
              final n = await Sms.instance.mmsRetry();
              if (context.mounted) toast(context, n == 0 ? 'Already being fetched' : 'Asking for $n again');
            },
          ),
        SettingRow(
          icon: _icon(Lucide.copy),
          label: 'Copy a report',
          hint: const Tr('The lines above as text. No messages, names or numbers are in it.'),
          onPress: () async {
            await Clipboard.setData(ClipboardData(text: m.mms.report(appVersion)));
            if (context.mounted) toast(context, 'Report copied');
          },
        ),
      ],
    ),
    PaneSection(
      title: 'Android\'s store of texts',
      footer: Text(a.recentTexts != null && a.rcsLikely && a.recentTexts! < 10
          ? 'Few of your recent messages are texts, so most of your chats were probably RCS. Those are in ${a.app}.'
          : 'What this app reads and shows. If these numbers are right and the list is not, pull the list down to read it again.'),
      children: [
        SettingRow(icon: _icon(Lucide.archive), label: 'Held on this phone', hint: Text(held ?? 'Android hasn\'t said. It says once this is the default SMS app.')),
        if (a.lastReceived != null) SettingRow(icon: _icon(Lucide.clock), label: 'Last text received', value: Text('${listWhen(a.lastReceived!)}${listWhen(a.lastReceived!) == clock(a.lastReceived!) ? '' : ', ${clock(a.lastReceived!)}'}')),
      ],
    ),
    if (a.sideloaded)
      PaneSection(
        title: 'Until it is on the Play Store',
        footer: const Tr('Android does this to every app installed from a file. It is asked once.'),
        children: [
          SettingRow(
            icon: _icon(LucideMore.shieldCheck),
            label: 'Allow restricted settings',
            hint: const Tr('If Android says a setting is restricted or unavailable (the default SMS app, a permission), open Android\'s page for Uplink, tap ⋮ at the top, and choose Allow restricted settings. Then try again.'),
            onPress: () => Sms.instance.openAppInfo(),
          ),
        ],
      ),
    PaneSection(
      title: 'What Android has allowed',
      footer: const Tr('Your messages are kept by Android, not by this app: every one is still there if you make another app the default.'),
      children: [
        SettingRow(
          icon: _icon(Lucide.messageSquare),
          label: 'Default SMS app',
          hint: const Tr('Only the default app may send texts and is handed the ones that arrive.'),
          value: Text(s == null ? '' : (s.isDefault ? 'Yes' : 'No')),
          onPress: s == null || s.isDefault
              ? null
              : () async {
                  await Sms.instance.requestDefault();
                  m.refresh();
                },
        ),
        SettingRow(
          icon: _icon(Lucide.users),
          label: 'Contacts',
          // Plugins from other developers see only strangers, which can't be told from contacts without it (lib/plugins/
          // pack/format.dart packSees).
          hint: const Tr('Names and photos in place of numbers. Plugins from other developers see nothing without it, as they can\'t tell your contacts from strangers.'),
          value: Text(s == null ? '' : (s.contacts ? 'Allowed' : 'Off')),
          onPress: s == null || s.contacts
              ? null
              : () async {
                  await Sms.instance.requestPermissions();
                  m.refresh();
                },
        ),
        SettingRow(
          icon: _icon(Lucide.phone),
          label: 'Phone number',
          hint: const Tr('So Android can say this phone\'s number, for group messages.'),
          value: Text(s == null ? '' : (s.phone ? 'Allowed' : 'Off')),
          onPress: s == null || s.phone
              ? null
              : () async {
                  await Sms.instance.requestPermissions();
                  m.refresh();
                },
        ),
      ],
    ),
  ];
}

// --- Ghost Keyboard ---------------------------------------------------------------------------------------------------

/// Settings › Ghost Keyboard: offering sign-in codes from texts to Ghost Keyboard, and why that is needed.
List<Widget> _keyboard(BuildContext context, SettingsModel m) {
  final app = m.app;
  return [
    PaneSection(
      title: 'Sign-in codes',
      footer: bonedWhile(m.waiting('keyboardHere'), Text(m.keyboardHere
          ? 'Ghost Keyboard is on this phone. Its own switch is in its Settings › Row tools.'
          : 'Ghost Keyboard isn\'t on this phone (ghostkbd.com). Nothing is offered to any other app.')),
      children: [
        SettingRow(
          icon: _icon(Lucide.keyRound),
          label: 'Offer sign-in codes to Ghost Keyboard',
          hint: const Tr('When a text arrives with a code, like "Your code is 482913", Ghost Keyboard shows the code above its keys to tap in. Only the code is handed over, for ten minutes, and only to Ghost Keyboard, which is checked by its signature.'),
          control: GlacierSwitch(checked: app.flag('kbd_codes'), onCheckedChange: (v) => app.setFlag('kbd_codes', v), ariaLabel: 'Offer sign-in codes to Ghost Keyboard'),
        ),
      ],
    ),
    PaneSection(title: 'Why', children: [
      SettingRow(
        icon: _icon(Lucide.info),
        label: 'Android keeps codes from keyboards',
        hint: const Tr('A keyboard needs Android\'s permission to receive texts, which newer versions refuse apps from outside a store, and Android 17 holds code texts back from every app but the default SMS app. This app is the default SMS app, so it has the code at once.'),
      ),
    ]),
  ];
}

// --- Updates ----------------------------------------------------------------------------------------------------------

String _host(UpdateState u) => u.source.isEmpty ? 'uplinkmessenger.com' : u.source.replaceFirst('https://', '');

/// Whether the look for an update failed because the site is not there to ask: no certificate, no such name, nothing
/// answering, or no release published (Updater.kt says `notServing`; the words are what a copy before 0.4.0's
/// native half would say).
bool _notServing(UpdateState u) {
  final e = (u.error ?? '').toLowerCase();
  return e == 'notserving' || e.contains('ssl') || e.contains('handshake') || e.contains('certpath') || e.contains('trust anchor') || e.contains('answered 404') || e.contains('unable to resolve host') || e.contains('failed to connect');
}

/// Where the update stands, in a sentence.
String updateLine(UpdateState u) => switch (u.phase) {
      'checking' => 'Checking ${_host(u)}…',
      'upToDate' => 'Up to date.',
      'available' => '${u.available} is available.',
      'downloading' => 'Downloading ${u.available}${u.progress == null ? '' : ' · ${(u.progress! * 100).round()}%'}',
      'ready' => u.error == 'needsPermission' || !u.canInstall
          ? '${u.available} is downloaded. Allow Uplink to install its own updates, then tap Update now.'
          : '${u.available} is downloaded and ready.',
      'installing' => 'Installing ${u.available}…',
      'failed' => u.error == 'offline'
          ? 'This phone is offline. It will look again the next time the app is in front.'
          : u.error != null && u.error!.contains('not signed by this app')
              ? 'This copy is a test build, signed differently from the release. Install the release from ${_host(u)} once, and it updates itself from then on.'
              : _notServing(u)
                  ? '${_host(u)} isn\'t serving updates yet.'
                  : 'Couldn\'t update: ${u.error ?? 'something went wrong'}',
      'disabled' => 'Updates are off in debug builds.',
      _ => 'Looks for a new version whenever the app is in front.',
    };

/// The same, short, for the row on Settings' list.
String updateSummary(UpdateState u) => switch (u.phase) {
      'upToDate' => 'Up to date',
      'available' || 'ready' => '${u.available} is available',
      'downloading' => 'Downloading ${u.available}',
      'installing' => 'Installing ${u.available}',
      'checking' => 'Checking…',
      'failed' => u.error == 'offline' ? 'Offline' : (_notServing(u) ? '${_host(u)} isn\'t serving updates yet' : 'Couldn\'t update'),
      'disabled' => 'Off in debug builds',
      _ => u.auto ? 'Automatic' : 'Automatic updates off',
    };

/// Settings › Updates: automatic updates, and checking for or installing one now.
List<Widget> _updates(BuildContext context, SettingsModel m) {
  final u = m.update;
  return [
    PaneSection(
      title: 'Updates',
      footer: bonedWhile(m.waiting('update'), Text(updateLine(u))),
      children: [
        bonedWhile(m.waiting('update'), SettingRow(
          icon: _icon(Lucide.download),
          label: 'Automatic updates',
          hint: Text('New versions from ${_host(u)}, downloaded and installed by the app.'),
          control: GlacierSwitch(
            checked: u.auto,
            ariaLabel: 'Automatic updates',
            onCheckedChange: (on) async {
              await Sms.instance.setAutoUpdate(on);
              m.refresh();
            },
          ),
        )),
        if (u.phase == 'downloading') SettingRowBox(child: GlacierProgressBar(value: (u.progress ?? 0) * 100, ariaLabel: 'Downloading the update')),
        if (u.phase == 'ready' && (!u.canInstall || u.error == 'needsPermission'))
          SettingRow(icon: _icon(LucideMore.settings), label: 'Allow installing updates', onPress: () => Sms.instance.allowInstalls()),
        if (const {'available', 'ready', 'failed'}.contains(u.phase) && u.available != null)
          SettingRow(icon: _icon(Lucide.rotateCcw), label: 'Update now', value: Text(u.available!), onPress: () => Sms.instance.updateInstall())
        else if (!const {'checking', 'downloading', 'installing', 'disabled'}.contains(u.phase))
          SettingRow(icon: _icon(Lucide.refreshCw), label: 'Check for updates', onPress: () => Sms.instance.updateCheck()),
      ],
    ),
  ];
}

// --- About ------------------------------------------------------------------------------------------------------------

/// Settings › Developer (Matt, 2026-11-13: "Maybe it would be good to include a developer setting with copying
/// errors and reporting"): the app's own log of what went wrong and how its picture messages went, to copy or to
/// send to whoever is helping. A phone that is not plugged into a computer has no other way to say.
List<Widget> _developer(BuildContext context, SettingsModel m) {
  final t = context.tokens;
  // The settings' own state: a search builds this page with no app around it.
  final app = m.app;
  // The newest first: what just happened is what is being looked for.
  final lines = m.devLines.reversed.toList();
  return [
    // Developer mode: Settings › API, and what else is for developers (Matt, 2026-11-17: "shows up when developer mode
    // is enabled").
    PaneSection(
      children: [
        SettingRow(
          icon: _icon(Lucide.braces),
          label: 'Developer mode',
          hint: const Tr('Shows Settings › API, Plugins in development below, and Settings › Plugins › In development.'),
          control: GlacierSwitch(checked: app.flag('dev_mode', fallback: false), onCheckedChange: (on) => app.setFlag('dev_mode', on), ariaLabel: 'Developer mode'),
        ),
        SettingRow(
          key: const ValueKey('clear-sync-cache'),
          icon: _icon(Lucide.refreshCw),
          label: 'Clear cache and resync',
          hint: const Tr('Choose a circle or all spaces. Watch incoming packets and slow frames while the app reloads.'),
          onPress: () => chooseSync(context),
        ),
      ],
    ),
    // Plugins you're making, loaded to try them here (lib/ui/market/dev_plugins.dart; Matt, 2026-11-20: "please add a
    // developer setting for users to be able to manually upload plugins for development testing"). None in an App
    // Store build.
    ...devPluginsPane(context, app),
    // How the app is got round (Matt, 2026-11-19: "work on a unified navigation across the whole app instead of it
    // changing navigations on every page ... give me a setting in developer settings to switch between the different
    // views"; lib/ui/nav_style.dart).
    PaneSection(
      title: 'Navigation',
      description: const Tr('How you get round the app. The two newer ways are the same on every page; the rail adds your circles down the left, as Discord and Slack have.'),
      children: [
        for (final n in NavStyle.values)
          SettingRow(
            key: ValueKey('nav-style-${n.name}'),
            icon: _icon(n.icon),
            label: '${n.label}${n == NavStyle.fallback ? ' (default)' : ''}',
            hint: Text(n.description),
            value: n == NavStyle.of(app) ? AppIcon(Lucide.check, size: 18, color: t.color('app-ink')) : null,
            onPress: () => app.set(NavStyle.pref, n.name),
          ),
      ],
    ),
    PaneSection(
      title: 'Report',
      description: const Tr('What this phone is, how picture messages stand, and the log below, as text.'),
      footer: const Tr('It holds no message\'s words, and anything that looks like a phone number is struck out. It leaves the phone only if you copy or share it.'),
      children: [
        SettingRow(
          icon: _icon(Lucide.copy),
          label: 'Copy the report',
          onPress: () async {
            await Clipboard.setData(ClipboardData(text: m.devReport));
            if (context.mounted) toast(context, 'Report copied');
          },
        ),
        SettingRow(
          icon: _icon(Lucide.send),
          label: 'Share the report',
          hint: const Tr('To an email, a note or another app.'),
          onPress: () => Sms.instance.shareText('Uplink report', m.devReport),
        ),
        SettingRow(
          icon: _icon(Lucide.trash2),
          label: 'Clear the log',
          onPress: lines.isEmpty
              ? null
              : () async {
                  await Sms.instance.devLogClear();
                  await m.refresh();
                  if (context.mounted) toast(context, 'Log cleared');
                },
        ),
      ],
    ),
    PaneSection(
      title: lines.isEmpty ? 'Log' : 'Log · ${lines.length} ${lines.length == 1 ? 'line' : 'lines'}, newest first',
      footer: const Tr('Errors, and each picture message: what it was made into, how large, and what the carrier answered. The last 300 lines are kept.'),
      children: [
        SettingRowBox(
          child: m.waiting('log')
              ? Boned(child: Text([for (var i = 0; i < 8; i++) boneWords(60, i)].join('\n'), style: TextStyle(fontFamily: 'JetBrains Mono Variable', fontSize: t.fontSize('xs'), height: 1.4)))
              : lines.isEmpty
              ? Text('Nothing has gone wrong that the app knows of.', style: TextStyle(fontSize: t.fontSize('sm'), color: t.color('app-ink-3')))
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (final line in lines.take(120))
                    Padding(
                      padding: EdgeInsets.only(bottom: t.space(2)),
                      child: Text(line, style: TextStyle(fontFamily: 'JetBrains Mono Variable', fontSize: t.fontSize('xs'), height: 1.4, color: t.color('app-ink-2'))),
                    ),
                ]),
        ),
      ],
    ),
  ];
}

/// How many taps on Version turn developer mode on, as Android's own build number does (Matt, 2026-11-20).
const devModeTaps = 12;
int _versionTaps = 0;
DateTime _lastVersionTap = DateTime.fromMillisecondsSinceEpoch(0);

/// The count of taps started again, for a test that taps quicker than two seconds after another's.
@visibleForTesting
void resetVersionTaps() {
  _versionTaps = 0;
  _lastVersionTap = DateTime.fromMillisecondsSinceEpoch(0);
}

/// A tap on Settings › About › Version. Taps more than two seconds apart start the count again; from the eighth on
/// a toast says how many are left, and the twelfth turns developer mode on, which shows Settings › Developer.
///
/// The first tap of a run also does what the row's arrow says it leads to (GMFB-146, kevin, Mac 0.13.39: "clicking on
/// the version in the settings should at the very least highlight the check for updates thing, if it isn't going to
/// do that we need to remove the arrow next to it"): where the row that checks for updates is on the same page (the
/// phone's About, with Updates under it), it is brought into view and lit; where it is not (a computer's Updates is a
/// page of its own), [check] looks for an update now and a toast says so. The taps after it only count.
void versionTapped(BuildContext context, AppState app, {DateTime? now, String updateRow = 'Check for updates', Future<void> Function()? check}) {
  // No developer mode in the App Store build (lib/store_build.dart), and no updates of its own: the version is only
  // the version, a row with no arrow.
  if (StoreBuild.on) return;
  final at = now ?? DateTime.now();
  if (at.difference(_lastVersionTap) > const Duration(seconds: 2)) _versionTaps = 0;
  _lastVersionTap = at;
  if (_versionTaps == 0) _showUpdates(context, updateRow, check);
  if (app.flag('dev_mode', fallback: false)) {
    _versionTaps = 0;
    toast(context, 'Developer mode is already on: Settings › Developer.');
    return;
  }
  _versionTaps++;
  final left = devModeTaps - _versionTaps;
  if (left <= 0) {
    _versionTaps = 0;
    app.setFlag('dev_mode', true);
    toast(context, 'Developer mode is on: Settings › Developer.', tone: GlacierToastTone.success);
  } else if (left <= 4) {
    toast(context, left == 1 ? 'One more tap to turn on developer mode.' : '$left more taps to turn on developer mode.');
  }
}

/// The row that checks for updates, [name], lit where it is on the page [context] is on; else an update looked for now.
void _showUpdates(BuildContext context, String name, Future<void> Function()? check) {
  final found = SettingsPaneScope.maybeOf(context)?.finder.find(name.t);
  if (found != null) {
    found.reveal(alignment: 0.5);
    return;
  }
  if (check == null) return;
  unawaited(check());
  toast(context, 'Looking for an update…'.t);
}

/// Settings › About: the version (tapped several times for developer mode), what's new, the docs, and how texts
/// and sealed messages travel.
List<Widget> _about(BuildContext context, SettingsModel m) {
  return [
    PaneSection(
      title: 'Uplink',
      // Nothing of Android's or of texts in the App Store build (lib/store_build.dart), which has neither.
      footer: StoreBuild.on ? null : const Tr('Your messages stay in Android\'s own message store, so they\'re all still there if you switch back to another app.'),
      children: [
        SettingRow(icon: _icon(Lucide.ghost), label: 'Version', value: Text(m.update.current.isEmpty ? appVersion : m.update.current), onPress: StoreBuild.on ? null : () => versionTapped(context, m.app, check: Sms.instance.updateCheck)),
        // The release notes again (lib/ui/whats_new.dart).
        if (!StoreBuild.on) SettingRow(icon: _icon(Lucide.sparkles), label: 'What\'s new', hint: const Tr('What the last update brought.'), onPress: () => showWhatsNew(context)),
        // No walkthrough to watch again: there is none since 2026-12-12 (Matt: "ship it with no walkthrough we don't
        // need a walkthrough at all"). Texts are turned on in Settings › Texts.
        // satellite.im/docs, in the browser.
        SettingRow(icon: _icon(Lucide.bookOpen), label: 'Help and docs', hint: const Tr('How everything works, step by step, at uplinkmessenger.com/docs.'), onPress: openDocs),
        // The privacy policy and the terms, which App Review asks an app with accounts and people's own words to show
        // (5.1.1, 1.2): in the App Store build, where About is the iPhone's too.
        if (StoreBuild.on) ...[
          SettingRow(icon: _icon(Lucide.shieldCheck), label: 'Privacy policy', hint: const Tr('What is sealed, what the server sees, and how to report and block, at uplinkmessenger.com/docs/privacy.'), onPress: () => openDocs('privacy')),
          SettingRow(icon: _icon(Lucide.fileText), label: 'Terms of use', hint: const Tr('What you agree to by using Uplink, at uplinkmessenger.com/docs/terms.'), onPress: () => openDocs('terms')),
        ],
        if (!StoreBuild.on)
        SettingRow(
          icon: _icon(Lucide.info),
          label: 'Texts and picture messages',
          hint: const Tr('SMS and MMS through your carrier. RCS and iMessage aren\'t available to apps other than Google\'s and Apple\'s own.'),
        ),
        SettingRow(
          icon: _icon(Lucide.lock),
          // Since accounts, friends and circles, the relay at satellite.im carries sealed messages: said as it is.
          label: 'Sealed, end to end',
          hint: Text(sealedWords(Net.instance.hubUrl)),
        ),
      ],
    ),
    aboutLicences(),
  ];
}

/// Whose work the app draws with: on About, the phone's and a computer's (lib/desktop/ui/desk_settings.dart).
PaneSection aboutLicences() => PaneSection(title: 'Licences', children: [
      SettingRow(
        icon: _icon(LucideMore.smile),
        label: 'Emoji sets',
        hint: const Tr('Noto Color Emoji and Noto Emoji © Google (SIL OFL 1.1). Twemoji © Twitter and contributors (CC-BY 4.0). All emojis designed by OpenMoji, the open-source emoji and icon project (CC BY-SA 4.0).'),
      ),
      SettingRow(icon: _icon(Lucide.info), label: 'Icons', hint: const Tr('Lucide (ISC licence).')),
    ]);

extension on String {
  String ifEmptyThen(String other) => isEmpty ? other : this;
}
