/// A service's own sign-in page, shown in the app's sign-in window (lib/ui/inbox/sign_in_page.dart): where it is, how to tell
/// that the person is signed in, and what makes up the sign-in. The view itself knows none of this (on a Mac
/// macos/Runner/SignInPage.swift): it is told.
class SignInPage {
  const SignInPage({required this.url, required this.site, this.hosts = const [], this.done, this.script, this.detour, this.kept = const [], this.from});

  /// Whether this app can show one: said as it starts (lib/desktop/main.dart). On a Mac; elsewhere the browser's sign-in
  /// is copied, as before.
  static bool here = false;

  /// The page opened, and the site whose cookies are the sign-in.
  final String url;
  final String site;

  /// The sites the page may go to, with all under them. A link to anywhere else opens in the person's browser. None: any
  /// at all, where a company's own sign-in may come between (Slack's); the address above the page always says where it is.
  final List<String> hosts;

  /// The addresses that come after signing in, where the cookies alone don't tell: some are there before the service has
  /// finished asking things of the person. A regular expression both here and there read alike.
  final String? done;

  /// Reads what of the sign-in is no cookie, by name; null while there is none. Runs only where [done] matches.
  final String? script;

  /// An address only the service's own app opens, and where to go instead: `match`, `to`, and `take`, whose group is put at
  /// the end of it.
  final Map<String, String>? detour;

  /// The cookies that name the browser and not the person: kept while the app runs, for the next try.
  final List<String> kept;

  /// What the helper calls the site the cookies are of, where it takes more than one (Messenger's `site`).
  final String? from;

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

const _others = ['accounts.google.com', 'appleid.apple.com'];

const messengerPage = SignInPage(
  url: 'https://www.facebook.com/',
  site: 'facebook.com',
  hosts: ['facebook.com', 'messenger.com', 'meta.com', 'fbsbx.com'],
  // The front page or the messages: the front page looks the same signed out, but has no such cookies then.
  done: r'^https://(www|web)\.facebook\.com/(home\.php|messages(/[^?#]*)?)?([?#].*)?$',
  kept: ['datr'],
  from: 'facebook',
);

const instagramPage = SignInPage(
  url: 'https://www.instagram.com/accounts/login/',
  site: 'instagram.com',
  hosts: ['instagram.com', 'facebook.com', 'meta.com', 'fbsbx.com'],
  // "Save your login info?" comes after signing in, and needs no answer.
  done: r'^https://www\.instagram\.com/(accounts/onetap/?|direct/[^?#]*)?([?#].*)?$',
  kept: ['mid', 'ig_did', 'datr'],
);

const xPage = SignInPage(url: 'https://x.com/i/flow/login', site: 'x.com', hosts: ['x.com', 'twitter.com', ..._others], kept: ['guest_id']);

/// Google's, for Google Messages (lib/gm/google_signin.dart has the address). It may pass through the person's own country's
/// Google, YouTube and a company's sign-in, so it is held to no site; it ends on Google Messages, which gives the last cookie.
const googlePage = SignInPage(
  url: 'https://accounts.google.com/AccountChooser?continue=https://messages.google.com/web/config',
  site: 'google.com',
  done: r'^https://messages\.google\.com/',
);

/// Slack's page has every way into a workspace: a code by email, Google, Apple, or the workspace's own address and its
/// company's sign-in. Every workspace opened in it comes with a token of its own, kept by Slack's web app beside its name.
const slackPage = SignInPage(
  url: 'https://slack.com/signin',
  site: 'slack.com',
  done: r'^https://app\.slack\.com/',
  script: '''
try {
  const teams = JSON.parse(localStorage.getItem('localConfig_v2') || '{}').teams || {};
  const found = {};
  for (const id of Object.keys(teams)) if (/^xoxc-/.test(teams[id].token || '')) found[id] = teams[id].token;
  return Object.keys(found).length ? found : null;
} catch (e) {
  return null;
}''',
  // Slack would rather open its desktop app.
  detour: {'match': r'^slack:|^https://[^/?#]+/ssb/redirect', 'take': r'(?:^slack://|[?&]team=)([TE][A-Z0-9]+)', 'to': 'https://app.slack.com/client/'},
);
