import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import '../common/slider_track.dart';

import '../common/boned.dart';
import '../../art/app_icon.dart';
import '../../circles/circles.dart' hide roomHashOf;
import '../../circles/relay_offers.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../net/net.dart';
import '../../platform_info.dart';
import '../../relay_host/hosting.dart';
import '../../relay_host/limits.dart';
import '../../relay_host/relay_stats.dart';
import '../../relay_host/words.dart';
import '../circles/local_relay_switch.dart';
import '../circles/new_circle.dart' show circlePeople;
import '../shell/nav_bar.dart' show HoverTip;
import '../common/common.dart';
import 'relay_host_section.dart';
import 'remote_relay_ui.dart';
import 'uplink_relay_section.dart';

/// Settings › Host Relay (docs/network/circle-relays.md, section 1): in place of Settings › Routes ›
/// Host a relay on this device, on the Mac, Windows, Linux and Android (never an iPhone or a browser, which make no
/// relay host). Circle switches start a local relay with defaults. Custom setup opens [HostRelayWizard].
/// [HostRelayDashboard] shows each circle's usage, never a member's address.
List<Widget> hostRelayPage(BuildContext context, Object? _) {
  final host = Net.instance.relayHost;
  if (host == null) return const [];
  return [HostRelayPane(host: host), if (UplinkRelaySection.shownFor(host)) UplinkRelaySection(host: host), const RemoteRelaysSection()];
}

/// Settings' line under Host Relay: off, not set up, or how it stands.
String hostRelaySummary(RelayHosting? host) {
  if (host == null) return '';
  final n = host.circlesChosen.length;
  final summary = core.hostingSummary(
    configured: host.setUp, on: host.on, running: host.state == HostState.up,
    circlesOnly: host.circlesOnly, chosen: n != 0,
  );
  return switch (summary) {
    core.HostingSummary.setup => 'Not set up'.t,
    core.HostingSummary.off => 'Off'.t,
    core.HostingSummary.paused => 'Paused'.t,
    core.HostingSummary.state => hostStateWords(host).t,
    core.HostingSummary.running => n == 0 ? 'Running'.t : n == 1 ? 'Running · 1 circle'.t : 'Running · {n} circles'.tf({'n': n}),
  };
}

/// The circles this device is in, as the wizard and the dashboard list them.
List<HostCircle> hostCirclesNow() => [
      for (final c in Circles.instance.all)
        () {
          final people = circlePeople(c);
          final index = core.pageFirst([for (final p in people) p.owner]);
          final owner = index == null ? null : people[index];
          return HostCircle(
            room: roomHashOf(c.room),
            name: c.name,
            members: people.length,
            owner: owner?.name ?? '',
            mine: owner?.me ?? c.mine,
            rooms: RelayOffers.roomsOf(c),
          );
        }(),
    ];

core.HostingSelection _selection(List<HostCircle> circles, Set<String> chosen, {Iterable<String> declined = const [], Set<String>? before}) =>
    core.hostingSelection(
      rooms: [for (final c in circles) c.room],
      chosen: chosen.toList(),
      declined: declined.toList(),
      before: (before ?? chosen).toList(),
    );

core.HostingDriveChoice? _driveChoice(List<DriveChoice> drives, HostLimits limits, {bool initial = false, bool dashboard = false}) =>
    core.hostingDrive(
      drives: [for (final d in drives) (mount: d.mount, path: d.path, total: d.total, free: d.free, own: d.own, kept: d.kept)],
      path: limits.drive,
      disk: limits.disk,
      initial: initial,
      dashboard: dashboard,
    );

DriveChoice? _activeDrive(List<DriveChoice>? drives, HostLimits limits, {bool dashboard = false}) {
  if (drives == null) return null;
  final choice = _driveChoice(drives, limits, dashboard: dashboard);
  return choice == null ? null : drives[choice.index];
}

/// The page: quick switches, custom setup or the dashboard, once its limits are read.
class HostRelayPane extends StatefulWidget {
  const HostRelayPane({super.key, required this.host, this.circles = hostCirclesNow, this.now, this.offers, this.standalone = false});
  final ManagedRelay host;
  /// Uplink Relay has the saved circle names but no account to sign new offers.
  final bool standalone;

  /// What puts the host's choice of circles into the circles; the app's own unless a test gives one.
  final RelayOffers? offers;

  /// The circles listed; the device's own unless a test gives others.
  final List<HostCircle> Function() circles;

  /// The clock the dashboard's times are told by (a test's own).
  final DateTime Function()? now;

  @override
  State<HostRelayPane> createState() => _HostRelayPaneState();
}

class _HostRelayPaneState extends State<HostRelayPane> {
  bool _read = false, _again = false, _initialSetup = false;

  core.HostingPane _pane(List<HostCircle> circles) => core.hostingPane(
        configured: widget.host.setUp,
        local: widget.host is RelayHosting,
        standalone: widget.standalone,
        remote: widget.host.remote,
        circles: circles.isNotEmpty,
        again: _again,
        initial: _initialSetup,
      );

  @override
  void initState() {
    super.initState();
    void ready() {
      if (!mounted) return;
      setState(() {
        _read = true;
        // setLimits notifies before the pass phrase is saved. Keep the initial
        // wizard in place until all its steps succeed, including a retry.
        _initialSetup = _pane(widget.circles()).firstSetup;
      });
    }

    unawaited(widget.host.loadLimits().then((_) => ready(), onError: (Object _) => ready()));
  }

  @override
  Widget build(BuildContext context) {
    if (!_read) {
      return Boned(
        label: 'Loading…',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (i, n) in const [4, 3, 3].indexed) ...[
            if (i > 0) SizedBox(height: context.tokens.space(5)),
            PaneSection(title: boneWords(22, i), children: BonedRow.many(n, icon: const AppIcon(Lucide.hardDrive, size: 18), label: 22, hint: 60)),
          ],
        ]),
      );
    }
    final offers = widget.offers ?? RelayOffers.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([widget.host, offers.circles, offers.switching]),
      builder: (context, _) {
        final host = widget.host;
        final circles = widget.circles();
        final pane = _pane(circles);
        if (host is SharedWithUplinkRelay && (host as SharedWithUplinkRelay).mayHandOver) (host as SharedWithUplinkRelay).noteCircles(circles);
        // Local choices sync from their action and the app's watcher, even if this page closes.
        if (pane.sync) Future.microtask(() => offers.sync(host)).ignore();
        if (widget.standalone) {
          final choices = _selection(circles, host.circlesChosen);
          host.circleRooms({for (final i in choices.chosen) circles[i].room: circles[i].rooms});
        }
        if (pane.page == core.HostingPage.quick && host is RelayHosting) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            _localCircles(context, host, offers, circles),
            SizedBox(height: context.tokens.space(5)),
            PaneSection(children: [
              SettingRow(
                key: const ValueKey('host-custom-setup'),
                icon: const AppIcon(Lucide.slidersHorizontal, size: 18),
                label: 'Custom setup',
                hint: const Tr('Choose a drive, set limits or add a pass phrase before starting.'),
                onPress: () => setState(() => _again = true),
              ),
            ]),
          ]);
        }
        if (pane.page == core.HostingPage.wizard) {
          return HostRelayWizard(
            key: const ValueKey('host-wizard'),
            host: host,
            circles: circles,
            start: host.limits,
            onDone: () => setState(() => _initialSetup = _again = false),
            onCancel: _again ? () => setState(() => _again = false) : null,
          );
        }
        return HostRelayDashboard(
          key: const ValueKey('host-dashboard'),
          host: host,
          circles: circles,
          offers: widget.standalone ? null : offers,
          now: widget.now,
          stateOf: (room) => offers.stateOf(host, room),
          onSetUpAgain: () => setState(() => _again = true),
        );
      },
    );
  }
}

/// Keep the circles in the same order as switches change. A single budget is
/// divided among them. The numbers below each selection are its own usage.
Widget _localCircles(BuildContext context, RelayHosting host, RelayOffers offers, List<HostCircle> circles, {RelayStats? stats}) {
  final chosen = host.circlesChosen;
  final first = stats == null;
  final paused = core.inspectionHost(on: host.on, selected: chosen.isNotEmpty, public: host.limits?.public ?? false).paused;
  final selection = _selection(circles, chosen).chosen.toSet();
  return PaneSection(
    title: first ? 'Host a relay on this device'.t : 'Circles',
    description: Text(first
        ? 'Help your circles deliver messages and store encrypted files. {limits}'.tf({'limits': quickRelayHint(host.phone)})
        : paused ? 'Resume the relay to serve the selected circles.'.t : 'These circles share one relay and its limits. Turn a circle off to withdraw your offer.'.t),
    footer: first ? const Tr('Owners and admins can start right away. Other members need approval from a circle admin.') : null,
    children: [
      for (final (index, c) in circles.indexed)
        SettingRow(
          key: ValueKey('host-dash-circle-${_short(c.room)}'),
          icon: AppIcon(selection.contains(index) ? Lucide.hardDrive : Lucide.users, size: 18),
          label: c.name,
          hint: Text(selection.contains(index)
              ? [
                  localRelayStatus(host, offers.stateOf(host, c.room)),
                  if (stats != null && (stats.trafficOf(c.rooms) > 0 || stats.diskOf(c.rooms) > 0))
                    '{traffic} this month · {disk} kept'.tf({'traffic': sizeWords(stats.trafficOf(c.rooms)), 'disk': sizeWords(stats.diskOf(c.rooms))}),
                ].join(' · ')
              : _circleLine(c)),
          control: localRelaySwitch(context, host: host, offers: offers, room: c.room, name: c.name),
        ),
      if (circles.isEmpty) const SettingRow(label: 'Join a circle to offer your relay.'),
    ],
  );
}

