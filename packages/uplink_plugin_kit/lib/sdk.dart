/// Author portable Uplink plugins in Dart. Only the generated, checked
/// instruction lists travel to clients. Dart code runs on the builder's machine.
library;

import 'format.dart';
import 'manifest.dart';

export 'format.dart';
export 'manifest.dart';

/// A typed expression emits stack instructions in evaluation order.
final class Expr<T extends Object> {
  Expr._(List<Object> steps) : steps = List.unmodifiable(steps);
  Expr.literal(T value) : this._([value]);
  Expr.read(String key)
    : this._([
        ['read', key],
      ]);
  final List<Object> steps;

  Expr<R> _apply<R extends Object>(String op, [Expr? b]) => Expr._([
    ...steps,
    ...?b?.steps,
    [op],
  ]);
  Expr<bool> equal(Expr<T> other) => _apply('eq', other);
  Expr<String> asText() => _apply('text');
}

extension TextCode on Expr<String> {
  Expr<String> get upper => _apply('upper');
  Expr<String> get lower => _apply('lower');
  Expr<String> get trim => _apply('trim');
  Expr<int> get length => _apply('length');
  Expr<int> get number => _apply('number');
  Expr<String> operator +(Expr<String> b) => _apply('concat', b);
  Expr<bool> contains(Expr<String> b) => _apply('contains', b);
  Expr<bool> startsWith(Expr<String> b) => _apply('starts', b);
}

extension NumberCode on Expr<int> {
  Expr<int> operator +(Expr<int> b) => _apply('add', b);
  Expr<int> operator -(Expr<int> b) => _apply('sub', b);
  Expr<int> operator *(Expr<int> b) => _apply('mul', b);
  Expr<int> operator ~/(Expr<int> b) => _apply('div', b);
  Expr<int> operator %(Expr<int> b) => _apply('mod', b);
  Expr<bool> greaterThan(Expr<int> b) => _apply('gt', b);
  Expr<bool> lessThan(Expr<int> b) => _apply('lt', b);
}

extension FlagCode on Expr<bool> {
  Expr<bool> and(Expr<bool> b) => _apply('and', b);
  Expr<bool> or(Expr<bool> b) => _apply('or', b);
  Expr<bool> get not => _apply('not');
  Expr<T> choose<T extends Object>(Expr<T> yes, Expr<T> no) => Expr._([
    ...steps,
    ...yes.steps,
    ...no.steps,
    ['if'],
  ]);
}

abstract final class MusicData {
  static final title = Expr<String>.read('music.title');
  static final artist = Expr<String>.read('music.artist');
  static final playing = Expr<bool>.read('music.playing');
  static final waiting = Expr<int>.read('music.waiting');
  static final live = Expr<bool>.read('music.live');
}

final class ToolAction {
  ToolAction.set(this.target, this.expression);
  ToolAction.enqueue(Expr<String> link) : this.set('music.add', link);
  ToolAction.copy(Expr<String> value) : this.set('copy', value);
  final String target;
  final Expr expression;
}

/// A single tool module with inferred permissions. Call [check] before writing
/// [PackParse.canonical] or sending the JSON to a development instance.
final class ToolBuilder {
  const ToolBuilder({
    required this.slots,
    this.lines = const {},
    this.pads = const [],
    this.music,
    this.inputs = const {},
    this.state = const {},
    this.buttons = const {},
  });
  final List<ToolSlot> slots;
  final List<SoundPad> pads;
  final MusicPanel? music;
  final Map<String, String> inputs;
  final Map<String, Object> state;
  final Map<String, Expr> lines;
  final Map<String, ToolAction> buttons;

  Map<String, Object?> manifest(Map<String, Object?> metadata) => {
    ...metadata,
    'format': sdkFormat,
    'permissions': [
      'ui.tool',
      if (buttons.values.any((b) => b.target == 'copy')) 'copy',
      if (pads.isNotEmpty) 'call.sounds',
      if (music != null) 'call.music',
      if (music?.host == true) 'call.dj',
    ],
    'rules': {
      'tool': {
        'slots': [for (final slot in slots) slot.wire],
        if (pads.isNotEmpty) 'pads': [for (final pad in pads) pad.toJson()],
        if (music != null) 'music': music!.toJson(),
        if (inputs.isNotEmpty) 'inputs': inputs,
        if (state.isNotEmpty) 'state': state,
        if (lines.isNotEmpty) 'lines': {for (final line in lines.entries) line.key: line.value.steps},
        if (buttons.isNotEmpty)
          'buttons': {
            for (final button in buttons.entries) button.key: {button.value.target: button.value.expression.steps},
          },
      },
    },
  };

