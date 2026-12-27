/// The review queue: what
/// waits for review, what is being reviewed, what waits on its developer's changes and what was decided lately, each
/// with who sent it and what to look at first (a new plugin or an update, sent again after a note, what it can now do
/// that its listed version can't, an unverified or blocked developer), and the reports.
///
/// Plugins › Plugin settings › Admin. In production a Team Uplink wallet
/// delegates one visit to this device and signs each publication separately.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';
import 'dart:convert';


import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../common/boned.dart';
import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart';
import '../../market/market_api.dart';
import '../../net/net.dart' show Net;
import '../../wallet/wallet.dart';
import '../../wallet/chains.dart' show shortAddress;
import '../../market/market_models.dart';
import '../../market/market_state.dart';
import '../../l10n/words.dart';
import '../../me/me.dart' show MeError;
import '../../net/hub_carrier.dart' show NetSigner;
import '../../plugins/pack/pack.dart' show InstalledPlugins, isReviewKey, signRetirement;
import '../common/common.dart';
import '../plugins_page/plugin_art.dart';
import 'admin_sign_in.dart' show AdminSignIn;
import 'market_forms.dart';
import 'people_reports_page.dart';
import 'reports_page.dart';
import 'review_item.dart';

/// The second line of a queue's row: new or an update (from the version listed), then what to look at first.
String reviewRowHint(ReviewRow r, {String? current}) => [
      r.isUpdate ? (current == null ? 'Update' : 'Update from $current') : 'New plugin',
      if (r.again) 'sent again after changes',
      if (r.newPermissions.isNotEmpty) 'can now: ${r.newPermissions.join(', ')}',
      if (!r.verified) 'developer not verified',
      if (r.blocked) 'developer blocked',
    ].join(' · ');

/// The queue's page: its submissions in groups by where they stand, each opening its review, and the reports.
class ReviewQueueScreen extends StatefulWidget {
  const ReviewQueueScreen({super.key, this.api, this.ask});

  /// The Marketplace: MarketState.instance.api where null, which is Uplink's own (MarketApi.live) in the app.
  final MarketApi? api;

  /// For a test: the relay's answers to the admin sign-in, in place of Me.admin.
  final Future<Map<String, dynamic>> Function(Map<String, Object?> what)? ask;

  @override
  State<ReviewQueueScreen> createState() => _ReviewQueueScreenState();
}