// --- sizes, rates and what they hold -------------------------------------------------------------------------------

/// Decimal sizes are used throughout the dashboard. Public storage is reported in binary units.
String sizeWords(int bytes, {bool binary = false}) {
  final size = core.hostingAmount(bytes, binary);
  final value = size.decimals == 0 ? size.value.toInt().toString() : size.value.toStringAsFixed(size.decimals);
  return '$value ${const ['B', 'KB', 'MB', 'GB', 'TB'][size.unit]}';
}

String rateWords(int bytesASecond) => '${sizeWords(bytesASecond)}/s';

String _holds(core.HostingStorage storage) =>
    'About a month of history for {n} circles, and {files} of their files.'.tf({'n': storage.circles, 'files': sizeWords(storage.files)});

String holdsWords(HostLimits limits) => _holds(core.hostingStorage(limits.disk, limits.disk));

String _carries(core.HostingSpeed? speed) {
  if (speed == null) return 'As much as your connection carries.'.t;
  final time = switch (speed.unit) {
    core.HostingUnit.seconds => '{n} seconds'.tf({'n': speed.time}),
    core.HostingUnit.minutes => '{n} minutes'.tf({'n': speed.time}),
    _ => '{n} hours'.tf({'n': speed.time}),
  };
  return 'About {members} members chatting, or one 1 GB file in {time}.'.tf({'members': speed.members, 'time': time});
}

String _rateChoice(int r) => r == 0 ? 'Unlimited'.t : rateWords(r);
String _monthChoice(int m) => m == 0 ? 'No cap'.t : sizeWords(m);

// --- the wizard ----------------------------------------------------------------------------------------------------

/// Settings › Host Relay's wizard: five steps, each one screen, back and next. What it is; storage; traffic; circles;
/// ready, with a pass phrase and Start relay. Opened again from the dashboard ([start] the limits it had).
class HostRelayWizard extends StatefulWidget {
  const HostRelayWizard({super.key, required this.host, required this.circles, this.start, this.onDone, this.onCancel, this.step = 0});
  final ManagedRelay host;
  final List<HostCircle> circles;
  final HostLimits? start;
  final VoidCallback? onDone, onCancel;

  /// The step it opens on (a test's pictures of each).
  final int step;

  @override
  State<HostRelayWizard> createState() => _HostRelayWizardState();
}

