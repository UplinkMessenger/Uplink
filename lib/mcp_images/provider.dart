import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_plugin_sdk/plugin_manifest.dart';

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
  static int _next = 0;
  int open() => _next = (_next + 1) & 0xffffffff;

  core.PictureService service({String? id}) => (
    name: name,
    developer: pack.developer,
    title: title,
    endpoint: endpoint.toString(),
    domain: mediaDomain,
    issuer: issuer,
    codexClient: codexClient,
    clientId: id ?? clientId,
    tool: profile.tool,
    statusTools: profile.statusTools,
  );
  late final String identity = core.pictureIdentity(service());

  @override
  bool operator ==(Object other) => other is McpImageProvider && identical(other.pack, pack);
  @override
  int get hashCode => identityHashCode(pack);
}
