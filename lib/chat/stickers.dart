import 'package:flutter/services.dart';
import 'package:uplink_core/uplink_core.dart' as core;

/// A pack of still WebP or animated PNG stickers, sent as picture messages.
class StickerPack {
  const StickerPack(this.id, this.name, this.stickers);
  final String id;
  final String name;

  /// The stickers' assets, in the order the pack keeps them.
  final List<String> stickers;
}

/// The core resolves names in old messages separately from the packs offered today.
final _catalogue = _load();

Future<core.StickerCatalogue> _load() async {
  try {
    final assets = (await AssetManifest.loadFromAssetBundle(rootBundle)).listAssets();
    return core.stickerCatalogue(assets);
  } catch (_) {
    return (assets: const <core.ChatSticker>[], packs: const <core.ChatStickerPack>[]);
  }
}

final stickerAssets = _catalogue.then((catalogue) => Map<String, String>.unmodifiable({
  for (final sticker in catalogue.assets) sticker.name: sticker.asset,
}));

final _packs = _catalogue.then((catalogue) => [
  for (final p in catalogue.packs) StickerPack(p.id, p.name, p.stickers),
]);

Future<List<StickerPack>> stickerPacks() => _packs;

String stickerName(String asset) => core.stickerName(asset);

Future<String?> stickerAsset(String name) async => (await stickerAssets)[name];