class _HostRelayWizardState extends State<HostRelayWizard> {
  late int _step = widget.step;
  core.HostingWizard get _wizard => core.hostingWizard(
        step: _step, on: widget.host.on, remote: widget.host.remote, busy: _busy,
        phone: widget.host.phone, android: PlatformInfo.isAndroid,
      );
  late HostLimits _limits = widget.start ?? HostLimits(disk: _wizard.defaultDisk, wifiOnly: _wizard.wifiOnly);
  late final Set<String> _chosen = {...widget.host.circlesChosen};
  final _pass = TextEditingController();
  List<DriveChoice>? _drives;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(widget.host.drives().then((d) {
      if (!mounted) return;
      setState(() {
        _drives = d;
        // The drive it had, or the app's own; the disk given brought within what is free there.
        _limits = _fitTo(d, _limits);
      });
    }, onError: (Object _) {
      if (mounted) setState(() => _drives = const []);
    }));
  }

  @override
  void dispose() {
    _pass.dispose();
    super.dispose();
  }

  HostLimits _fitTo(List<DriveChoice> drives, HostLimits limits) {
    final selection = _driveChoice(drives, limits, initial: true);
    return selection == null ? limits : limits.copyWith(drive: selection.path, disk: selection.disk);
  }

  Future<void> _finish() async {
    if (!_wizard.canFinish) return;
    setState(() => _busy = true);
    final host = widget.host;
    core.HostingSave? after;
    String? phrase, problem;
    while (true) {
      if (!mounted) return;
      final action = core.hostingSave(after: after, failed: problem != null, phrase: phrase != null, on: host.on);
      after = action;
      switch (action) {
        case core.HostingSave.limits:
          problem = await host.setLimits(_limits);
          if (mounted && problem == null) phrase = core.routePhrase(_pass.text);
        case core.HostingSave.phrase:
          try {
            await host.setPass(phrase!);
          } catch (_) {
            problem = host.problem ?? 'Could not save the relay pass phrase. Check storage permissions and retry.';
          }
        case core.HostingSave.circles:
          final selection = _selection(widget.circles, _chosen, before: host.circlesChosen);
          for (final change in selection.changes) {
            final c = widget.circles[change.index];
            host.chooseCircle(c.room, change.on, name: c.name);
          }
        case core.HostingSave.start:
          await host.setOn(true);
        case core.HostingSave.failed:
          setState(() => _busy = false);
          return toast(context, problem!, tone: GlacierToastTone.danger);
        case core.HostingSave.done:
          setState(() => _busy = false);
          toast(context, host.state == HostState.up ? 'Your circle relay is running'.t : host.problem ?? 'It couldn\'t start'.t, tone: host.state == HostState.up ? GlacierToastTone.neutral : GlacierToastTone.danger);
          widget.onDone?.call();
          return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final titles = ['What a circle relay is', 'Storage', 'Traffic', 'Circles', 'Ready'];
    final wizard = _wizard;
    final back = wizard.back, next = wizard.next;
    final body = switch (wizard.step) {
      0 => _what(context),
      1 => _storage(context),
      2 => _traffic(context),
      3 => _circles(context),
      _ => _ready(context),
    };
    return Column(
      key: ValueKey('host-step-$_step'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _StepHead(step: wizard.step, of: wizard.count, title: titles[wizard.step]),
        SizedBox(height: t.space(4)),
        ...body.expand((w) => [w, SizedBox(height: t.space(5))]),
        _StepNav(
          back: back == null ? widget.onCancel : () => setState(() => _step = back),
          backLabel: back == null ? 'Cancel' : 'Back',
          next: next != null ? () => setState(() => _step = next) : (wizard.canFinish ? _finish : null),
          nextLabel: next != null ? 'Next' : (wizard.start ? 'Start relay' : 'Save'),
          strong: wizard.start,
        ),
      ],
    );
  }

  Widget _icon(LucideIcon i) => AppIcon(i, size: 18);

  List<Widget> _what(BuildContext context) => [
        PaneSection(
          title: 'What it does for your circles',
          description: const Tr('Your computer becomes a relay for the circles you choose, beside Uplink\'s own.'),
          children: [
            SettingRow(icon: _icon(Lucide.history), label: 'Keeps their history', hint: const Tr('A month of each circle\'s chats, so members who were away catch up.')),
            SettingRow(icon: _icon(Lucide.send), label: 'Carries their messages and files', hint: const Tr('DMs between members too, and it carries on when Uplink\'s relays are down.')),
            SettingRow(icon: _icon(Lucide.hardDrive), label: 'Adds room to their Files spaces', hint: const Tr('Members keep using the space as now; it simply holds more.')),
            SettingRow(icon: _icon(Lucide.shield), label: 'Hides members\' addresses', hint: const Tr('It passes connections on for other members, so no one sees another\'s IP address.')),
          ],
        ),
        PaneSection(
          title: 'What it costs you',
          children: [
            SettingRow(icon: _icon(Lucide.database), label: 'The disk space you give it', hint: const Tr('Never more than you choose. Pause it, and the space stays yours.')),
            SettingRow(icon: _icon(Lucide.activity), label: 'Upload and download', hint: const Tr('Capped per second and per month, as you choose.')),
            SettingRow(icon: _icon(Lucide.laptop), label: 'This device kept on', hint: const Tr('It runs while Uplink is open. The circle carries on without it.')),
          ],
        ),
        PaneSection(
          title: 'What you can and can\'t see',
          children: [
            SettingRow(icon: _icon(Lucide.lock), label: 'Nothing anyone says', hint: const Tr('Everything it carries is sealed on the sender\'s device.')),
            SettingRow(icon: _icon(Lucide.eyeOff), label: 'No one\'s address', hint: const Tr('You never see a member\'s IP address, and they never see yours.')),
            SettingRow(icon: _icon(Lucide.gauge), label: 'Only how much each circle uses', hint: const Tr('Its share of traffic and storage, never who sent what.')),
          ],
        ),
      ];

  List<Widget> _storage(BuildContext context) {
    final drives = _drives;
    final at = _activeDrive(drives, _limits);
    return [
      if (drives != null && drives.length > 1)
        PaneSection(
          title: 'Drive',
          children: [
            for (final (i, d) in drives.indexed)
              SettingRow(
                key: ValueKey('host-drive-$i'),
                icon: _icon(Lucide.hardDrive),
                label: d.own ? '{drive} (this app\'s)'.tf({'drive': d.mount}) : d.mount,
                hint: Text('{free} free of {total}'.tf({'free': sizeWords(d.free), 'total': sizeWords(d.total)})),
                control: Pick(checked: identical(d, at), label: d.mount, onPress: () => setState(() => _limits = _fitTo([d], _limits))),
              ),
          ],
        ),
      bonedWhile(drives == null, label: 'Loading…', HostDiskBox(limits: _limits, drive: at, onChanged: (l) => setState(() => _limits = l), phone: widget.host.phone)),
    ];
  }

  List<Widget> _traffic(BuildContext context) => [HostTrafficBox(limits: _limits, onChanged: (l) => setState(() => _limits = l), phone: _wizard.wifiOnly)];

  List<Widget> _circles(BuildContext context) {
    final circles = widget.circles;
    final plan = core.inspectionHost(on: widget.host.on, selected: _chosen.isNotEmpty, public: _limits.public);
    final selection = _selection(circles, _chosen).chosen.toSet();
    return [
      PaneSection(
        title: 'Offer it to',
        description: const Tr('Each circle\'s owner or an admin accepts it before members use it. Offers go out once you start the relay.'),
        footer: circles.isEmpty ? null : Text(_chosen.isEmpty ? 'None chosen yet: you can offer it later from the dashboard.'.t : 'Waiting to be offered: {n}'.tf({'n': _chosen.length})),
        children: [
          if (circles.isEmpty) SettingRow(icon: _icon(Lucide.users), label: 'You aren\'t in any circles yet', hint: const Tr('Join or make one, then offer it your relay.')),
          for (final (index, c) in circles.indexed)
            SettingRow(
              key: ValueKey('host-circle-${_short(c.room)}'),
              icon: _icon(Lucide.users),
              label: c.name,
              hint: Text(_circleLine(c)),
              control: GlacierSwitch(checked: selection.contains(index), ariaLabel: c.name, onCheckedChange: (on) => setState(() => on ? _chosen.add(c.room) : _chosen.remove(c.room))),
            ),
        ],
      ),
      if (plan.shares) HostSharesBox(limits: _limits, circles: [for (final i in selection) circles[i]], onChanged: (l) => setState(() => _limits = l)),
      PaneSection(children: [directWhenDownRow(_limits.directWhenDown, (v) => setState(() => _limits = _limits.copyWith(directWhenDown: v)))]),
    ];
  }

  List<Widget> _ready(BuildContext context) {
    final t = context.tokens;
    final l = _limits;
    final drive = _activeDrive(_drives, l);
    final chosen = [for (final i in _selection(widget.circles, _chosen).chosen) widget.circles[i].name];
    return [
      PaneSection(
        title: 'Your choices',
        children: [
          SettingRow(key: const ValueKey('host-ready-disk'), icon: _icon(Lucide.database), label: 'Storage', value: Text(sizeWords(l.disk)), hint: Text(drive == null ? holdsWords(l) : '{size} on {drive}'.tf({'size': sizeWords(l.disk), 'drive': drive.mount}))),
          SettingRow(icon: _icon(Lucide.arrowUp), label: 'Upload', value: Text(_rateChoice(l.up))),
          SettingRow(icon: _icon(Lucide.arrowDown), label: 'Download', value: Text(_rateChoice(l.down))),
          SettingRow(icon: _icon(Lucide.calendarDays), label: 'Each month', value: Text(_monthChoice(l.month)), hint: l.month == 0 ? null : Text('Starts again on day {n}'.tf({'n': l.resetDay}))),
          SettingRow(icon: _icon(Lucide.wifi), label: 'Only on Wi-Fi or Ethernet', value: Text(l.wifiOnly ? 'On'.t : 'Off'.t)),
          SettingRow(icon: _icon(Lucide.users), label: 'Circles', value: Text('${chosen.length}'), hint: chosen.isEmpty ? const Tr('None yet') : Text(chosen.join(', '))),
        ],
      ),
      if (_wizard.pass)
      PaneSection(
        title: 'Pass phrase',
        description: const Tr('Optional. Only those you give it to can use your relay directly; your circles reach it either way.'),
        children: [
          SettingRowBox(
            child: GlacierInput(key: const ValueKey('host-wizard-pass'), controller: _pass, type: GlacierInputType.password, placeholder: 'A long pass phrase'.t, ariaLabel: 'The relay\'s pass phrase'.t, autoCorrect: false, size: GlacierFieldSize.md),
          ),
        ],
      ),
      Padding(
        padding: EdgeInsets.symmetric(horizontal: t.space(2)),
        child: Tr('It starts at once, and opens its dashboard: everything it does, and every limit, is there.', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
      ),
    ];
  }
}

String _circleLine(HostCircle c) {
  final members = c.members == 1 ? '1 member'.t : '{n} members'.tf({'n': c.members});
  if (c.mine) return '$members · ${'Yours'.t}';
  if (c.owner.isEmpty) return members;
  return '$members · ${'Owned by {name}'.tf({'name': ownWords(c.owner)})}';
}

/// "Step 2 of 5", the step's title, and five marks, the steps done and this one filled.
class _StepHead extends StatelessWidget {
  const _StepHead({required this.step, required this.of, required this.title});
  final int step, of;
  final String title;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final titleSize = t.fontSize('2xl');
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: t.space(2)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text('Step {n} of {all}'.tf({'n': step + 1, 'all': of}), key: const ValueKey('host-step-count'), style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color('app-ink-3'))),
        SizedBox(height: t.space(1)),
        Text(title.t, style: pageText(t, titleSize, weight: 'semibold', height: 1.15, tracking: t.len('app-tracking-title', em: titleSize))),
        SizedBox(height: t.space(3)),
        Row(children: [
          for (var i = 0; i < of; i++) ...[
            if (i > 0) SizedBox(width: t.space(1)),
            Expanded(
              child: Container(height: 4, decoration: BoxDecoration(color: i <= step ? t.color('app-ink') : t.color('app-paper-3'), borderRadius: BorderRadius.circular(2))),
            ),
          ],
        ]),
      ]),
    );
  }
}

/// Back and next at the foot of a step: back a quiet button, next a button in ink.
class _StepNav extends StatelessWidget {
  const _StepNav({required this.back, required this.backLabel, required this.next, required this.nextLabel, this.strong = false});
  final VoidCallback? back, next;
  final String backLabel, nextLabel;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: t.space(2)),
      child: Row(children: [
        if (back != null) InkButton(key: const ValueKey('host-back'), label: backLabel, onPressed: back, quiet: true),
        const Spacer(),
        InkButton(key: const ValueKey('host-next'), label: nextLabel, onPressed: next, icon: strong ? Lucide.play : null),
      ]),
    );
  }
}

/// A button in the look's ink (Graphite's accent: white on dark, black on light), the paper's colour on it.
class InkButton extends StatelessWidget {
  const InkButton({super.key, required this.label, required this.onPressed, this.icon, this.quiet = false});
  final String label;
  final VoidCallback? onPressed;
  final LucideIcon? icon;

  /// On the page's paper with a line round it, for the lesser of two.
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = t.color('app-ink'), paper = t.color('app-paper');
    final off = onPressed == null;
    return GlacierPressable(
      onPressed: onPressed,
      builder: (context, state) => GlacierFocusRing(
        visible: state.focused,
        radius: t.radius('md'),
        child: AnimatedOpacity(
          duration: t.duration('glacier-duration-fast'),
          opacity: off ? 0.45 : state.buttonOpacity(),
          child: Container(
            constraints: BoxConstraints(minHeight: t.space(10)),
            padding: EdgeInsets.symmetric(horizontal: t.space(4)),
            decoration: BoxDecoration(
              color: quiet ? t.color('app-paper-2') : ink,
              borderRadius: BorderRadius.circular(t.radius('md')),
              border: quiet ? Border.all(color: t.color('glacier-border-subtle'), width: t.len('glacier-hairline')) : null,
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[AppIcon(icon!, size: 16, color: quiet ? ink : paper), SizedBox(width: t.space(2))],
              Text(label.t, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: quiet ? ink : paper)),
            ]),
          ),
        ),
      ),
    );
  }
}

