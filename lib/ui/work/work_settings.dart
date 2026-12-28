/// Settings › Work apps: which of the two looks links are drawn in, the accounts they are opened with, as many of an app
/// as the person has, and what may be done from a chat. The accounts are kept by lib/work/work.dart, in each device's vault.
library;

import 'package:flutter/services.dart' show TextCapitalization;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../github/github.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../platform_info.dart';
import '../../plugins/github.dart';
import '../../plugins/registry.dart';
import '../../sms.dart';
import '../../work/work.dart';
import '../../work/work_item.dart';
import '../../work/work_link.dart';
import '../../work/work_net.dart';
import '../../work/work_reader.dart';
import '../common/boned.dart';
import '../common/common.dart';
import '../inbox/github_settings.dart' show GitHubAccountsPage;
import 'work_card.dart';
import 'work_details.dart' show workTroubleWords;
import 'work_ledger.dart';
import 'work_parts.dart';
import 'work_prefs.dart';
import 'work_source.dart';
import 'work_watch.dart';

/// The accounts of [service], from a card that needs one.
Future<void> openWorkAccounts(BuildContext context, WorkService service) async {
  if (service == WorkService.github) {
    final app = AppState.of(context);
    await push<void>(context, (_) => GitHubAccountsPage(github: GitHub.forUser(app.choice('acct_address', '')), active: () => WorkHere.gitHub(app)));
    return;
  }
  await push<void>(context, (_) => WorkAccountsPage(service: service));
}

/// "Harbor, Uplink", or what is missing without one; null where nothing is.
String? _accountsLine(core.WorkSettingsRow row) {
  if (row.off) return 'GitHub link previews are off.'.t;
  if (row.publicOnly) return 'Public repositories only'.t;
  return row.names.isEmpty ? null : row.names.join(', ');
}

String workAppsSummary(AppState app) {
  final names = {for (final a in WorkHere.of(app).accounts) a.service.label};
  return names.isEmpty ? 'Notion, Sentry, Vercel and more'.t : names.join(', ');
}

/// What Settings shows under "Work apps", in its pane or on a page of its own.
List<Widget> workAppsPane(BuildContext context, {bool browser = PlatformInfo.isWeb}) => [
      const _Looks(),
      _Accounts(browser: browser),
      _Doing(browser: browser),
    ];

class WorkAppsPage extends StatelessWidget {
  const WorkAppsPage({super.key});

  @override
  Widget build(BuildContext context) => _WorkPage(title: 'Work apps', children: workAppsPane(context));
}

class _WorkPage extends StatelessWidget {
  const _WorkPage({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GhostPage(
      title: title,
      body: SettingsPaneScope(
        finder: SettingsFinder(),
        child: ListView(
          padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(8) + MediaQuery.paddingOf(context).bottom),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: [for (final (i, c) in children.indexed) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : t.space(4)), child: c)],
        ),
      ),
    );
  }
}

/// The switch between the two, and what the chosen one looks like.
class _Looks extends StatelessWidget {
  const _Looks();

  static WorkLink _link(String url) => WorkLink.parse(url)!;

