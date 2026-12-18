/// Portable tools are small interactive pages. They can see only the fields
/// and transient state of the current page. Each press has one explicit effect.
library;

import 'format.dart';
import 'media.dart';
import 'program.dart';

enum ToolSlot {
  list('list.header', 'Messages header'),
  composer('conversation.composer', 'Text composer'),
  workspace('workspace.menu', 'Workspace menu'),
  channel('workspace.chat.header', 'Workspace chat header'),
  call('call.controls', 'Call controls'),
  space('space.header', 'Active voice space header');

  const ToolSlot(this.wire, this.label);
  final String wire, label;
}

class ToolButton {
  const ToolButton._(this.label, this.target, this.value);
  final String label;
  final String? target; // null means copy
  bool get enqueue => target == 'music.add';
  final PluginProgram value;
}

class PluginTool {
  const PluginTool._(this.slots, this.inputs, this.initial, this.lines, this.buttons, this.pads, this.music);

  final List<ToolSlot> slots;
  final Map<String, String> inputs;
  final Map<String, Object> initial;
  final Map<String, PluginProgram> lines;
  final List<ToolButton> buttons;
  final List<SoundPad> pads;
  final MusicPanel? music;
  bool get usesCall => pads.isNotEmpty || music != null;
  static final _key = RegExp(r'^[a-z][a-z0-9]{0,23}$');

  factory PluginTool.parse(Object? raw) {
    Never bad(String why) => throw FormatException(why);
    String label(Object? s) {
      if (s is! String || s.isEmpty || s.length > 40 || !packTextOk(s)) bad('Use a label of 1 to 40 printable characters.');
      return s;
    }

    if (raw is! Map || raw.keys.any((k) => !const {'slots', 'inputs', 'state', 'lines', 'buttons', 'pads', 'music'}.contains(k))) {
      bad('Check the fields of this tool.');
    }
    final pads = raw.containsKey('pads') ? SoundPad.parse(raw['pads']) : const <SoundPad>[];
    final music = raw.containsKey('music') ? MusicPanel.parse(raw['music']) : null;
    final call = pads.isNotEmpty || music != null;
    Map fields(String key) {
      if (!raw.containsKey(key) && (key != 'lines' || call)) return const {};
      final value = raw[key];
      if (value is! Map || value.length > 6 || (!call && key == 'lines' && value.isEmpty)) {
        bad('Provide up to six $key entries and at least one output line.');
      }
      // Preview and signed release must lay out controls in the same order.
      if (value.keys.any((k) => k is! String)) bad('Use string keys.');
      final keys = value.keys.cast<String>().toList()..sort();
      return {for (final k in keys) k: value[k]};
    }

    final slots = <ToolSlot>[];
    final places = raw['slots'];
    if (places is! List || places.isEmpty || places.length > ToolSlot.values.length) bad('Choose where the tool appears.');
    for (final wire in places) {
      final slot = ToolSlot.values.where((s) => s.wire == wire).firstOrNull;
      if (slot == null || slots.contains(slot)) bad('Unknown or duplicate slot "$wire".');
      slots.add(slot);
    }
    if (call && (slots.any((slot) => slot != ToolSlot.call && slot != ToolSlot.space) || !slots.contains(ToolSlot.call))) {
      bad('Media tools require call.controls and may also use space.header.');
    }
    final bindings = <String, ValueType>{if (music != null) ...MusicPanel.bindings};
    final inputs = <String, String>{};
    final initial = <String, Object>{};
    for (final kind in ['inputs', 'state']) {
      for (final MapEntry(:key, :value) in fields(kind).entries) {
        if (key is! String || !_key.hasMatch(key) || bindings.containsKey(key)) bad('Use unique lowercase input and state IDs.');
        if (kind == 'inputs') {
          inputs[key] = label(value);
          bindings[key] = ValueType.text;
        } else {
          if (value is! int && value is! bool && value is! String) bad('Use a scalar initial state.');
          final literal = PluginProgram.compile([value], const {});
          initial[key] = literal.run(const {});
          bindings[key] = literal.type;
        }
      }
    }
    final lines = <String, PluginProgram>{};
    for (final MapEntry(:key, :value) in fields('lines').entries) {
      lines[label(key)] = PluginProgram.compile(value, bindings);
    }
    final buttons = <ToolButton>[];
    for (final MapEntry(:key, :value) in fields('buttons').entries) {
      if (value is! Map || value.length != 1) bad('Each button must have exactly one action.');
      final target = value.keys.single;
      final program = PluginProgram.compile(value.values.single, bindings);
      if (target == 'music.add') {
        if (music == null || program.type != ValueType.text) bad('Queueing a song requires a music panel and a text result.');
        buttons.add(ToolButton._(label(key), 'music.add', program));
      } else if (target == 'copy') {
        if (program.type != ValueType.text) bad('Copy expects text.');
        buttons.add(ToolButton._(label(key), null, program));
      } else {
        if (target is! String || !initial.containsKey(target) || bindings[target] != program.type) {
          bad('Check the state ID and result type for "$key".');
        }
        buttons.add(ToolButton._(label(key), target, program));
      }
    }
    if (initial.containsKey('copy')) bad('The state ID "copy" is reserved.');
    return PluginTool._(
      List.unmodifiable(slots),
      Map.unmodifiable(inputs),
      Map.unmodifiable(initial),
      Map.unmodifiable(lines),
      List.unmodifiable(buttons),
      pads,
      music,
    );
  }
}

/// Each page or preview creates a fresh, ephemeral session. The host
/// supplies the music snapshot and authorizes each explicit effect.
class ToolSession {
  ToolSession(this.tool)
    : _values = {
        ...tool.initial,
        for (final key in tool.inputs.keys) key: '',
        if (tool.music != null) ...const MusicSnapshot().values,
      };
  final PluginTool tool;
  final Map<String, Object> _values;
  static const inputLimit = 200;

  void updateMusic(MusicSnapshot snapshot) {
    if (tool.music == null) throw StateError('No music panel.');
    _values.addAll(snapshot.values);
  }

  String queueText(int index) {
    final button = tool.buttons[index];
    if (!button.enqueue) throw ArgumentError.value(index);
    return (button.value.run(_values) as String).trim();
  }

  void edit(String key, String value) {
    if (!tool.inputs.containsKey(key)) throw ArgumentError.value(key);
    _values[key] = String.fromCharCodes(value.runes.take(inputLimit));
  }

  Map<String, String> get lines => {for (final entry in tool.lines.entries) entry.key: entry.value.run(_values).toString()};

  /// The host labels every live copy action with this exact value, regardless
  /// of the developer's button label. Match the clipboard gate's UTF-16 limit.
  String copyText(int index) {
    final button = tool.buttons[index];
    if (button.target != null) throw ArgumentError.value(index);
    final text = button.value.run(_values) as String;
    if (text.length <= inputLimit) return text;
    final end = text.codeUnitAt(inputLimit - 1);
    return text.substring(0, end >= 0xd800 && end <= 0xdbff ? inputLimit - 1 : inputLimit);
  }

  String? press(int index) {
    final button = tool.buttons[index];
    if (button.enqueue) throw StateError('Use queueText for a music request.');
    if (button.target == null) return copyText(index);
    _values[button.target!] = button.value.run(_values);
    return null;
  }
}