// --- the limits' boxes, the wizard's and the dashboard's -----------------------------------------------------------

/// How much disk the relay may use: a slider from 1 GB to all that is free on [drive] (and what it keeps there), in steps, and what that
/// holds. Re-checked while it runs: within 5% of full it takes no new files.
class HostDiskBox extends StatelessWidget {
  const HostDiskBox({super.key, required this.limits, required this.onChanged, this.drive, this.phone = false});
  final HostLimits limits;
  final ValueChanged<HostLimits> onChanged;
  final DriveChoice? drive;
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final storage = core.hostingStorage(limits.disk, drive?.most);
    final most = storage.most, steps = storage.steps, at = storage.position;
    return PaneSection(
      title: 'Storage',
      description: Text(phone ? 'It keeps everything in Uplink\'s own files on this phone.'.t : (drive == null ? 'How much of this drive it may use.'.t : '{free} free on {drive}.'.tf({'free': sizeWords(drive!.free), 'drive': drive!.mount}))),
      footer: const Tr('If the drive gets within 5% of full, it stops taking new files and says so.'),
      children: [
        SettingRowBox(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(sizeWords(steps[at]), key: const ValueKey('host-disk-value'), style: pageText(t, t.fontSize('2xl'), weight: 'semibold')),
              const Spacer(),
              Text('of {most}'.tf({'most': sizeWords(most)}), style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
            ]),
            SizedBox(height: t.space(2)),
            StepSlider(key: const ValueKey('host-disk'), steps: steps.length, at: at, label: 'Storage for the relay'.t, valueOf: (i) => sizeWords(steps[i]), onChanged: (i) => onChanged(limits.copyWith(disk: steps[i]))),
            SizedBox(height: t.space(2)),
            Text(_holds(storage), key: const ValueKey('host-disk-holds'), style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
          ]),
        ),
        SettingRow(icon: const AppIcon(Lucide.history, size: 18), label: 'History', value: Text(sizeWords(storage.history))),
        SettingRow(icon: const AppIcon(Lucide.folder, size: 18), label: 'Files', value: Text(sizeWords(storage.files))),
        SettingRow(icon: const AppIcon(Lucide.mail, size: 18), label: 'Held DMs', value: Text(sizeWords(storage.held))),
      ],
    );
  }
}

/// Upload and download caps, a monthly total with the day it starts again, and Wi-Fi or Ethernet only (always on a
/// phone, where mobile data is never used); a line says what the choice carries.
class HostTrafficBox extends StatelessWidget {
  const HostTrafficBox({super.key, required this.limits, required this.onChanged, this.phone = false});
  final HostLimits limits;
  final ValueChanged<HostLimits> onChanged;
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final traffic = core.hostingTraffic(limits.record, phone);
    final earlier = traffic.earlier, later = traffic.later;
    Widget seg(String key, List<int> shown, int now, String Function(int) words, ValueChanged<int> pick, String label) {
      return GlacierSegmentedControl(
        key: ValueKey(key),
        fullWidth: true,
        size: GlacierSegmentedSize.sm,
        ariaLabel: label.t,
        value: '$now',
        options: [for (final v in shown) GlacierSegmentedOption(value: '$v', label: Text(words(v), maxLines: 1, overflow: TextOverflow.ellipsis))],
        onValueChange: (v) => pick(int.parse(v)),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      PaneSection(
        title: 'Speed',
        footer: Text(_carries(traffic.speed), key: const ValueKey('host-carries')),
        children: [
          SettingRow(icon: const AppIcon(Lucide.arrowUp, size: 18), label: 'Upload', hint: const Tr('What leaves this device for your circles.'), layout: SettingRowLayout.stacked, control: seg('host-up', traffic.up, limits.up, _rateChoice, (v) => onChanged(limits.copyWith(up: v)), 'Upload')),
          SettingRow(icon: const AppIcon(Lucide.arrowDown, size: 18), label: 'Download', hint: const Tr('What comes in from them.'), layout: SettingRowLayout.stacked, control: seg('host-down', traffic.down, limits.down, _rateChoice, (v) => onChanged(limits.copyWith(down: v)), 'Download')),
        ],
      ),
      SizedBox(height: t.space(5)),
      PaneSection(
        title: 'Each month',
        footer: !traffic.capped ? null : const Tr('At the cap it stops carrying live traffic and hops, and serves its circles\' history and files slowly until the month starts again.'),
        children: [
          SettingRow(icon: const AppIcon(Lucide.calendarDays, size: 18), label: 'Monthly total', hint: const Tr('Up and down together.'), layout: SettingRowLayout.stacked, control: seg('host-month', traffic.month, limits.month, _monthChoice, (v) => onChanged(limits.copyWith(month: v)), 'Monthly total')),
          if (traffic.capped)
            SettingRow(
              key: const ValueKey('host-reset'),
              icon: const AppIcon(Lucide.rotateCcw, size: 18),
              label: 'Starts again on',
              control: Row(mainAxisSize: MainAxisSize.min, children: [
                IconTap(icon: Lucide.minus, label: 'A day earlier'.t, onPressed: earlier == null ? null : () => onChanged(limits.copyWith(resetDay: earlier))),
                SizedBox(width: t.space(16), child: Text('Day {n}'.tf({'n': limits.resetDay}), key: const ValueKey('host-reset-day'), textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), weight: 'medium'))),
                IconTap(icon: Lucide.plus, label: 'A day later'.t, onPressed: later == null ? null : () => onChanged(limits.copyWith(resetDay: later))),
              ]),
            ),
          SettingRow(
            key: const ValueKey('host-wifi'),
            icon: const AppIcon(Lucide.wifi, size: 18),
            label: 'Only on Wi-Fi or Ethernet',
            hint: Text(phone ? 'Always, on a phone: mobile data is never used.'.t : 'It pauses while this device has neither.'.t),
            control: GlacierSwitch(checked: traffic.wifi, disabled: traffic.fixed, ariaLabel: 'Only on Wi-Fi or Ethernet'.t, onCheckedChange: (v) => onChanged(limits.copyWith(wifiOnly: v))),
          ),
        ],
      ),
    ]);
  }
}

/// A slider over [steps] places, dragged or tapped along its track, its start where a line starts (the right, in a
/// language written right to left).
class StepSlider extends StatelessWidget {
  const StepSlider({super.key, required this.steps, required this.at, required this.onChanged, required this.label, required this.valueOf});
  final int steps, at;
  final ValueChanged<int> onChanged;
  final String label;
  final String Function(int) valueOf;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final last = math.max(1, steps - 1);
    return Semantics(
      label: label,
      value: valueOf(at),
      increasedValue: valueOf(math.min(steps - 1, at + 1)),
      decreasedValue: valueOf(math.max(0, at - 1)),
      onIncrease: at < steps - 1 ? () => onChanged(at + 1) : null,
      onDecrease: at > 0 ? () => onChanged(at - 1) : null,
      child: SliderTrack(
        fraction: at / last,
        color: t.color('app-ink'),
        onChanged: (f) {
          final i = (f * last).round().clamp(0, steps - 1);
          if (i != at) onChanged(i);
        },
        onStep: (by) {
          final next = at + by;
          if (next >= 0 && next < steps) onChanged(next);
        },
      ),
    );
  }
}

/// How the disk given is divided (docs/network/circle-relays.md, section 9): a share for "Everyone on Uplink" where the relay
/// is shared with everyone, and for each circle it serves, each with its own weight (evenly by default),
/// with what that comes to. A share not used lends its room to the others. [used]: what each keeps now, on the
/// dashboard.
class HostSharesBox extends StatelessWidget {
  const HostSharesBox({super.key, required this.limits, required this.circles, required this.onChanged, this.used});
  final HostLimits limits;

  /// The circles it serves (or is offered to), in the order listed.
  final List<HostCircle> circles;
  final ValueChanged<HostLimits> onChanged;
  final Map<String, int>? used;

  @override
  Widget build(BuildContext context) {
    final shares = core.hostingDivisions(limits.record, [for (final c in circles) c.room]);
    if (shares.isEmpty) return const SizedBox.shrink();
    final keys = [for (final share in shares) share.room];
    String label(core.HostingDivision share) => share.circle == null ? 'Everyone on Uplink'.t : circles[share.circle!].name;
    HostLimits changed(core.HostingDivision share, int i) => limits.copyWith(shares: {...limits.shares, share.room: share.weights[i]});
    return PaneSection(
      key: const ValueKey('host-shares'),
      title: 'Dividing the disk',
      description: const Tr('A share for each, evenly unless you choose. One not used lends its room to the others until it needs it back.'),
      children: [
        for (final share in shares)
          SettingRow(
            key: ValueKey('host-share-${share.circle == null ? share.room : _short(share.room)}'),
            icon: AppIcon(share.circle == null ? Lucide.globe : Lucide.users, size: 18),
            label: label(share),
            value: Text(
              used == null ? sizeWords(share.bytes) : '{used} of {share}'.tf({'used': sizeWords(used![share.room] ?? 0), 'share': sizeWords(share.bytes)}),
              key: ValueKey('host-share-size-${share.circle == null ? share.room : _short(share.room)}'),
            ),
            layout: SettingRowLayout.stacked,
            control: StepSlider(
              steps: share.weights.length,
              at: share.position,
              label: "{name}'s share".tf({'name': label(share)}),
              valueOf: (i) => sizeWords(changed(share, i).shareBytes(keys)[share.room] ?? 0),
              onChanged: (i) => onChanged(changed(share, i)),
            ),
          ),
      ],
    );
  }
}

