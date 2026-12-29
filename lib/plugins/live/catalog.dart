import '../pack/checked.dart';
import 'google_authorization.dart';
import 'network.dart';
import 'provider.dart';
import 'providers/obs.dart';
import 'providers/twitch.dart';
import 'providers/youtube.dart';

const _youtubeScope = 'https://www.googleapis.com/auth/youtube.readonly';

/// The only binding between installed programs and trusted service code.
/// Auth origins and scopes are compiled into Uplink, never read from JSON.
const liveProviders = <LiveProvider>[TwitchProvider(), YouTubeLiveProvider(), ObsProvider()];
const liveSignIns = <String, LiveOAuth>{
  'twitch': LiveOAuth(
    loginUrl: 'https://id.twitch.tv/oauth2/authorize',
    tokenUrl: 'https://id.twitch.tv/oauth2/token',
    scope: '',
    port: 42857,
    loopback: 'localhost',
    // Uplink's public PKCE registration. Independent builds can supply their own ID.
    clientId: String.fromEnvironment('UPLINK_TWITCH_CLIENT_ID', defaultValue: 'e3m8z8mmuamwdoa12kx4hdjedzdlc6'),
  ),
  'youtubelive': LiveOAuth(
    loginUrl: 'https://accounts.google.com/o/oauth2/v2/auth',
    tokenUrl: 'https://oauth2.googleapis.com/token',
    scope: _youtubeScope,
    signInLabel: 'Sign in with Google',
    desktopOnly: true,
    android: GoogleAuthorization(clientId: '795744202187-cjjpv55bk2afab5rnhommqdntsicron0.apps.googleusercontent.com', scope: _youtubeScope),
    keyField: 'apiKey',
    clientId: String.fromEnvironment('UPLINK_YOUTUBE_CLIENT_ID', defaultValue: '795744202187-o0mdmmhduopbe2utm34o0e117tq1lrkk.apps.googleusercontent.com'),
    extra: {'access_type': 'offline', 'prompt': 'consent'},
  ),
};

final _cache = Expando<LiveProvider>();
LiveProvider? liveProvider(PluginPack pack) {
  if (_cache[pack] case final cached?) return cached;
  for (final p in liveProviders) {
    if (pack.id != p.id || pack.developer != p.publisher || pack.version != p.version || pack.tool == null) continue;
    try {
      // The marketplace adds the hashes of its screenshot files. Approval
      // still covers the final full digest, including the screenshots.
      final hash = sha256Hex(canonicalBytes({...pack.json}..remove('shots')));
      if (hash == p.programHash) return _cache[pack] = p;
    } on ArgumentError {
      return null;
    }
  }
  return null;
}