  /// Made up, and asked of nobody.
  static List<WorkEntry> _samples() {
    final now = DateTime.now();
    WorkEntry one(WorkItem item, int minutes) => WorkEntry(item.link, copy: item, at: now.subtract(Duration(minutes: minutes)), still: true);
    return [
      one(
        WorkItem(
          link: _link('https://www.notion.so/uplink/Welcome-page-0123456789abcdef0123456789abcdef'),
          title: 'Welcome page'.t, where: 'Roadmap'.t, note: 'Priority: High'.t, state: WorkState('In progress'.t, WorkTone.going),
          fields: [
            WorkField('Status', 'In progress'.t, state: WorkState('In progress'.t, WorkTone.going)),
            WorkField('Priority', 'High'.t, state: WorkState('High'.t, WorkTone.attention)),
          ],
          owner: const WorkPerson('Jo Park'), ownable: true,
        ),
        34,
      ),
      one(
        WorkItem(
          link: _link('https://uplink.sentry.io/issues/4509'),
          title: 'Pictures stop loading'.t, where: 'mobile', note: '{n} people'.tf({'n': 12}), state: WorkState('Unresolved'.t, WorkTone.bad), ownable: true,
        ),
        12,
      ),
      one(
        WorkItem(link: _link('https://vercel.com/uplink/website/7Hk2mQpXv9TzRb4LnWc8JdYf3s'), title: 'website', where: 'uplink', note: 'Production'.t, state: WorkState('Ready'.t, WorkTone.good)),
        3,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.of(context), look = WorkLook.of(app), samples = _samples();
    return PaneSection(
      title: 'How links look'.t,
      footer: Text(look == WorkLook.ledger
          ? 'Each is a line that opens where it stands. A run of posts from bots is one list.'.t
          : 'Each is a card with its status, its people and its buttons in view.'.t),
      children: [
        SettingRow(
          key: const ValueKey('work-look'),
          label: 'Look',
          layout: SettingRowLayout.stacked,
          control: GlacierSegmentedControl(
            fullWidth: true,
            size: GlacierSegmentedSize.sm,
            ariaLabel: 'How links look'.t,
            value: look.name,
            onValueChange: (v) => app.set(WorkLook.key, v),
            options: const [
              GlacierSegmentedOption(value: 'ledger', label: Tr('Ledger')),
              GlacierSegmentedOption(value: 'card', label: Tr('Working card')),
            ],
          ),
        ),
        SettingRowBox(
          child: IgnorePointer(
            child: ExcludeFocus(
              child: ExcludeSemantics(
                child: look == WorkLook.ledger ? WorkLedger(entries: samples) : Align(alignment: AlignmentDirectional.centerStart, child: WorkCard(entry: samples.first)),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Accounts extends StatelessWidget {
  const _Accounts({required this.browser});
  final bool browser;

  @override
  Widget build(BuildContext context) {
    final app = AppState.of(context);
    // None of the apps answers a browser (lib/work/work_net.dart).
    if (browser) {
      return PaneSection(title: 'Accounts'.t, children: [SettingRow(label: 'Connect them in the app', hint: Tr('Notion, Sentry and the others don’t answer a browser. In Uplink on a phone or a computer they do.'))]);
    }
    final work = WorkHere.of(app), gitHub = GitHub.forUser(app.choice('acct_address', ''));
    if (!work.loaded) work.load().ignore();
    return ListenableBuilder(
      listenable: Listenable.merge([work, gitHub]),
      builder: (context, _) {
        final rows = core.workSettingsRows(
          accounts: [for (final a in work.accounts) (service: a.service.name, name: a.name, expired: work.expired(a))],
          github: WorkHere.gitHub(app),
          logins: [for (final a in gitHub.accounts) a.login],
        );
        return PaneSection(
          title: 'Accounts'.t,
          footer: Text('Each app is asked from this device, with your own sign-in. The people you write to see only what theirs can open.'.t),
          children: [for (final row in rows) _service(context, app, row)],
        );
      },
    );
  }

  Widget _service(BuildContext context, AppState app, core.WorkSettingsRow row) {
    final s = WorkService.values.byName(row.service);
    return SettingRow(
      key: ValueKey('work-app-${s.name}'),
      icon: WorkMark(s, size: 26),
      label: s.label,
      hint: switch (_accountsLine(row)) { null => null, final line => Text(line, maxLines: 1, overflow: TextOverflow.ellipsis) },
      value: row.expired ? WorkPill(const WorkState('Sign in again', WorkTone.attention)) : null,
      control: row.off
          ? RowAction(
              onPress: () {
                final r = PluginRegistry.instance, plugin = r.plugins.whereType<GitHubPlugin>().firstOrNull;
                if (plugin != null) r.setOn(plugin, AppStore(app), true);
              },
              child: Tr('Turn on'),
            )
          : null,
      onPress: row.off ? null : () => openWorkAccounts(context, s),
    );
  }
}

class _Doing extends StatelessWidget {
  const _Doing({required this.browser});
  final bool browser;

  @override
  Widget build(BuildContext context) {
    final app = AppState.of(context);
    Widget one(String key, String label, String hint) => SettingRow(
          key: ValueKey(key),
          label: label,
          hint: Text(hint),
          control: GlacierSwitch(checked: app.flag(key), ariaLabel: label, onCheckedChange: (on) => app.setFlag(key, on)),
        );
    return PaneSection(title: 'In chats'.t, children: [
      one(WorkPrefs.posts, 'Redraw bots’ posts'.t, 'What Notion, Sentry and the others post in Slack is drawn as the page, issue or build it is about.'.t),
      if (!browser) one(WorkPrefs.edits, 'Change things from a chat'.t, 'Statuses, people and comments. When off, links only show.'.t),
    ]);
  }
}

/// The accounts of one app: who is signed in, and signing in as another.
class WorkAccountsPage extends StatefulWidget {
  const WorkAccountsPage({super.key, required this.service});
  final WorkService service;

  @override
  State<WorkAccountsPage> createState() => _WorkAccountsPageState();
}

class _WorkAccountsPageState extends State<WorkAccountsPage> {
  final _token = TextEditingController();
  bool _busy = false;
  WorkTrouble? _trouble;

  /// The account a new token is wanted for, whose app no longer takes the old one.
  WorkAccount? _renewing;

  WorkService get service => widget.service;
  WorkReader get reader => workReader(service)!;

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() run) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _trouble = null;
    });
    WorkTrouble? trouble;
    try {
      await run();
    } on WorkError catch (e) {
      trouble = e.trouble;
    } catch (_) {
      trouble = WorkTrouble.odd;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _trouble = trouble == WorkTrouble.cancelled ? null : trouble;
    });
  }

  void _connect(Work work) => _run(() async {
        final app = AppState.of(context);
        final account = await work.connect(service, _token.text, current: () => mounted && work.active);
        if (!mounted) return;
        _token.clear();
        WorkPrefs.skip(app, service, false);
        setState(() => _renewing = null);
        toast(context, 'Connected to {account}'.tf({'account': account.name}));
      });

  void _signOut(Work work, WorkAccount a) => showChoices(
        context,
        title: 'Remove {account} from this device and your other synced devices?'.tf({'account': a.name}),
        choices: [Choice('Sign out of {account}'.tf({'account': a.name}), Lucide.x, () => _run(() => work.disconnect(a)), danger: true)],
      );

  String _wrong(WorkTrouble trouble) => switch (trouble) {
        WorkTrouble.signedOut || WorkTrouble.hidden || WorkTrouble.readOnly => '{app} didn’t accept that token. Copy it again, or make a new one.'.tf({'app': service.label}),
        _ => workTroubleWords(trouble, service),
      };

  @override
  Widget build(BuildContext context) {
    final t = context.tokens, app = AppState.of(context), work = WorkHere.of(app), name = {'app': service.label};
    if (!work.loaded) work.load().ignore();
    return ListenableBuilder(
      listenable: work,
      builder: (context, _) {
        final accounts = work.of(service), start = reader.tokenStart;
        return _WorkPage(title: service.label, children: [
          if (!work.loaded) PaneSection(title: 'Accounts'.t, children: BonedRow.many(2, label: 12, hint: 16)),
          if (accounts.isNotEmpty)
            PaneSection(
              title: 'Accounts'.t,
              description: accounts.length > 1 ? Text('Each link is opened with the first account that can.'.t) : null,
              children: [
                for (final a in accounts)
                  SettingRow(
                    key: ValueKey('work-account-${a.key}'),
                    icon: WorkFace(WorkPerson(a.name), size: 28),
                    label: a.name,
                    hint: a.who.isEmpty || a.who == a.name ? null : Text(a.who),
                    value: work.expired(a)
                        ? RowAction(disabled: _busy, onPress: () => setState(() => _renewing = a), child: Tr('Sign in again'))
                        : null,
                    control: RowAction(disabled: _busy, onPress: () => _signOut(work, a), child: Tr('Sign out')),
                  ),
              ],
            ),
          PaneSection(
            title: _renewing != null ? 'Sign in to {account} again'.tf({'account': _renewing!.name}) : accounts.isEmpty ? 'Connect {app}'.tf(name) : 'Add another account'.t,
            description: Text(reader.tokenHelp),
            footer: Text('Your token stays in the device vault and is used only with {app}. When you sign in to Uplink, your devices sync it with end-to-end encryption.'.tf(name)),
            children: [
              SettingRow(
                icon: AppIcon(Lucide.externalLink, size: 18),
                label: 'Make a token in {app}'.tf(name),
                onPress: () => Sms.instance.openLink(reader.tokenPage),
              ),
              SettingRowBox(
                child: GlacierInput(
                  key: const ValueKey('work-token'),
                  controller: _token,
                  type: GlacierInputType.password,
                  autoCorrect: false,
                  autoCapitalize: TextCapitalization.none,
                  ariaLabel: '{app} token'.tf(name),
                  placeholder: start.isEmpty ? '{app} token'.tf(name) : start,
                  onChange: (_) => setState(() => _trouble = null),
                  onSubmitted: (_) => _connect(work),
                ),
              ),
              SettingRow(
                key: const ValueKey('work-connect-token'),
                icon: AppIcon(Lucide.userPlus, size: 18),
                label: _busy ? 'Asking {app}…'.tf(name) : 'Connect'.t,
                disabled: _busy || _token.text.trim().isEmpty,
                onPress: () => _connect(work),
              ),
              if (_trouble case final trouble?)
                SettingRowBox(child: Text(_wrong(trouble), key: const ValueKey('work-problem'), style: pageText(t, t.fontSize('sm'), color: t.danger, height: 1.35))),
            ],
          ),
          if (accounts.isEmpty && WorkPrefs.skips(app, service))
            PaneSection(children: [
              SettingRow(
                label: 'Offer to connect in chats',
                hint: Text('Under a link that {app} would open.'.tf(name)),
                control: GlacierSwitch(checked: false, ariaLabel: 'Offer to connect in chats'.t, onCheckedChange: (_) => WorkPrefs.skip(app, service, false)),
              ),
            ]),
        ]);
      },
    );
  }
}