// --- the dashboard -------------------------------------------------------------------------------------------------

/// Settings › Host Relay's dashboard: how it stands and a pause button, with its health; traffic live over a minute,
/// an hour and a day, the month against its cap and by kind; storage by kind and by circle; circles with their state;
/// hops; the limits, changed in place; and what happened lately. Then how it is reached (the local network, Direct,
/// its pass phrase), as Settings › Routes had it.
class HostRelayDashboard extends StatefulWidget {
  const HostRelayDashboard({super.key, required this.host, required this.circles, this.offers, this.now, this.onSetUpAgain, this.reach = true, this.stateOf, this.openUplinkRelay});
  final ManagedRelay host;
  final RelayOffers? offers;
  final List<HostCircle> circles;
  final DateTime Function()? now;
  final VoidCallback? onSetUpAgain;

  /// Whether how it is reached is drawn below (the routes' own sections; a test's pictures leave them out).
  final bool reach;

  /// How a circle stands with the relay, by its room hash: the circles' own answers ([RelayOffers.stateOf]) unless a
  /// test gives its own; the host's where neither does.
  final HostCircleState Function(String room)? stateOf;

  /// Opens Uplink Relay, where the relay was moved to it; `open -a` unless a test gives its own.
  final Future<void> Function()? openUplinkRelay;

  @override
  State<HostRelayDashboard> createState() => _HostRelayDashboardState();
}

class _HostRelayDashboardState extends State<HostRelayDashboard> {
  TrafficView _span = TrafficView.minute;
  HostLimits? _draft;
  List<DriveChoice>? _drives;
  bool _editLimits = false, _saving = false, _allActivity = false, _reach = false, _moving = false;

  DateTime get _now => widget.now?.call() ?? DateTime.now();

  HostCircleState _stateOf(String room) => (widget.stateOf ?? widget.host.circleState)(room);

  @override
  void initState() {
    super.initState();
    unawaited(widget.host.drives().then((d) {
      if (mounted) setState(() => _drives = d);
    }, onError: (Object _) {
      if (mounted) setState(() => _drives = const []);
    }));
  }

  /// The circles it serves or is offered to: chosen, and not declined.
  List<HostCircle> get _served {
    final chosen = widget.host.circlesChosen;
    final selected = _selection(widget.circles, chosen).chosen;
    final declined = core.windowIndexes([for (final i in selected) _stateOf(widget.circles[i].room) == HostCircleState.declined]);
    final selection = _selection(widget.circles, chosen, declined: [
      for (final i in declined) widget.circles[selected[i]].room,
    ]);
    return [for (final i in selection.served) widget.circles[i]];
  }

  /// The drive its files are on, with what it keeps there: the most it may be given is all of that.
  DriveChoice? _driveOf(HostLimits l) {
    final d = _activeDrive(_drives, l, dashboard: true);
    if (d == null) return null;
    return DriveChoice(mount: d.mount, path: d.path, total: d.total, free: d.free, own: d.own, kept: widget.host.stats.value.used);
  }

  SharedWithUplinkRelay? get _shared {
    final h = widget.host;
    return h is SharedWithUplinkRelay ? h as SharedWithUplinkRelay : null;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final host = widget.host;
    return ValueListenableBuilder<RelayStats>(
      valueListenable: host.stats,
      builder: (context, s, _) {
        final offers = widget.offers;
        final dashboard = core.hostingDashboard(
          hosting: host is RelayHosting, offers: offers != null, away: _shared?.handedAway ?? false,
          reach: widget.reach, on: host.on, state: host.state.name, circlesOnly: host is RelayHosting && host.circlesOnly,
          chosen: host.circlesChosen.isNotEmpty, via: host.viaLink.kind.name, switching: offers?.switching.value != null,
          capped: s.capped, diskLow: s.diskLow, freeKnown: s.driveFree != null,
        );
        final sections = [
          dashboard.counts ? _top(context, s, dashboard) : _awayTop(context),
          if (dashboard.local) _localCircles(context, host as RelayHosting, offers!, widget.circles, stats: s),
          if (dashboard.counts) _tiles(context, s),
          if (dashboard.counts) _trafficSection(context, s),
          if (!dashboard.local) _circlesSection(context, s)
          else if (host.limits case final kept?) PaneSection(children: [
            directWhenDownRow(kept.directWhenDown, (v) => host.setLimits(kept.copyWith(directWhenDown: v))),
            storagePayRow(kept.storagePay, (v) => host.setLimits(kept.copyWith(storagePay: v))),
          ]),
          ..._limitsSections(context),
          if (dashboard.counts) _activitySection(context),
          if (dashboard.reach) ..._reachSections(context),
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [for (final (i, w) in sections.indexed) ...[if (i > 0) SizedBox(height: t.space(5)), w]],
        );
      },
    );
  }

  Widget _icon(LucideIcon i) => AppIcon(i, size: 18);

  /// Where the person moved the relay to Uplink Relay: whether it runs there, and the ways to open it or take it back,
  /// in place of the counts this app doesn't have.
  Widget _awayTop(BuildContext context) {
    final t = context.tokens;
    final shared = _shared!;
    final runs = shared.otherSideRuns;
    final open = UplinkRelaySection.launcher(context, widget.openUplinkRelay);
    Future<void> back() async {
      if (_moving) return;
      setState(() => _moving = true);
      try {
        await shared.runIn(uplinkRelay: false);
      } finally {
        if (mounted) setState(() => _moving = false);
      }
    }

    return PaneSection(children: [
      PaneHero(
        key: const ValueKey('host-hero'),
        glyph: AppIcon(runs ? Lucide.laptop : Lucide.triangleAlert, size: 22),
        title: runs ? 'Running in Uplink Relay'.t : 'Uplink Relay isn\'t open'.t,
        meta: Text(runs ? 'It keeps going with Uplink closed. Its counts are in Uplink Relay\'s window.'.t : 'The relay is set to run there, so nothing runs it now. Open Uplink Relay, or run it here.'.t),
        status: runs ? PaneHeroStatus('In the menu bar'.t, pulse: true) : null,
      ),
      SettingRowBox(
        child: Wrap(spacing: t.space(2), runSpacing: t.space(2), children: [
          InkButton(key: const ValueKey('host-away-open'), label: 'Open Uplink Relay', icon: Lucide.externalLink, quiet: !runs ? false : true, onPressed: () => unawaited(open())),
          InkButton(key: const ValueKey('host-away-back'), label: 'Run it here', icon: Lucide.undo2, quiet: true, onPressed: _moving ? null : () => unawaited(back())),
        ]),
      ),
    ]);
  }

