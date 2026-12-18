import 'dart:typed_data';

import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:uplink_plugin_kit/sdk.dart' show SpacesBuilder;

import 'market_fakes.dart' show billsJson;

/// Minimal test data for the host contract, independent of marketplace releases.
Map<String, Object?> sampleModule(String id) => billsJson(id: id)
  ..remove('settings')
  ..remove('links')
  ..['developer'] = 'matt'
  ..['name'] = 'Example module'
  ..['version'] = '1.0.0';

Uint8List coreBytes(String id) {
  final feature = CoreFeature.named(id)!;
  return canonicalBytes({
    ...sampleModule(id),
    'format': coreFormat,
    'shots': <String>[],
    'name': feature.title,
    'minApp': feature.minimum,
    'rules': {'core': id},
    'permissions': ['core.$id'],
  });
}

Map<String, Object?> collectionModule() =>
    const SpacesBuilder({'channels', 'pins', 'notes', 'tasks', 'quiet'}).manifest(sampleModule('collections'));

Map<String, Object?> effectModule() {
  Map<String, Object> toggle(String key) => {'type': 'toggle', 'key': key, 'label': key, 'default': true};
  Map<String, Object> choice(String key, List<String> items) => {
    'type': 'choice',
    'key': key,
    'label': key,
    'default': items.first,
    'options': [
      for (final item in items) {'value': item, 'label': item},
    ],
  };
  const trigger = {'on': 'composer.typed', 'surface': 'window.content', 'intensity': 'intensity'};
  return {
    ...sampleModule('sparkdemo'),
    'format': effectFormat,
    'permissions': [
      {'permission': 'perm.composer.typing'},
      {
        'permission': 'perm.renderer.write',
        'scope': {
          'surfaces': ['window.content'],
          'operations': ['particles', 'shake'],
        },
      },
      {
        'permission': 'perm.theme.read',
        'scope': {
          'tokens': ['accent'],
        },
      },
    ],
    'settings': [
      toggle('sparks'),
      toggle('shake'),
      choice('intensity', ['normal', 'subtle', 'extreme']),
      choice('palette', ['rainbow', 'accent']),
    ],
    'rules': {
      'effects': [
        {
          ...trigger,
          'operation': 'particles',
          'enabledBy': 'sparks',
          'durationMs': 520,
          'origin': 'composer.caret',
          'gravity': 600,
          'count': 9,
          'palette': 'palette',
        },
        {...trigger, 'operation': 'shake', 'enabledBy': 'shake', 'durationMs': 90, 'amplitudeX': 3, 'amplitudeY': 2},
      ],
    },
  };
}