class _ReviewQueueScreenState extends State<ReviewQueueScreen> {
  late final MarketApi _api = widget.api ?? MarketState.instance.api;
  ReviewQueue? _queue;
  Timer? _poll;
  bool _loading = true;
  MarketError? _error;
  String _view = 'open', _query = '';

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    final reviewer = _api.reviewer;
    if (reviewer != null) {
      _poll = Timer.periodic(Duration(milliseconds: core.panelTiming().review), (_) => unawaited(reviewer.roster.refresh()));
    }
    unawaited(_read());
  }

  /// Route 14: the queue, or why not. The Marketplace's own row hears how many wait.
  Future<MarketError?> _read() async {
    if (mounted) {
      setState(() {
        _loading = true;
      });
    }
    MarketError? error;
    ReviewQueue? got;
    try {
      got = await _api.reviewQueue();
      MarketState.instance.reviewQueueRead(got.waiting);
    } on MarketError catch (e) {
      error = e;
    } catch (_) {
      error = const MarketError('unreachable', marketUnreachableWords);
    }
    if (mounted) {
      setState(() {
        _loading = false;
        _error = error;
        if (got != null) _queue = got;
        if (core.reviewClear(error?.code)) _queue = null;
      });
    }
    return error;
  }

  /// Signed in on the sign-in drawn here: the queue read again, and said under the fields if the relay still wants one.
  Future<void> _signedIn() async {
    final still = await _read();
    if (core.reviewRetry(still?.code)) throw MeError(still!.message);
  }

  core.ReviewEntry _entry(ReviewRow row) => (
    sid: row.sid, name: row.name, plugin: row.plugin, developer: row.developer,
    version: row.version, status: row.status, current: row.view.listing != null && row.view.revokedAt == null,
  );

  /// This device's review key in words: whether this build trusts its approvals.
  String _keyHint(NetSigner signer) {
    final key = base64Encode(signer.publicKey);
    final here = InstalledPlugins.instance;
    final trusted = isReviewKey(signer.publicKey, keys: here.reviewKeys, retired: here.retiredKeys);
    return '${key.substring(0, 12)}… · ${trusted ? 'trusted by this build' : 'not trusted by this build: its approvals wouldn\'t install'}';
  }

  Future<void> _copyKey(NetSigner signer) async {
    await copyWithFeedback(context, base64Encode(signer.publicKey), 'Key copied');
  }

  /// A retirement of this device's review key, signed by it and copied: kept offline, and sent only if the key is ever
  /// lost or taken (SPEC G.4). Nothing is sent from here.
  Future<void> _retire(NetSigner signer) async {
    final t = context.tokens;
    var go = false;
    await showChoices(context, title: 'Make a retirement for this key?', header: Padding(
      padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(2)),
      child: Text('Keep it offline. Sending it later makes every build stop trusting this key, for good.', key: const ValueKey('market-review-retire-words'), style: pageText(t, t.fontSize('md'), height: 1.4, color: t.color('app-ink-2'))),
    ), choices: [
      Choice('Make the retirement', Lucide.keyRound, () => go = true),
      Choice('Not now', Lucide.x, () {}),
    ]);
    if (!go || !mounted) return;
    final retirement = await signRetirement(signer);
    if (!mounted) return;
    await copyWithFeedback(context, jsonEncode(retirement.toJson()), 'Retirement copied: keep it somewhere safe');
  }

  // An item and reports live on separate routes above the queue. Remove
  // their contents too when the account changes or a roster check fails.
  Future<void> _openPage(Widget page) async {
    final reviewer = _api.reviewer;
    await push<void>(context, (_) => reviewer == null ? page : ListenableBuilder(
      listenable: Listenable.merge([Wallet.instance, Net.instance, reviewer.roster]),
      builder: (context, _) => reviewer.active && MarketState.instance.api.signer?.id == _api.signer?.id
          ? page : const GhostPage(title: 'Plugins', body: SizedBox.shrink()),
    ));
    if (mounted) unawaited(_read());
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final gap = SizedBox(height: t.space(5));
    final q = _queue;
    final error = _error;
    final children = <Widget>[];
    final wallet = _api.reviewer?.address;
    final team = wallet != null;
    if (team) {
      children.addAll([
        PaneSection(children: [
          SettingRow(
            icon: AppIcon(Lucide.shieldCheck, size: 20, color: t.color('app-accent')),
            label: 'Team Uplink',
            hint: Text('Monad testnet · ${shortAddress(wallet)}'),
            value: q == null ? null : Text('${q.waiting} to review'),
          ),
        ]),
        gap,
      ]);
    }
    if (error?.code == 'no_identity') {
      children.add(MarketBlock(key: const ValueKey('market-review-who'), words: error!.message, icon: Lucide.keyRound));
    } else if (core.reviewRetry(error?.code)) {
      children.add(KeyedSubtree(key: const ValueKey('market-review-signin'), child: AdminSignIn(ask: widget.ask, onDone: _signedIn)));
    } else if (error?.code == 'unreachable' && q == null) {
      children.add(MarketUnreachable(onRetry: () => unawaited(_read())));
    } else if (error != null && q == null) {
      children.add(MarketBlock(words: error.message));
    } else if (q == null) {
      children.add(PaneSection(title: 'Waiting', children: BonedRow.many(4, face: t.lenOf('1.85rem'), label: 26, hint: 34, value: 8, press: true)));
    } else {
      final result = core.reviewList(open: q.open.map(_entry).toList(), recent: q.recent.map(_entry).toList(), query: _query);
      final versions = {
        if (MarketState.instance.catalog case final catalog?) for (final item in catalog.plugins) item.id: item.version,
        for (final item in result.versions) item.plugin: item.version,
      };
      final byId = {for (final item in [...q.recent, ...q.open]) item.sid: item};
      List<ReviewRow> rows(List<String> ids) => [for (final id in ids) byId[id]!];
      Widget row(ReviewRow r, {bool decided = false}) {
        final name = r.name.ifEmpty(r.plugin);
        final author = '@${r.developer ?? '?'}';
        final hints = [
          if (team) author,
          if (decided) submissionStatusWords(r.view),
          reviewRowHint(r, current: versions[r.plugin]),
        ];
        return SettingRow(
          key: ValueKey('market-review-${r.sid}'),
          icon: PluginTile(plugin: MarketFace.of(r.view), size: t.lenOf('1.85rem')),
          label: team ? '$name ${r.version}' : '$name ${r.version} · $author',
          hint: Text(hints.join(' · ')),
          value: Text(marketDate(decided ? r.view.updatedAt : r.view.submittedAt)),
          onPress: () => unawaited(_openPage(ReviewItemScreen(r.sid, api: _api, ask: widget.ask))),
        );
      }

      if (team) {
        children.addAll([
          GlacierSegmentedControl(
            ariaLabel: 'Review submissions', fullWidth: true, value: _view,
            onValueChange: (view) => setState(() => _view = view),
            options: [
              GlacierSegmentedOption(value: 'open', label: Text('Open · ${q.open.length}')),
              const GlacierSegmentedOption(value: 'recent', label: Text('Decided')),
              GlacierSegmentedOption(value: 'reports', label: Text('Reports · ${q.reports}')),
            ],
          ),
          if (_view != 'reports') ...[
            SizedBox(height: t.space(3)),
            GlacierSearchField(
              key: const ValueKey('market-review-search'), value: _query, placeholder: 'Search plugins or developers',
              onValueChange: (text) => setState(() => _query = text),
            ),
          ],
          gap,
        ]);
      }
      final query = core.authorText(_query);
      final recent = rows(result.recent);
      final groups = [
        ('Waiting', rows(result.waiting)),
        ('In review', rows(result.reviewing)),
        (team ? 'Changes requested' : 'Changes asked for', rows(result.requested)),
      ];
      final view = core.reviewQueueView(
        team: team, view: _view, groups: [for (final g in groups) g.$2.isNotEmpty], recent: recent.isNotEmpty,
        trusted: team && _view == 'reports' && isReviewKey(_api.signer!.publicKey),
      );
      if (view.empty) {
        children.addAll([MarketBlock(key: const ValueKey('market-review-empty'),
          words: query.isNotEmpty ? 'No matching submissions.' : _view == 'open' ? 'All caught up. New submissions will appear here.' : 'No recent decisions.',
          icon: query.isEmpty ? Lucide.circleCheck : Lucide.search), gap]);
      } else if (!team && q.open.isEmpty) {
        children.addAll([PaneSection(children: [SettingRow(key: const ValueKey('market-review-empty'), icon: const AppIcon(Lucide.circleCheck, size: 18), label: 'Nothing waits for review.')]), gap]);
      }
      if (_view == 'open') {
        for (final (title, rows) in groups) {
          if (rows.isEmpty) continue;
          children.addAll([PaneSection(title: team ? '$title · ${rows.length}' : title, children: [for (final r in rows) row(r)]), gap]);
        }
      }
      if (view.reports) {
        children.addAll([
          PaneSection(children: [
            SettingRow(key: const ValueKey('market-review-reports'), icon: const AppIcon(Lucide.flag, size: 18), label: 'Reports · ${q.reports} open', onPress: () => unawaited(_openPage(ReportsScreen(api: _api, ask: widget.ask)))),
            // Reports of people and messages (GMFB-40), sealed to this device's key.
            if (view.people) SettingRow(key: const ValueKey('market-review-people-reports'), icon: const AppIcon(Lucide.userRound, size: 18), label: 'Reports of people · ${q.abuse} open', onPress: () => unawaited(_openPage(PeopleReportsScreen(api: _api, ask: widget.ask)))),
          ]),
          gap,
        ]);
      }
      if (view.decided) children.addAll([PaneSection(title: 'Decided lately', children: [for (final r in recent) row(r, decided: true)]), gap]);
      if (error != null) children.insertAll(0, [PaneSection(children: [SettingRow(icon: const AppIcon(Lucide.globe, size: 18), label: error.message)]), gap]);
    }
    // The key this device signs approvals with, and its retirement, made to keep (where Settings › Admin had them).
    final signer = _api.signer;
    if (signer != null && !team) {
      children.add(PaneSection(key: const ValueKey('market-review-key-section'), children: [
        SettingRow(key: const ValueKey('market-review-key'), icon: const AppIcon(Lucide.keyRound, size: 18), label: 'This device\'s review key', hint: Text(_keyHint(signer)), onPress: () => unawaited(_copyKey(signer))),
        SettingRow(key: const ValueKey('market-review-retire'), icon: const AppIcon(Lucide.archive, size: 18), label: 'Make a retirement for this key', hint: const Tr('Signed by this key, copied to keep offline. Nothing is sent.'), onPress: () => unawaited(_retire(signer))),
      ]));
    }
    return GhostPage(
      key: const ValueKey('market-review'),
      title: team ? 'Admin' : 'Review queue',
      titleWidget: SettingsTitle(team ? 'Admin'.t : 'Review queue'.t), rule: true,
      actions: [IconTap(key: const ValueKey('market-review-refresh'), icon: Lucide.refreshCw, label: 'Refresh', onPressed: _loading ? null : () => unawaited(_read()))],
      body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 800), child: ListView(
        padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(8) + MediaQuery.paddingOf(context).bottom),
        children: children,
      ))),
    );
  }
}