  Widget _top(BuildContext context, RelayStats s, core.HostingDashboard dashboard) {
    final t = context.tokens;
    final host = widget.host;
    final up = dashboard.up;
    final since = host.runningSince;
    final via = host.viaLink.kind;
    if (dashboard.idle) {
      return PaneSection(children: [
        PaneHero(
          key: const ValueKey('host-hero'),
          glyph: const AppIcon(Lucide.hardDrive, size: 22),
          title: 'Relay off'.t,
          meta: const Tr('Turn on a circle to start hosting with your saved limits.'),
        ),
      ]);
    }
    return PaneSection(
      children: [
        PaneHero(
          key: const ValueKey('host-hero'),
          glyph: AppIcon(up ? Lucide.hardDrive : (host.state == HostState.failed ? Lucide.triangleAlert : Lucide.pause), size: 22),
          title: up ? 'Running'.t : (host.on ? hostStateWords(host).t : 'Paused'.t),
          meta: Text(up && since != null ? 'For {time}'.tf({'time': _forWords(_now.difference(since))}) : (host.on ? (host.problem ?? '').t : 'Your circles carry on through Uplink\'s relays.'.t)),
          status: switch (dashboard.health) {
            core.HostingHealth.capped => PaneHeroStatus("Month's cap reached: trickling until it starts again".t),
            core.HostingHealth.diskLow => PaneHeroStatus('Drive nearly full: no new files'.t),
            core.HostingHealth.connected => PaneHeroStatus('{n} connected'.tf({'n': s.connections}), pulse: true),
            core.HostingHealth.quiet => null,
          },
          trailing: InkButton(
            key: const ValueKey('host-pause'),
            label: host.on ? 'Pause' : 'Resume',
            icon: host.on ? Lucide.pause : Lucide.play,
            quiet: host.on,
            onPressed: dashboard.canToggle ? () => unawaited(host.setOn(!host.on)) : null,
          ),
        ),
        SettingRowBox(
          child: Wrap(spacing: t.space(2), runSpacing: t.space(2), children: [
            _Health(
              key: const ValueKey('host-health-link'),
              icon: Lucide.globe,
              label: 'Linked'.t,
              hint: switch (via) {
                ViaKind.stays => 'Linked: its circles reach it through them.'.t,
                ViaKind.linkedOnly => 'Linked, not yet taken as a circle relay.'.t,
                ViaKind.linking => 'Linking…'.t,
                ViaKind.refused => 'Refused for now.'.t,
                ViaKind.down => 'Can\'t reach them just now.'.t,
                ViaKind.off => 'While it runs.'.t,
              },
              ok: dashboard.linked,
              warn: dashboard.linking,
            ),
            _Health(
              key: const ValueKey('host-health-reach'),
              icon: Lucide.route,
              label: 'Reachable'.t,
              hint: up ? 'Through its own link out: no port opened on your network.'.t : 'While it runs.'.t,
              ok: dashboard.reachable,
            ),
            _Health(
              key: const ValueKey('host-health-disk'),
              icon: Lucide.hardDrive,
              label: s.driveFree == null ? 'Disk'.t : '{free} free'.tf({'free': sizeWords(s.driveFree!)}),
              hint: s.diskLow ? 'Nearly full: it takes no new files until there is room.'.t : (s.driveFree == null ? 'While it runs.'.t : '{free} free of {total}'.tf({'free': sizeWords(s.driveFree!), 'total': sizeWords(s.driveTotal ?? 0)})),
              ok: dashboard.diskOk,
              warn: s.diskLow,
            ),
          ]),
        ),
      ],
    );
  }

  /// The counts at a glance, in tiles: the rates, the month, storage, connections and hops.
  Widget _tiles(BuildContext context, RelayStats s) {
    final t = context.tokens;
    final usage = core.hostingUsage(
      given: s.given, cap: s.monthCap, disk: widget.host.limits?.disk, month: widget.host.limits?.month,
      used: s.used, traffic: s.monthTotal,
    );
    final given = usage.disk, monthCap = usage.month;
    final tiles = [
      _Tile(icon: Lucide.arrowUp, label: 'Upload'.t, value: rateWords(s.up), sub: 'Now'.t),
      _Tile(icon: Lucide.arrowDown, label: 'Download'.t, value: rateWords(s.down), sub: 'Now'.t),
      _Tile(
        key: const ValueKey('host-month-used'),
        icon: Lucide.calendarDays,
        label: 'This month'.t,
        value: sizeWords(s.monthTotal),
        sub: monthCap == 0 ? (s.resets == null ? 'No monthly cap'.t : 'Starts again on {date}'.tf({'date': _dayWords(s.resets!)})) : 'of {cap}'.tf({'cap': sizeWords(monthCap)}),
        part: usage.monthPart,
        warn: s.capped,
      ),
      _Tile(
        key: const ValueKey('host-storage-used'),
        icon: Lucide.database,
        label: 'Storage'.t,
        value: sizeWords(s.used),
        sub: 'of {given}'.tf({'given': sizeWords(given)}),
        part: usage.diskPart,
        warn: s.diskLow,
      ),
      _Tile(icon: Lucide.users, label: 'Connected'.t, value: '${s.connections}', sub: 'Installs signed in'.t),
      _Tile(key: const ValueKey('host-hops-now'), icon: Lucide.route, label: 'Hops now'.t, value: '${s.hopsNow}', sub: '{n} in all'.tf({'n': s.hopsAll})),
    ];
    return LayoutBuilder(builder: (context, box) {
      final cols = box.maxWidth >= 900 ? 6 : (box.maxWidth >= 560 ? 3 : 2);
      final gap = t.space(2);
      final w = (box.maxWidth - gap * (cols - 1)) / cols;
      return Wrap(spacing: gap, runSpacing: gap, children: [for (final tile in tiles) SizedBox(width: w, child: tile)]);
    });
  }