  PackParse check(Map<String, Object?> metadata, {String appVersion = '', bool submission = false}) =>
      parsePackJson(manifest(metadata), appVersion: appVersion, submission: submission);
}

/// Build message rules from the same JSON fragments as existing plugins.
/// Other effects (sort, move, copy, write, links, mute, markread) must be
/// requested explicitly and the validator checks the exact set.
final class MessageBuilder {
  const MessageBuilder({this.rules = const {}, this.compute = const {}, this.card, this.permissions = const {}});
  static final text = Expr<String>.read('text');
  static Expr<String> detail(String tag) => Expr<String>.read('tag.$tag');
  static Expr<bool> has(String tag) => Expr<bool>.read('has.$tag');

  final Map<String, Object?> rules;
  final Map<String, Expr> compute;
  final String? card;
  final Set<PackPermission> permissions;

  Map<String, Object?> manifest(Map<String, Object?> metadata) => {
    ...metadata,
    'format': sdkFormat,
    'permissions': {'sms.read', if (card != null) 'ui.card', ...permissions.map((p) => p.wire)}.toList(),
    'rules': {
      'messages': {
        ...rules,
        if (compute.isNotEmpty) 'compute': {for (final e in compute.entries) e.key: e.value.steps},
        if (card != null) 'card': card,
      },
    },
  };

  PackParse check(Map<String, Object?> metadata, {String appVersion = '', bool submission = false}) =>
      parsePackJson(manifest(metadata), appVersion: appVersion, submission: submission);
}

/// Build a workspace draft. The host substitutes the fields and previews
/// the result before inserting it into a composer selected by the user.
final class FormBuilder {
  const FormBuilder({required this.fields, required this.template});
  final List<PackField> fields;
  final String template;

  Map<String, Object?> manifest(Map<String, Object?> metadata) => {
    ...metadata,
    'format': sdkFormat,
    'permissions': ['write'],
    'rules': {
      'form': {
        'template': template,
        'fields': [
          for (final field in fields)
            {
              'id': field.id,
              'label': field.label,
              'kind': field.kind.name,
              if (!field.required) 'required': false,
              if (field.choices.isNotEmpty) 'choices': field.choices,
            },
        ],
      },
    },
  };

  PackParse check(Map<String, Object?> metadata, {String appVersion = '', bool submission = false}) =>
      parsePackJson(manifest(metadata), appVersion: appVersion, submission: submission);
}

/// Request Uplink-managed workspace collections. The program never gets
/// the selected channels, saved messages, private notes or provider tokens.
final class SpacesBuilder {
  const SpacesBuilder(this.features);
  final Set<String> features;
  Map<String, Object?> manifest(Map<String, Object?> metadata) => {
    ...metadata,
    'format': sdkFormat,
    'permissions': ['ui.spaces'],
    'rules': {
      'spaces': {'features': features.toList()},
    },
  };
  PackParse check(Map<String, Object?> metadata, {String appVersion = '', bool submission = false}) =>
      parsePackJson(manifest(metadata), appVersion: appVersion, submission: submission);
}

/// Create one image connection from public service metadata.
final class McpImagesBuilder {
  const McpImagesBuilder({
    required this.domain, required this.endpoint, this.tool = 'generate_image', this.statusTools = const [],
    this.issuer, this.codexClient, this.clientId, this.cover,
  });
  final String domain, endpoint, tool;
  final List<String> statusTools;
  final String? issuer, codexClient, clientId, cover;

