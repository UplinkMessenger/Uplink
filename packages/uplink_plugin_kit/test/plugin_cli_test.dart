// Runs bin/uplink_plugin.dart as an author would: a plugin that fails its checks never overwrites the last good build.
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:uplink_plugin_kit/canonical.dart';

void main() {
  test('check and build share the validator and never replace output on invalid input', () async {
    final directory = Directory.systemTemp.createTempSync('plugin-cli-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final input = File('${directory.path}/pulse.json');
    final output = File('${directory.path}/pulse.uplinkplugin');
    final pack = {
      'format': 'ghost-plugin/3',
      'id': 'pulse',
      'version': '1.0.0',
      'name': 'Pulse',
      'tagline': 'Test shake',
      'description': 'A gentle nudge as you type.',
      'shelf': 'messages',
      'labels': ['replies'],
      'hue': 'blue',
      'permissions': [
        {'permission': 'perm.composer.typing'},
        {
          'permission': 'perm.renderer.write',
          'scope': {'surfaces': ['window.content'], 'operations': ['shake']},
        },
      ],
      'rules': {
        'effects': [
          {
            'operation': 'shake',
            'on': 'composer.typed',
            'surface': 'window.content',
            'durationMs': 90,
            'amplitudeX': 2,
            'amplitudeY': 1,
          },
        ],
      },
    };
    input.writeAsStringSync(jsonEncode(pack));
    Future<ProcessResult> run(List<String> args) =>
        Process.run(Platform.resolvedExecutable, ['bin/uplink_plugin.dart', ...args]);
    final build = ['build', input.path, output.path];
    final result = await run(build);
    expect(result.exitCode, 0, reason: result.stderr.toString());
    expect(result.stdout, contains('perm.renderer.write'));
    expect(output.readAsBytesSync(), canonicalBytes(pack));
    expect((await run(['check', output.path])).exitCode, 0);
    expect((await run(['check', output.path, '--submission'])).exitCode, 1);
    input.writeAsStringSync(jsonEncode({...pack, 'permissions': []}));
    final invalid = await run(build);
    expect(invalid.exitCode, 1);
    expect(invalid.stderr, contains('bad_effect'));
    expect(output.readAsBytesSync(), canonicalBytes(pack));
  });
}
