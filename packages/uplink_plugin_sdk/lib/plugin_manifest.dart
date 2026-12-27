/// Flutter's typed view of a file accepted by the host. The public builder and the screens use the same classes.
library;

import 'dart:convert';

import 'package:uplink_plugin_kit/format.dart';
import 'package:uplink_plugin_kit/manifest.dart';
import 'package:uplink_plugin_kit/phrases.dart';

export 'package:uplink_plugin_kit/manifest.dart' hide parsePack, parsePackJson;
export 'package:uplink_plugin_kit/phrases.dart';
export 'package:uplink_plugin_kit/png.dart';
export 'package:uplink_plugin_kit/format.dart';

List<String> _strings(Object? value) => value == null ? const [] : List<String>.unmodifiable(value as List);
Iterable<Map> _entries(Object? list) => (list as List? ?? const []).cast<Map>();

PackWhen? _when(Map? m) {
  if (m == null) return null;
  final setting = m['setting'];
  return PackWhen(
    from: List.unmodifiable(_strings(m['from']).map(packSenderOf).toSet()),
    tagged: _strings(m['tagged']), untagged: _strings(m['untagged']), section: m['section'],
    setting: setting is Map ? setting['key'] : setting, settingIs: setting is Map ? setting['is'] : null,
  );
}

PackRow? _row(Map? row) {
  if (row == null) return null;
  final face = row['face'] as Map?;
  return PackRow(
    value: row['value'], caption: row['caption'], faceName: face?['name'],
    faceColor: face == null ? null : int.parse((face['color'] as String).substring(1), radix: 16),
    end: row['end'], word: row['word'], tap: row['tap'],
  );
}

PackRules _rules(Map rules) {
  List<Phrase> phrases(Object? values) => List.unmodifiable(_strings(values).map(Phrase.compile));
  final tags = [
    for (final tag in _entries(rules['tags']))
      PackTagRule(
        tag: tag['tag'], any: phrases(tag['any']), anyGiven: tag.containsKey('any'), atLeast: tag['atLeast'] ?? 1,
        all: phrases(tag['all']), none: phrases(tag['none']), wordsFrom: tag['wordsFrom'], when: _when(tag['when']),
        detail: tag['detail'] is String ? tag['detail'] : null,
        detailFrom: tag['detail'] is Map ? tag['detail']['from'] : null,
      ),
  ];
  final bindings = <String, ValueType>{
    'text': ValueType.text,
    for (final tag in tags) ...{'tag.${tag.tag}': ValueType.text, 'has.${tag.tag}': ValueType.flag},
  };
  return PackRules(
    tags: List.unmodifiable(tags),
    compute: Map.unmodifiable({
      for (final entry in (rules['compute'] as Map? ?? const {}).entries)
        entry.key as String: PluginProgram.compile(entry.value, bindings),
    }),
    card: rules['card'],
    sections: List.unmodifiable([
      for (final section in _entries(rules['sections']))
        PackSection(
          key: section['key'], label: section['label'], icon: section['icon'], kind: section['kind'],
          leavesMain: section['leavesMain'] ?? true, takes: _when(section['takes']) ?? const PackWhen(), row: _row(section['row']),
        ),
    ]),
    actions: List.unmodifiable([
      for (final action in _entries(rules['actions']))
        PackAction(
          id: action['id'], label: action['label'], icon: action['icon'], verb: action['do'], slots: _strings(action['slots']),
          when: _when(action['when']), text: action['text'], say: action['say'], to: action['to'], url: action['url'],
        ),
    ]),
    incoming: List.unmodifiable([
      for (final incoming in _entries(rules['incoming']))
        PackIncoming(section: incoming['in'], verbs: _strings(incoming['do']), setting: incoming['setting'], when: _when(incoming['when'])),
    ]),
  );
}

Object? _freeze(Object? value) => switch (value) {
  Map() => Map<String, Object?>.unmodifiable(value.map((k, v) => MapEntry(k as String, _freeze(v)))),
  List() => List<Object?>.unmodifiable(value.map(_freeze)),
  _ => value,
};

/// Only called after the host has checked the exact bytes. No approval or version decision is made here.
PluginPack pluginView(Map<String, dynamic> top) {
  final rules = top['rules'] as Map;
  final format = top['format'];
  final spaces = rules['spaces'];
  // A built-in declaration has one exact core.<id> entry. CoreFeature checks
  // it, and the plugin receives no permissions to run portable actions.
  final feature = format == coreFormat ? CoreFeature.parse(top) : null;
  return PluginPack(
    id: top['id'], version: top['version'], name: top['name'], tagline: top['tagline'], description: top['description'],
    symbol: top['symbol'] ?? 'puzzle', hue: top['hue'], shelf: top['shelf'], labels: _strings(top['labels']),
    icon: top['icon'] == null ? null : base64Decode(top['icon']),
    permissions: feature != null ? const <PackPermission>{} : Set.unmodifiable({
      for (final permission in top['permissions'] as List? ?? const [])
        if (permission is String) PackPermission.byWire(permission)!,
    }),
    links: _strings(top['links']), shots: _strings(top['shots']), developer: top['developer'], support: top['support'],
    whatsNew: top['whatsNew'], minApp: top['minApp'],
    settings: List.unmodifiable([
      for (final s in _entries(top['settings']))
        PackSetting(
          type: s['type'], key: s['key'], label: s['label'], hint: s['hint'], icon: s['icon'],
          fallback: s['default'] == true, choice: s['default'] is String ? s['default'] : null, placeholder: s['placeholder'],
          options: List.unmodifiable([for (final o in _entries(s['options'])) SettingOption(o['value'], o['label'], o['hint'])]),
        ),
    ]),
    rules: _rules(rules['messages'] ?? (format == packFormat ? rules : const {})),
    form: rules.containsKey('form') ? PackForm.parse({...top, 'format': formFormat}) : null,
    tool: rules.containsKey('tool') ? PluginTool.parse(rules['tool']) : null,
    spaces: Set.unmodifiable(_strings(spaces is Map ? spaces['features'] : spaces)),
    effects: format == effectFormat && spaces == null ? EffectPlan.parse(top) : null,
    core: feature,
    mcp: rules.containsKey('mcp') ? McpModule.parse(top['id'], rules['mcp']) : null,
    json: _freeze(top) as Map<String, Object?>,
  );
}
