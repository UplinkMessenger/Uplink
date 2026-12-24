import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:uplink_plugin_kit/manifest.dart';

/// Derived only from a checked module. The package supplies public values.
/// Changes to the service identity require a fresh connection, including
/// when an update retains the same plugin ID but changes destinations.
final class McpImageProvider {
  McpImageProvider(this.pack) : profile = pack.mcp!;
  final PluginPack pack;
  final McpModule profile;
  String get name => profile.provider;
  String get title => pack.name;
  Uri get endpoint => profile.endpoint;
  String get mediaDomain => profile.domain;
  String get issuer => profile.issuer;
  String get codexClient => profile.codexClient;
  String get clientId => profile.clientId;
  Uint8List get icon => pack.icon!;
  Uint8List? get cover => profile.cover;
  String get createLabel => 'Create with $title';
  String get accountLabel => '$title account';
  late final String identity = sha256
      .convert(
        utf8.encode(
          jsonEncode([
            name,
            pack.developer,
            title,
            endpoint.toString(),
            mediaDomain,
            issuer,
            codexClient,
            clientId,
            profile.tool,
            profile.statusTools,
          ]),
        ),
      )
      .toString();

  @override
  bool operator ==(Object other) => other is McpImageProvider && identical(other.pack, pack);
  @override
  int get hashCode => identityHashCode(pack);
}
