// The GitHub plugin's settings: its accounts, signing in with a code or a token, and signing out.
// The row is added by lib/plugins/github.dart. The accounts are kept by lib/github/github.dart.
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart' show PluginSession;

import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../github/github.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../me/me.dart' show networkOf;
import '../../sms.dart';
import '../common/common.dart';
import '../people/me.dart' show NetworkMark;

class GitHubAccountsRow extends StatelessWidget implements PaneRow {
  const GitHubAccountsRow({super.key, required this.session});
  final PluginSession session;

  @override
  Widget build(BuildContext context) {
    final github = GitHub.forUser(AppState.of(context).choice('acct_address', ''));
    return SettingRow(
      key: const ValueKey('github-accounts'),
      icon: NetworkMark(networkOf('github')),
      label: 'GitHub accounts',
      hint: const Text('Sign in to one or more accounts for private previews.'),
      onPress: () => push<void>(context, (_) => GitHubAccountsPage(github: github, active: () => session.deviceActive)),
    );
  }
}

class GitHubAccountsPage extends StatefulWidget {
  const GitHubAccountsPage({super.key, required this.github, required this.active});
  final GitHub github;
  final bool Function() active;

  @override
  State<GitHubAccountsPage> createState() => _GitHubAccountsPageState();
}

class _GitHubAccountsPageState extends State<GitHubAccountsPage> {
  static const _deviceUrl = 'https://github.com/login/device';
  final _token = TextEditingController();
  bool _busy = false;
  bool _showToken = false;
  String? _code, _problem;
  int _attempt = 0;
  GitHub get github => widget.github;

