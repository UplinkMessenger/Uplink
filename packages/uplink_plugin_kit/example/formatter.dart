import 'dart:io';

import 'package:uplink_plugin_kit/sdk.dart';

/// Run with dart example/formatter.dart > labelmaker.uplinkplugin
void main() {
  final label = Expr<String>.read('label').trim.upper;
  final tool = ToolBuilder(
    slots: const [ToolSlot.list, ToolSlot.channel],
    inputs: const {'label': 'Project name'},
    lines: {'Label': label, 'Length': label.length},
    buttons: {'Copy label': ToolAction.copy(label)},
  );
  final checked = tool.check({
    'id': 'labelmaker',
    'version': '1.0.0',
    'name': 'Project label',
    'tagline': 'Make a short uppercase project label',
    'description': 'Type a project name to see the uppercase version and copy the result.',
    'symbol': 'tag',
    'hue': 'blue',
    'shelf': 'tools',
    'labels': ['work'],
  });
  if (!checked.ok) throw FormatException(checked.issues.join('\n'));
  stdout.add(checked.canonical!);
}
