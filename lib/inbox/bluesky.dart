import 'social_client.dart';

/// Bluesky DMs use an app password with direct messages enabled.
/// The core resolves the handle and keeps only the refresh session.
class Bluesky extends SocialClient {
  Bluesky({this.entryway = 'https://bsky.social', this.plc = 'https://plc.directory', super.client, super.soon})
    : super(id: 'bluesky', name: 'Bluesky', options: {'entryway': entryway, 'plc': plc});

  /// The handle resolver and DID directory, replaced by loopback servers in tests.
  final String entryway;
  final String plc;

  Future<void> signIn(String handle, String appPassword) async {
    await request('begin', {'handle': handle, 'password': appPassword});
  }
}
