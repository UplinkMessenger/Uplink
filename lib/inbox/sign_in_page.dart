import 'package:uplink_core/uplink_core.dart' as core;

/// A service's own sign-in page, shown in the app's sign-in window (lib/ui/inbox/sign_in_page.dart): where it is, how to tell
/// that the person is signed in, and what makes up the sign-in. The view itself knows none of this (on a Mac
/// macos/Runner/SignInPage.swift): it is told.
class SignInPage {
  const SignInPage._(this._service);
  final String _service;

  static final _pages = <String, core.LoginPage>{};
  core.LoginPage get _page => _pages[_service] ??= core.loginPage(_service)!;

  /// The device has an embedded sign-in view.
  static bool here = false;

  String get url => _page.url;
  String get site => _page.site;
  List<String> get hosts => _page.hosts;
  String? get done => _page.done;
  List<String> get kept => _page.kept;
  String? get from => _page.from;
  String? get script => _page.teams ? _readTeams : null;
  Map<String, String>? get detour {
    final route = _page.detour;
    return route == null ? null : {'match': route.pattern, 'take': route.take, 'to': route.target};
  }

  Map<String, Object?> asked({required List<String> needed, Set<String>? taken}) => {
    'url': url,
    'site': site,
    'hosts': hosts,
    'needed': needed,
    'taken': [...?taken],
    'done': ?done,
    'script': ?script,
    'detour': ?detour,
    'kept': kept,
  };
}

/// The sign-in a page ended with: the site's cookies, what [SignInPage.script] read, and the name the page's browser goes
/// by, under which the session is used from then on.
class PageSignIn {
  const PageSignIn({required this.cookies, this.values = const {}, this.agent = ''});

  factory PageSignIn.of(Map<Object?, Object?> m) {
    Map<String, String> words(Object? v) => {for (final e in ((v as Map?) ?? const {}).entries) '${e.key}': '${e.value}'};
    return PageSignIn(cookies: words(m['cookies']), values: words(m['values']), agent: '${m['agent'] ?? ''}');
  }

  final Map<String, String> cookies;
  final Map<String, String> values;
  final String agent;
}

const messengerPage = SignInPage._('messenger');
const instagramPage = SignInPage._('instagram');
const xPage = SignInPage._('twitter');
const googlePage = SignInPage._('google');
const slackPage = SignInPage._('slack');

/// Read by the native view while it has the service's page open.
const _readTeams = '''
try {
  const teams = JSON.parse(localStorage.getItem('localConfig_v2') || '{}').teams || {};
  const found = {};
  for (const id of Object.keys(teams)) if (/^xoxc-/.test(teams[id].token || '')) found[id] = teams[id].token;
  return Object.keys(found).length ? found : null;
} catch (e) {
  return null;
}''';
