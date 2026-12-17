import 'package:flutter/services.dart';

/// A pack of still WebP or animated PNG stickers, sent as picture messages.
class StickerPack {
  const StickerPack(this.id, this.name, this.stickers);
  final String id;
  final String name;

  /// The stickers' assets, in the order the pack keeps them.
  final List<String> stickers;
}

/// The packs' names, in the order they are offered. A pack with no pictures is not offered.
const _names = {'uplink': 'Uplink', 'love': 'Love', 'party': 'Party', 'sweet': 'Sweet', 'mischief': 'Mischief'};

/// Chats can reference stickers by name, including retired Ghost stickers.
/// Only the packs in [_names] are offered in the picker.
final stickerAssets = _readAssets();

Future<Map<String, String>> _readAssets() async {
  try {
    final assets = (await AssetManifest.loadFromAssetBundle(rootBundle)).listAssets();
    return Map<String, String>.unmodifiable({
      for (final asset in assets)
        if ((asset.startsWith('assets/stickers/') || asset.startsWith('assets/legacy/ghost/')) &&
            (asset.endsWith('.webp') || asset.endsWith('.png')))
          stickerName(asset): asset,
    });
  } catch (_) {
    return const {};
  }
}

final _packs = stickerAssets.then((assets) {
  final packs = <StickerPack>[];
  for (final e in _names.entries) {
    final stickers = assets.values.where((a) => a.startsWith('assets/stickers/${e.key}/')).toList()..sort();
    if (stickers.isNotEmpty) packs.add(StickerPack(e.key, e.value, stickers));
  }
  return packs;
});

Future<List<StickerPack>> stickerPacks() => _packs;

/// A sticker's name as it travels: its pack and its number (`love-03`), from its asset.
String stickerName(String asset) {
  final parts = asset.split('/');
  return '${parts[parts.length - 2]}-${parts.last.replaceAll('.webp', '').replaceAll('.png', '')}';
}

Future<String?> stickerAsset(String name) async => (await stickerAssets)[name];
