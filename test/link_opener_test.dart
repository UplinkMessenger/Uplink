import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/platform.dart';

// GMFB-111 (tintin, Windows 0.13.7): "when I press add the bot to your server it opens file explorer in documents
// folder". Windows opened links with explorer, which can't read an address with & or %20 in it.
void main() {
  test('Go Live opens only the selected Discord channel and falls back to its web address', () async {
    final attempts = <String>[];
    var native = true;
    Future<bool> open(String guild, String channel) => MacPlatform.openDiscordChannel(
      guild, channel,
      openNative: (uri) async {
        attempts.add(uri);
        return native;
      },
      openWeb: (uri) async {
        attempts.add(uri);
        return true;
      },
    );
    expect(await open('123', '456'), isTrue);
    expect(attempts, ['discord://-/channels/123/456']);
    native = false;
    attempts.clear();
    expect(await open('123', '789'), isTrue);
    expect(attempts, ['discord://-/channels/123/789', 'https://discord.com/channels/123/789']);
    attempts.clear();
    for (final bad in ['', '0', '@me', '2/4', '1?go', '3#4', ' 22', '-1']) {
      expect(await open(bad, '456'), isFalse);
      expect(await open('123', bad), isFalse);
    }
    expect(attempts, isEmpty);
    expect(await MacPlatform.openLink('discord://-/channels/123/456'), isFalse);
  });

  test('on Windows a link goes to the shell\'s handler for addresses, whole; elsewhere to open or xdg-open', () {
    // A link with & and %20 in it, as the Discord bot's invite was.
    const invite = 'https://discord.com/oauth2/authorize?client_id=9&scope=bot%20applications.commands&permissions=1024';
    expect(invite, contains('&'));
    void opens(bool windows, bool mac, String exe, List<String> args) {
      final (e, a) = MacPlatform.linkOpener(invite, windows: windows, mac: mac);
      expect(e, exe);
      expect(a, args);
    }

    opens(true, false, 'rundll32', ['url.dll,FileProtocolHandler', invite]);
    opens(false, true, 'open', [invite]);
    opens(false, false, 'xdg-open', [invite]);
  });
}