  Widget _trafficSection(BuildContext context, RelayStats s) {
    final t = context.tokens;
    final series = switch (_span) {
      TrafficView.minute => s.minute,
      TrafficView.hour => s.hour,
      TrafficView.day => s.day,
    };
    final kinds = [
      ('Messages'.t, s.messages, Lucide.messageSquare),
      ('Files'.t, s.files, Lucide.folder),
      ('Hops'.t, s.hops, Lucide.route),
      ('History catch-up'.t, s.history, Lucide.history),
    ];
    final chart = core.hostingChart(_span.name, [for (final kind in kinds) kind.$2]);
    return PaneSection(
      title: 'Traffic',
      description: const Tr('By circle and by kind, never by person.'),
      children: [
        SettingRowBox(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              _Legend(color: t.color('app-ink'), label: 'Up'.t),
              SizedBox(width: t.space(3)),
              _Legend(color: t.color('app-ink-3'), label: 'Down'.t),
              const Spacer(),
              SizedBox(
                width: t.lenOf('13rem'),
                child: GlacierSegmentedControl(
                  key: const ValueKey('host-span'),
                  size: GlacierSegmentedSize.sm,
                  fullWidth: true,
                  ariaLabel: 'Over the last'.t,
                  value: _span.name,
                  options: [
                    GlacierSegmentedOption(value: 'minute', label: Tr('Minute')),
                    GlacierSegmentedOption(value: 'hour', label: Tr('Hour')),
                    GlacierSegmentedOption(value: 'day', label: Tr('Day')),
                  ],
                  onValueChange: (v) => setState(() => _span = TrafficView.values.byName(v)),
                ),
              ),
            ]),
            SizedBox(height: t.space(3)),
            SizedBox(height: t.lenOf('8rem'), child: TrafficChart(key: const ValueKey('host-chart'), series: series, stepSecs: chart.seconds, slots: chart.slots)),
            SizedBox(height: t.space(3)),
            // This month by kind, as a legend under the chart: one line, not a row each.
            Wrap(spacing: t.space(4), runSpacing: t.space(2), children: [
              for (final (i, (name, bytes, icon)) in kinds.indexed) _Kind(icon: icon, label: name, value: sizeWords(bytes), part: chart.parts[i]),
            ]),
          ]),
        ),
      ],
    );
  }

  Widget _circlesSection(BuildContext context, RelayStats s) {
    final host = widget.host;
    final selection = _selection(widget.circles, host.circlesChosen);
    final chosen = [for (final i in selection.chosen) widget.circles[i]];
    final others = [for (final i in selection.others) widget.circles[i]];
    return PaneSection(
      title: 'Circles',
      description: const Tr('Each one you turn on gets an offer in its chat; where you\'re its owner or an admin it is accepted at once. Turn one off and its members stop using the relay.'),
      children: [
        if (chosen.isEmpty) SettingRow(icon: _icon(Lucide.users), label: 'Not offered to any circle yet', hint: const Tr('Offer it to one below.')),
        for (final c in chosen)
          SettingRow(
            key: ValueKey('host-dash-circle-${_short(c.room)}'),
            icon: _icon(_circleIcon(_stateOf(c.room))),
            label: c.name,
            labelAfter: Padding(padding: const EdgeInsetsDirectional.only(start: 8), child: _StatePill(state: _stateOf(c.room))),
            hint: Text('{traffic} this month · {disk} kept'.tf({'traffic': sizeWords(s.trafficOf(c.rooms)), 'disk': sizeWords(s.diskOf(c.rooms))})),
            control: GlacierSwitch(checked: true, ariaLabel: c.name, onCheckedChange: (_) => host.chooseCircle(c.room, false, name: c.name)),
          ),
        if (others.isNotEmpty) SettingRow(key: const ValueKey('host-offer-more'), icon: _icon(Lucide.plus), label: 'Offer it to another circle', hint: Text('{n} more you\'re in'.tf({'n': others.length})), onPress: () => _offerMore(context, others)),
        if (host.limits case final kept?) directWhenDownRow(kept.directWhenDown, (v) => host.setLimits(kept.copyWith(directWhenDown: v))),
        if (host.limits case final kept?) storagePayRow(kept.storagePay, (v) => host.setLimits(kept.copyWith(storagePay: v))),
      ],
    );
  }

  Future<void> _offerMore(BuildContext context, List<HostCircle> others) => showChoices(
        context,
        title: 'Offer your relay to'.t,
        choices: [for (final c in others) Choice(c.name, Lucide.users, () => widget.host.chooseCircle(c.room, true, name: c.name), hint: _circleLine(c))],
      );

  Future<void> _saveLimits(HostLimits draft) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final problem = await widget.host.setLimits(draft);
      if (!mounted) return;
      if (problem == null && _draft == draft) {
        _draft = null;
        _editLimits = false;
      }
      toast(context, problem ?? 'Its new limits are in place'.t, tone: problem == null ? GlacierToastTone.neutral : GlacierToastTone.danger);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  List<Widget> _limitsSections(BuildContext context) {
    final t = context.tokens;
    final kept = widget.host.limits;
    if (kept == null) {
      return [
        PaneSection(title: 'Limits', children: [SettingRow(key: const ValueKey('host-set-up'), icon: _icon(Lucide.slidersHorizontal), label: 'Set its limits', hint: const Tr('Disk, speed and a monthly total, and the circles it serves.'), onPress: widget.onSetUpAgain)]),
      ];
    }
    final draft = _draft ?? kept;
    final changed = draft != kept;
    String cap(int v) => v == 0 ? 'No cap'.t : rateWords(v);
    final summary = PaneSection(
      title: 'Limits',
      children: [
        SettingRowBox(
          child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            Expanded(
              child: Wrap(spacing: t.space(4), runSpacing: t.space(2), children: [
                _Kind(icon: Lucide.hardDrive, label: 'Disk'.t, value: sizeWords(kept.disk)),
                _Kind(icon: Lucide.arrowUp, label: 'Upload'.t, value: cap(kept.up)),
                _Kind(icon: Lucide.arrowDown, label: 'Download'.t, value: cap(kept.down)),
                _Kind(icon: Lucide.calendarDays, label: 'Month'.t, value: kept.month == 0 ? 'No cap'.t : sizeWords(kept.month)),
                if (kept.public) _Kind(icon: Lucide.globe, label: 'Everyone'.t, value: 'Shared'.t),
              ]),
            ),
            SizedBox(width: t.space(3)),
            InkButton(
              key: const ValueKey('host-limits-edit'),
              label: _editLimits ? 'Done' : 'Edit',
              icon: _editLimits ? Lucide.check : Lucide.slidersHorizontal,
              quiet: true,
              onPressed: _saving
                  ? null
                  : _editLimits && changed
                      ? () => _saveLimits(draft)
                      : () => setState(() {
                          _editLimits = !_editLimits;
                          _draft = null;
                        }),
            ),
          ]),
        ),
      ],
    );
    if (!_editLimits) return [summary];
    return [
      summary,
      bonedWhile(_drives == null, label: 'Loading…', HostDiskBox(limits: draft, drive: _driveOf(draft), phone: widget.host.phone, onChanged: (l) => setState(() => _draft = l))),
      HostSharesBox(limits: draft, circles: _served, used: widget.host.stats.value.diskByRoom, onChanged: (l) => setState(() => _draft = l)),
      HostTrafficBox(limits: draft, phone: widget.host.phone || PlatformInfo.isAndroid, onChanged: (l) => setState(() => _draft = l)),
      if (changed)
        Padding(
          padding: EdgeInsets.symmetric(horizontal: t.space(2)),
          child: Row(children: [
            InkButton(key: const ValueKey('host-limits-undo'), label: 'Undo', onPressed: () => setState(() => _draft = null), quiet: true),
            const Spacer(),
            InkButton(
              key: const ValueKey('host-limits-save'),
              label: 'Save limits',
              onPressed: _saving ? null : () => _saveLimits(draft),
            ),
          ]),
        ),
    ];
  }

  Widget _activitySection(BuildContext context) {
    final all = widget.host.activity;
    final log = core.hostingLog(all.length, _allActivity);
    final shown = all.take(log.shown);
    return PaneSection(
      title: 'Activity',
      children: [
        if (all.isEmpty) SettingRow(icon: _icon(Lucide.history), label: 'Nothing yet'),
        for (final (i, a) in shown.indexed) SettingRow(key: ValueKey('host-activity-$i'), icon: _icon(_activityIcon(a.event)), label: activityWords(a), value: Text(_whenWords(a.at, _now))),
        if (log.more)
          SettingRow(
            key: const ValueKey('host-activity-more'),
            icon: _icon(_allActivity ? Lucide.chevronUp : Lucide.chevronDown),
            label: _allActivity ? 'Show less'.t : 'Show all {n}'.tf({'n': log.total}),
            onPress: () => setState(() => _allActivity = !_allActivity),
          ),
      ],
    );
  }

  /// How it is reached (the local network, Direct, its pass phrase), folded away: set once, rarely looked at again.
  List<Widget> _reachSections(BuildContext context) => [
        PaneSection(children: [
          SettingRow(
            key: const ValueKey('host-reach-more'),
            icon: _icon(Lucide.network),
            label: 'How it\'s reached',
            hint: const Tr('The local network, Direct and its pass phrase.'),
            onPress: () => setState(() => _reach = !_reach),
          ),
        ]),
        if (_reach) ...relayHostMoreSections(context, Net.instance),
      ];
}

LucideIcon _circleIcon(HostCircleState s) => switch (s) {
      HostCircleState.accepted => Lucide.circleCheck,
      HostCircleState.waiting => Lucide.hourglass,
      HostCircleState.declined => Lucide.circleX,
      HostCircleState.chosen => Lucide.users,
    };

/// A count at a glance: its icon in the pane's hue, the number large, what it is under it, and a bar where it has a
/// limit.
class _Tile extends StatelessWidget {
  const _Tile({super.key, required this.icon, required this.label, required this.value, this.sub, this.part, this.warn = false});
  final LucideIcon icon;
  final String label, value;
  final String? sub;
  final double? part;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final inPane = SettingsPaneScope.maybeOf(context) != null;
    final hue = warn ? t.color('app-warn') : (inPane ? settingsHue(t) : t.color('app-ink'));
    final big = t.fontSize('xl');
    return Semantics(
      label: '$label $value${sub == null ? '' : ', $sub'}',
      child: ExcludeSemantics(
        child: Container(
          padding: EdgeInsets.all(t.space(3)),
          decoration: BoxDecoration(
            color: t.color('app-paper-2'),
            borderRadius: BorderRadius.circular(t.radius('lg')),
            border: (t.raw('app-bubble-rim') ?? '').isEmpty ? null : Border.all(color: t.color('glacier-border-subtle'), width: t.len('glacier-hairline')),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: inPane ? settingsHueWash(t) : t.color('app-paper-3'), borderRadius: BorderRadius.circular(t.radius('md'))),
                child: AppIcon(icon, size: 15, color: hue),
              ),
              SizedBox(width: t.space(2)),
              Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2')))),
            ]),
            SizedBox(height: t.space(2)),
            Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, big, weight: 'semibold', height: 1.1).copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
            // Every tile keeps room for the line under its number and for a bar, so tiles side by side are one height.
            SizedBox(height: t.lenOf('0.15rem')),
            Text(sub ?? ' ', maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
            SizedBox(height: t.space(2)),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: SizedBox(
                height: 4,
                child: part == null
                    ? null
                    : Stack(children: [
                        Container(color: t.color('app-paper-3')),
                        FractionallySizedBox(widthFactor: part!.clamp(0.0, 1.0), child: Container(color: hue)),
                      ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// A health check as a chip: its icon, a word, and a dot (well, waiting, or not); the longer words as its tooltip.
class _Health extends StatelessWidget {
  const _Health({super.key, required this.icon, required this.label, required this.hint, required this.ok, this.warn = false});
  final LucideIcon icon;
  final String label, hint;
  final bool ok, warn;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      label: '$label: $hint',
      child: ExcludeSemantics(
        child: HoverTip(
          message: hint,
          below: true,
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
            decoration: BoxDecoration(color: t.color('app-paper-3'), borderRadius: BorderRadius.circular(999)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              AppIcon(icon, size: 14, color: t.color('app-ink-2')),
              SizedBox(width: t.space(2)),
              Text(label, style: pageText(t, t.fontSize('sm'), weight: 'medium')),
              SizedBox(width: t.space(2)),
              _Dot(ok: ok, warn: warn),
            ]),
          ),
        ),
      ),
    );
  }
}

/// One kind in a legend: its icon, its name, its size, and where it has one, a short bar of its part.
class _Kind extends StatelessWidget {
  const _Kind({required this.icon, required this.label, required this.value, this.part});
  final LucideIcon icon;
  final String label, value;
  final double? part;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      AppIcon(icon, size: 15, color: t.color('app-ink-2')),
      SizedBox(width: t.space(1)),
      Text(label, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
      SizedBox(width: t.space(2)),
      Text(value, style: pageText(t, t.fontSize('sm'), weight: 'semibold').copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
      if (part != null) ...[
        SizedBox(width: t.space(2)),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: SizedBox(
            width: 28,
            height: 4,
            child: Stack(children: [
              Container(color: t.color('app-paper-3')),
              FractionallySizedBox(widthFactor: part!.clamp(0.0, 1.0), child: Container(color: t.color('app-ink-2'))),
            ]),
          ),
        ),
      ],
    ]);
  }
}

