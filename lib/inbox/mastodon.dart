import 'package:uplink_core/uplink_core.dart' as core;

import '../site.dart';
import 'social_client.dart';

/// The browser opens the server's authorization page. The account owner
/// copies the code back into Uplink for the core to finish signing in.
class Mastodon extends SocialClient {
  Mastodon({super.client, super.soon}) : super(id: 'mastodon', name: 'Mastodon', options: const {'site': siteUrl});

  static String serverOf(String said) => core.mastodonServer(said);

  Future<String?> begin(String said) async => await request('begin', {'server': said}) as String?;

  Future<void> sendCode(String code) async {
    await request('code', {'code': code});
  }
}