  Map<String, Object?> manifest(Map<String, Object?> metadata) => {
    ...metadata,
    'format': sdkFormat,
    'minApp': metadata['minApp'] ?? McpModule.minimum,
    'permissions': ['mcp.images'],
    'rules': {
      'mcp': {
        'provider': metadata['id'], 'domain': domain, 'endpoint': endpoint, 'tool': tool,
        if (statusTools.isNotEmpty) 'statusTools': statusTools,
        'issuer': ?issuer, 'codexClient': ?codexClient, 'clientId': ?clientId, 'cover': ?cover,
      },
    },
  };
  PackParse check(Map<String, Object?> metadata, {String appVersion = '', bool submission = false}) =>
      parsePackJson(manifest(metadata), appVersion: appVersion, submission: submission);
}

/// Upgrade the wire format of a previously checked pack, without touching
/// approvals, IDs, version numbers or settings. Issue a new version for release.
Map<String, Object?> migratePack(PluginPack pack) {
  if (!pack.portable && pack.spaces.isNotEmpty) return SpacesBuilder(pack.spaces).manifest(pack.json);
  if (pack.portable || pack.effects != null || pack.core != null) return pack.json;
  return {
    ...pack.json,
    'format': sdkFormat,
    if (pack.readsMessages) ...{
      'permissions': ['sms.read', ...pack.permissions.map((p) => p.wire)],
      'rules': {'messages': pack.json['rules']},
    },
  };
}

/// A complete, editable tool, including transient state, a field and a branch.
Map<String, Object?> starterTool(String id) {
  final people = Expr<int>.read('people');
  final total = Expr<String>.read('minutes').number;
  final one = Expr.literal(1);
  final share = (total ~/ people).asText() + Expr.literal(' min');
  return ToolBuilder(
    slots: const [ToolSlot.workspace, ToolSlot.call, ToolSlot.composer],
    inputs: const {'minutes': 'Minutes available'},
    state: const {'people': 2},
    lines: {'People': people, 'Time per person': share},
    buttons: {
      'Add person': ToolAction.set('people', people + one),
      'Remove person': ToolAction.set('people', people.greaterThan(one).choose(people - one, one)),
      'Copy time': ToolAction.copy(share),
    },
  ).manifest({
    'id': id,
    'name': 'Meeting timer',
    'version': '1.0.0',
    'tagline': 'Split meeting time between speakers',
    'description': 'Enter a meeting length and adjust the number of people to see how many whole minutes each speaker has.',
    'symbol': 'clock',
    'hue': 'blue',
    'shelf': 'tools',
    'labels': ['work'],
  });
}

/// An original board can mix stock sounds with PCM supplied by the builder.
Map<String, Object?> starterBoard(String id) =>
    const ToolBuilder(
      slots: [ToolSlot.call, ToolSlot.space],
      pads: [
        SoundPad.stock('Welcome', 'tada'),
        SoundPad.stock('Applause', 'applause'),
        SoundPad.stock('Ready?', 'drumroll'),
        SoundPad.stock('Time is up', 'ding'),
      ],
    ).manifest({
      'id': id,
      'version': '1.0.0',
      'name': 'Stage cues',
      'tagline': 'Play short sounds during a call',
      'description':
          'Tap a cue to play it for other people who have the same plugin enabled. Change the volume or mute sounds on this device.',
      'symbol': 'megaphone',
      'hue': 'amber',
      'shelf': 'tools',
      'labels': ['events'],
    });

/// The author defines the inputs, calculated labels and queue buttons.
/// The host owns sharing, the music transport and the queue.
Map<String, Object?> starterMusic(String id) =>
    ToolBuilder(
      slots: const [ToolSlot.call, ToolSlot.space],
      music: const MusicPanel.spotify(host: true),
      inputs: const {'track': 'Spotify track link'},
      lines: {
        'On deck': MusicData.live.choose(MusicData.waiting.asText() + Expr.literal(' waiting'), Expr.literal('Waiting for a DJ')),
        'Status': MusicData.playing.choose(Expr.literal('Playing'), Expr.literal('Idle')),
      },
      buttons: {'Request a song': ToolAction.enqueue(Expr<String>.read('track').trim)},
    ).manifest({
      'id': id,
      'version': '1.0.0',
      'name': 'Listening room',
      'tagline': 'Build a shared playlist in a circle call',
      'description':
          'Speakers can queue Spotify tracks and control playback. A DJ can explicitly share their desktop player with the call.',
      'symbol': 'play',
      'hue': 'green',
      'shelf': 'tools',
      'labels': ['events'],
    });