  @override
  void initState() {
    super.initState();
    _run((_) => github.load());
  }

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function(bool Function()) run) async {
    if (_busy) return;
    final attempt = ++_attempt;
    bool current() => core.workLoginCurrent(mounted: mounted, attempt: attempt, current: _attempt,
        signedIn: mounted && github.active, active: mounted && widget.active());
    if (!current()) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    String? error;
    try {
      await run(current);
    } catch (e) {
      error = e is GitHubProblem ? e.message : GitHubProblem.offline.message;
    }
    if (!mounted || attempt != _attempt) return;
    setState(() {
      _busy = false;
      _code = null;
      _problem = error;
    });
  }

  Future<void> _open(String url) async {
    try {
      if (await Sms.instance.openLink(url)) return;
    } on PlatformException {
      // The user can still finish sign-in in another browser.
    }
    if (mounted) toast(context, 'Open $url in your browser.');
  }

  Future<bool> _copyCode(String code) async {
    try {
      await Clipboard.setData(ClipboardData(text: code));
      return true;
    } on PlatformException {
      if (mounted && _code == code) toast(context, 'Couldn’t copy the code. Enter it manually.');
      return false;
    }
  }

  void _signIn({required bool browser}) => _run((current) async {
    final action = core.workLoginAction(service: 'github', browser: browser, input: browser ? '' : _token.text, busy: false, active: current());
    if (action == 'stop') return;
    if (action != 'browser' && action != 'connect') throw GitHubProblem.refused;
    final login = action == 'browser'
        ? await github.signIn(
            current: current,
            showCode: (code) async {
              setState(() => _code = code);
              if (await _copyCode(code) && current()) await _open(_deviceUrl);
            },
          )
        : await github.connect(_token.text, current: current);
    if (!mounted || !current()) return;
    _token.clear();
    toast(context, 'Signed in as @$login');
  });

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GhostPage(
      title: 'GitHub accounts',
      body: SettingsPaneScope(
        finder: SettingsFinder(),
        child: ListenableBuilder(
          listenable: github,
          builder: (context, _) {
            final accounts = github.accounts;
            if (!github.active || !widget.active()) return const Center(child: Text('GitHub previews are off.'));
            return ListView(
              padding: EdgeInsetsDirectional.fromSTEB(
                t.space(4),
                t.space(2),
                t.space(4),
                t.space(8) + MediaQuery.paddingOf(context).bottom,
              ),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                if (accounts.isNotEmpty)
                  PaneSection(
                    title: 'On this device',
                    description: const Text('Uplink checks each account for access to the link.'),
                    children: [
                      for (final account in accounts)
                        SettingRow(
                          key: ValueKey('github-account-${account.id}'),
                          icon: NetworkMark(networkOf('github')),
                          label: '@${account.login}',
                          hint: account.expired ? const Text('Sign in again') : null,
                          control: RowAction(
                            disabled: _busy,
                            onPress: () => _run((_) => github.disconnect(account.id)),
                            child: const Text('Sign out'),
                          ),
                        ),
                    ],
                  ),
                if (github.clientId.isNotEmpty)
                  PaneSection(
                    title: _code != null
                        ? 'Your sign-in code'
                        : accounts.isEmpty
                        ? 'Sign in'
                        : 'Add another account',
                    description: Text(
                      _code == null
                          ? 'Uplink will copy a one-time code and open GitHub in your browser. Choose your account and paste the code to approve.'
                          : 'Enter this code at github.com/login/device. Return here after you approve access.',
                    ),
                    children: [
                      if (_code case final code?) ...[
                        SettingRow(
                          icon: AppIcon(Lucide.copy, size: 18),
                          label: 'Copy code',
                          value: Text(code),
                          onPress: () => _copyCode(code),
                        ),
                        SettingRow(
                          icon: AppIcon(Lucide.externalLink, size: 18),
                          label: 'Open GitHub again',
                          hint: const Text('Waiting for approval…'),
                          onPress: () => _open(_deviceUrl),
                        ),
                        SettingRow(
                          label: 'Cancel',
                          onPress: () => setState(() {
                            _attempt++;
                            _busy = false;
                            _code = null;
                          }),
                        ),
                      ] else ...[
                        SettingRow(
                          icon: NetworkMark(networkOf('github')),
                          label: _busy ? 'Connecting to GitHub…' : 'Sign in with GitHub',
                          disabled: _busy,
                          onPress: () => _signIn(browser: true),
                        ),
                        if (github.installationUrl case final url?)
                          SettingRow(
                            icon: AppIcon(Lucide.externalLink, size: 18),
                            label: 'Choose private repositories',
                            hint: const Text('Install Uplink Link Previews on GitHub for the repositories you want to preview.'),
                            onPress: () => _open(url),
                          ),
                        SettingRow(
                          label: _showToken ? 'Hide other sign-in options' : 'Other sign-in options',
                          disabled: _busy,
                          onPress: () => setState(() {
                            _showToken = !_showToken;
                            if (!_showToken) _token.clear();
                          }),
                        ),
                      ],
                    ],
                  ),
                if (_code == null && (_showToken || github.clientId.isEmpty))
                  PaneSection(
                    title: 'Sign in with a fine-grained token',
                    description: const Text(
                      'Choose only the repositories you need. Metadata is enough for repository cards. Allow read access to Issues, Pull requests or Contents for their details and commits.',
                    ),
                    children: [
                      SettingRow(
                        icon: AppIcon(Lucide.externalLink, size: 18),
                        label: 'Create a token on GitHub',
                        onPress: () => _open(
                          'https://github.com/settings/personal-access-tokens/new?name=Uplink+previews&issues=read&pull_requests=read&contents=read',
                        ),
                      ),
                      SettingRowBox(
                        child: GlacierInput(
                          key: const ValueKey('github-token'),
                          controller: _token,
                          type: GlacierInputType.password,
                          autoCorrect: false,
                          autoCapitalize: TextCapitalization.none,
                          ariaLabel: 'GitHub personal access token',
                          placeholder: 'github_pat_…',
                          onChange: (_) => setState(() {}),
                          onSubmitted: (_) => _signIn(browser: false),
                        ),
                      ),
                      SettingRow(
                        key: const ValueKey('github-connect'),
                        icon: AppIcon(Lucide.userPlus, size: 18),
                        label: _busy
                            ? 'Checking GitHub…'
                            : accounts.isEmpty
                            ? 'Sign in'
                            : 'Add account',
                        disabled: _busy || _token.text.trim().isEmpty,
                        onPress: () => _signIn(browser: false),
                      ),
                    ],
                  ),
                if (_problem case final problem?) Text(problem, style: pageText(t, t.fontSize('sm'), color: t.danger)),
                SizedBox(height: t.space(3)),
                Text(
                  'Private previews stay on this device. Signing out removes the account here. You can also revoke access in GitHub settings.',
                  style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.4),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
