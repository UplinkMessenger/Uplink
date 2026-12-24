// Which plugin may make images (lib/mcp_images/host.dart): only one reviewed exactly as installed. Permission ends when
// the account changes or the plugin is switched off, replaced or removed.

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/mcp_images/host.dart';
import 'package:ghost_messaging/mcp_images/session.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import '../support/mcp_images.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('only a supported provider with a matching reviewed install can create images', () {
    final app = AppState()..set('plugin_artroom', 'on');
    expect(shippedPlugins.any((p) => p.id == 'artroom'), isFalse);
    expect(authorizeMcpImages(app), isNull);
    for (final plugin in [
      imagePack(source: PluginSource.dev),
      imagePack(approved: false),
      imagePack(paused: true),
      imagePack(digest: 'unrelated'),
    ]) {
      expect(reviewedImageProvider(plugin), isNull);
    }
    final second = reviewedImageProvider(imagePack(id: 'studio', name: 'Studio', domain: 'example.com', tool: 'create_image'))!;
    expect(second.profile.tool, 'create_image');
    expect(second.endpoint.host, 'images.example.com');
    expect(second.identity, isNot(fixtureProvider.identity));
    final pack = imagePack().pack;
    expect(pack.readsMessages, isFalse);
    expect(packReaches(pack).first.label, contains('Art Room'));
    expect(packAdds(pack).join(' '), contains('sticker'));
    expect(pack.permissions, {PackPermission.mcpImages});
  });

  test('account changes, switching off, replacement and removal retire pending grants', () {
    final app = chatWithImagePlugin();
    final registry = PluginRegistry.instance;
    final store = AppStore(app);
    final plugin = registry.plugins.single;
    final first = authorizeMcpImages(app)!;
    expect(first.provider.title, "Art Room");
    app.set('acct_address', 'new');
    expect(first.current(), isFalse);
    final active = authorizeMcpImages(app)!;
    final session = McpImageSession(active.provider, 'new', active.current);
    addTearDown(session.close);
    expect(session.current, isTrue);
    registry.setOn(plugin, store, false);
    expect(authorizeMcpImages(app), isNull);
    registry.setOn(plugin, store, true);
    expect(active.current(), isFalse);
    expect(session.current, isFalse);
    final beforeUpdate = authorizeMcpImages(app)!;
    expect(registry.replace(imagePack()), isNull);
    expect(beforeUpdate.current(), isFalse);
    final beforeRemove = authorizeMcpImages(app)!;
    expect(registry.uninstall(plugin.id), isTrue);
    expect(beforeRemove.current(), isFalse);
    expect(authorizeMcpImages(app), isNull);
  });
}