enum TrafficView { minute, hour, day }

/// A line of the activity log in words: no member's name or address, a circle's name at most.
String activityWords(RelayActivity a) {
  final c = ownWords(a.circle ?? '');
  return switch (a.event) {
    RelayEvent.started => 'Started'.t,
    RelayEvent.paused => 'Paused'.t,
    RelayEvent.capReached => 'Paused live traffic: month\'s cap reached'.t,
    RelayEvent.monthStarted => 'A new month: back to full speed'.t,
    RelayEvent.diskLow => 'Drive nearly full: no new files'.t,
    RelayEvent.diskOk => 'Room on the drive again'.t,
    RelayEvent.limitsChanged => 'Limits changed'.t,
    RelayEvent.circleOn => 'Offered to {circle}'.tf({'circle': c}),
    RelayEvent.circleOff => 'Turned off for {circle}'.tf({'circle': c}),
    RelayEvent.offNetwork => 'Paused: no Wi-Fi or Ethernet'.t,
    RelayEvent.backOnNetwork => 'Back on Wi-Fi or Ethernet'.t,
  };
}

LucideIcon _activityIcon(RelayEvent e) => switch (e) {
      RelayEvent.started => Lucide.play,
      RelayEvent.paused || RelayEvent.offNetwork => Lucide.pause,
      RelayEvent.capReached || RelayEvent.diskLow => Lucide.triangleAlert,
      RelayEvent.monthStarted || RelayEvent.diskOk || RelayEvent.backOnNetwork => Lucide.circleCheck,
      RelayEvent.limitsChanged => Lucide.slidersHorizontal,
      RelayEvent.circleOn || RelayEvent.circleOff => Lucide.users,
    };

String _forWords(Duration d) {
  final time = core.hostingAge(d.inMilliseconds, false);
  return switch (time.unit) {
    core.HostingUnit.seconds => 'less than a minute'.t,
    core.HostingUnit.minutes => '{n} min'.tf({'n': time.count}),
    core.HostingUnit.hours => '{h} h {m} min'.tf({'h': time.count, 'm': time.minutes}),
    core.HostingUnit.days => '{n} days'.tf({'n': time.count}),
  };
}

String _dayWords(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String _whenWords(DateTime at, DateTime now) {
  final time = core.hostingAge(now.difference(at).inMilliseconds, false);
  return switch (time.unit) {
    core.HostingUnit.seconds => 'now'.t,
    core.HostingUnit.minutes => '{n} min ago'.tf({'n': time.count}),
    core.HostingUnit.hours => '{n} h ago'.tf({'n': time.count}),
    core.HostingUnit.days => _dayWords(at),
  };
}

/// A line's key under a chart: a short stroke in its colour, and its name.
class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(width: 14, height: 2.5, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
      SizedBox(width: t.space(1)),
      Text(label, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
    ]);
  }
}

/// How a circle stands with the relay, as a pill.
class _StatePill extends StatelessWidget {
  const _StatePill({required this.state});
  final HostCircleState state;

  @override
  Widget build(BuildContext context) {
    final (words, tone) = switch (state) {
      HostCircleState.chosen => ('Not offered yet', GlacierPillTone.neutral),
      HostCircleState.waiting => ('Waiting', GlacierPillTone.warning),
      HostCircleState.accepted => ('Accepted', GlacierPillTone.success),
      HostCircleState.declined => ('Declined', GlacierPillTone.danger),
    };
    return GlacierPill(tone: tone, size: GlacierPillSize.sm, child: Text(words.t));
  }
}

/// A dot for a health row: well, waiting, or not.
class _Dot extends StatelessWidget {
  const _Dot({required this.ok, this.warn = false});
  final bool ok, warn;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = ok ? t.color('app-online') : (warn ? t.color('app-warn') : t.color('app-ink-4'));
    return Container(width: 8, height: 8, decoration: BoxDecoration(color: c, shape: BoxShape.circle));
  }
}

/// Up and down over time: [series] oldest first, each a step of [stepSecs] seconds, drawn in [slots] places so a relay
/// just started fills from the end. Up is a filled line in ink, down a line in a quieter ink. Time runs the way a line
/// is read (right to left in a language written so).
class TrafficChart extends StatelessWidget {
  const TrafficChart({super.key, required this.series, required this.stepSecs, required this.slots});
  final List<(int, int)> series;
  final int stepSecs, slots;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final top = core.hostingTop([for (final pair in series) ...[pair.$1, pair.$2]], stepSecs);
    final label = t.fontSize('xs');
    return Semantics(
      label: 'Traffic over time'.t,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: CustomPaint(
            painter: _ChartPainter(
              series: series,
              slots: slots,
              up: t.color('app-ink'),
              down: t.color('app-ink-3'),
              grid: t.color('app-rule'),
              rtl: Directionality.of(context) == TextDirection.rtl,
            ),
          ),
        ),
        SizedBox(height: t.space(1)),
        Row(children: [
          Text(top == 0 ? 'Quiet'.t : 'Top {rate}'.tf({'rate': rateWords(top)}), style: pageText(t, label, color: t.color('app-ink-3'))),
          const Spacer(),
          Text('now'.t, style: pageText(t, label, color: t.color('app-ink-3'))),
        ]),
      ]),
    );
  }
}

class _ChartPainter extends CustomPainter {
  _ChartPainter({required this.series, required this.slots, required this.up, required this.down, required this.grid, required this.rtl});
  final List<(int, int)> series;
  final int slots;
  final Color up, down, grid;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    final rule = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      final y = (size.height - 1) * i / 3 + 0.5;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), rule);
    }
    if (series.isEmpty) return;
    final most = series.fold<int>(1, (m, v) => math.max(m, math.max(v.$1, v.$2)));
    final n = math.max(2, slots);
    double x(int i) {
      // The last of the series at the end, each before it a slot earlier.
      final slot = n - series.length + i;
      final f = slot / (n - 1);
      return (rtl ? 1 - f : f) * size.width;
    }

    double y(int v) => size.height - (v / most) * (size.height - 2) - 1;
    Path line(int Function((int, int)) of) {
      final p = Path();
      for (var i = 0; i < series.length; i++) {
        final pt = Offset(x(i), y(of(series[i])));
        i == 0 ? p.moveTo(pt.dx, pt.dy) : p.lineTo(pt.dx, pt.dy);
      }
      return p;
    }

    final upLine = line((v) => v.$1);
    final fill = Path.from(upLine)
      ..lineTo(x(series.length - 1), size.height)
      ..lineTo(x(0), size.height)
      ..close();
    canvas.drawPath(fill, Paint()..color = up.withValues(alpha: 0.12));
    canvas.drawPath(
      upLine,
      Paint()
        ..color = up
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.75
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      line((v) => v.$2),
      Paint()
        ..color = down
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_ChartPainter old) => !identical(old.series, series) || old.up != up || old.rtl != rtl || old.slots != slots;
}

/// A circle's room hash, short, for a row's key.
String _short(String room) => room.length > 8 ? room.substring(0, 8) : room;

/// The host's choice to be paid Stardust for the storage the relay gives its circles (docs/payments/circle-storage-pay.md):
/// off unless turned on, kept in limits.json; on, the app signs a keeper card naming them for the relay.
Widget storagePayRow(bool on, ValueChanged<bool> onChanged) => SettingRow(
      key: const ValueKey('host-storage-pay'),
      icon: const StardustIcon(),
      label: 'Earn Stardust for the storage you give',
      hint: const Tr('Paid once a day from Uplink\'s pool, for the files others in your circles keep on it. Uplink\'s relays will know this relay is yours.'),
      control: GlacierSwitch(checked: on, ariaLabel: 'Earn Stardust for the storage you give'.t, onCheckedChange: onChanged),
    );

/// The host's choice to let its circles reach this device directly, seeing its IP address, while Uplink's relays are
/// down (docs/network/circle-relays.md, `direct`): off unless turned on, kept in limits.json, in the wizard's Circles step and
/// on the dashboard.
Widget directWhenDownRow(bool on, ValueChanged<bool> onChanged) => SettingRow(
      key: const ValueKey('host-direct-when-down'),
      icon: const AppIcon(Lucide.eye, size: 18),
      label: 'Let my circles reach me directly if Uplink\'s relays are down (they\'ll see my IP address)',
      hint: const Tr('Only while Uplink\'s relays are down, and only members who say yes. It can\'t work behind CGNAT, as on most mobile networks and some home connections.'),
      control: GlacierSwitch(checked: on, ariaLabel: 'Let my circles reach me directly if Uplink\'s relays are down (they\'ll see my IP address)'.t, onCheckedChange: onChanged),
    );
