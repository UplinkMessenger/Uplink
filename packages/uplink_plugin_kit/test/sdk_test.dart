// The builders authors use, in packages/uplink_plugin_kit/lib/sdk.dart, and what is refused: permissions a plugin did
// not declare, bad programs, and reading another plugin's data.
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:uplink_plugin_kit/sdk.dart';

void main() {
  Map<String, dynamic> source() => jsonDecode(jsonEncode(starterTool('standup')));
  PackParse check(Map<String, dynamic> m) => parsePackJson(m, appVersion: '0.14.4');

  test('the legacy spaces dialect migrates without confusing it with typing effects', () {
    final old = source()
      ..['format'] = spacesFormat
      ..['permissions'] = []
      ..['rules'] = {'spaces': ['channels', 'quiet']};
    final parsed = check(old).pack!;
    expect(parsed.effects, isNull);
    final upgraded = check(migratePack(parsed)).pack!;
    expect(upgraded.portable, isTrue);
    expect(upgraded.permissions, {PackPermission.spaces});
    expect(upgraded.spaces, {'channels', 'quiet'});
    expect(upgraded.readsMessages, isFalse);
    final mixed = {...old, 'rules': {'spaces': ['channels'], 'effects': []}};
    expect(check(mixed).ok, isFalse);
  });

  test('call tool permissions cover exactly the chosen capabilities', () {
    final board = check(starterBoard('stagecues')).pack!;
    expect(board.permissions, {PackPermission.tool, PackPermission.sounds});
    final music = check(starterMusic('listeningroom')).pack!;
    expect(music.permissions, {PackPermission.tool, PackPermission.music, PackPermission.dj});
    final session = ToolSession(music.tool!)..edit('track', ' song ');
    expect(session.queueText(0), 'song');
    expect(() => session.press(0), throwsStateError);
    session.updateMusic(const MusicSnapshot(playing: true, live: true, waiting: 3));
    expect(session.lines, {'On deck': '3 waiting', 'Status': 'Playing'});
    for (final change in <void Function(dynamic)>[
      (m) => m['permissions'].remove('call.dj'),
      (m) => m['permissions'].add('call.sounds'),
      (m) => m['rules']['tool']['slots'].add('composer'),
      (m) => m['rules']['tool']['music']['provider'] = 'https://example.org',
      (m) => m['rules']['tool']['music']['host'] = false,
      (m) => m['rules']['tool']['buttons']['Request a song']['music.add'] = [
        ['read', 'music.playing'],
      ],
    ]) {
      final m = jsonDecode(jsonEncode(starterMusic('musicdemo')));
      change(m);
      expect(check(m).errors, isNotEmpty, reason: m.toString());
    }
  });

  test('pads validate sample data, lengths and stock names before playback', () {
    final m = jsonDecode(jsonEncode(starterBoard('stagecues')));
    final tool = m['rules']['tool'];
    tool['pads'] = [
      SoundPad.pcm('Click', [127, 128, 129]).toJson(),
    ];
    final bytes = check(m).pack!.tool!.pads.single.wave();
    expect(ascii.decode(bytes.take(4).toList()), 'RIFF');
    expect(bytes.skip(44).take(3), [127, 128, 129]);
    for (final bad in [
      {'stock': '../path'},
      {'pcm': 'bad!'},
      {'pcm': ''},
      {'pcm': base64Encode(List.filled(SoundPad.maxSamples + 1, 128))},
      {'stock': 'ding', 'pcm': 'AAAA'},
    ]) {
      tool['pads'] = [
        {'label': 'Cue', ...bad},
      ];
      expect(check(m).errors, isNotEmpty);
    }
  });

  test('message and form builders preserve the module boundary and report full paths', () {
    final meta = source()
      ..remove('rules')
      ..remove('permissions');
    final text = MessageBuilder.text;
    final result = MessageBuilder(
      compute: {'alert': text.contains(Expr.literal('open')).choose(Expr.literal('Available'), Expr.literal(''))},
      card: 'alert',
    ).check(meta);
    expect(result.pack!.permissions, {PackPermission.messages, PackPermission.card});
    expect(result.pack!.rules.compute['alert']!.run({'text': 'open'}), 'Available');
    final bad = MessageBuilder(compute: {'total': MessageBuilder.detail('missing')}).check(meta);
    expect(bad.errors.single.path, 'rules.messages.compute.total');
    final draft = const FormBuilder(
      fields: [
        PackField('color', 'Color', FormFieldKind.choice, true, ['Red', 'Green']),
      ],
      template: 'Selected {color}',
    ).check(meta);
    expect(draft.pack!.form!.render({'color': 'Red'}), 'Selected Red');
    expect(draft.pack!.permissions, {PackPermission.write});
  });

  test('the copy preview and host agree at the UTF-16 limit', () {
    final raw = source();
    raw['rules']['tool']['buttons'] = {
      'Copy': {
        'copy': [
          ['read', 'minutes'],
        ],
      },
    };
    final session = ToolSession(check(raw).pack!.tool!)..edit('minutes', '${'a' * 199}😀');
    expect(session.press(0), 'a' * 199);
  });

  test('a page has its own state and copy returns a value to the host', () {
    final pack = check(source()).pack!;
    final tool = pack.tool!;
    expect(pack.readsMessages, isFalse);
    expect(pack.permissions, {PackPermission.copy, PackPermission.tool});
    final s = ToolSession(tool)..edit('minutes', '39');
    expect(s.lines['Time per person'], '19 min');
    int button(String label) => tool.buttons.indexWhere((b) => b.label == label);
    s.press(button('Add person'));
    expect(s.press(button('Copy time')), '13 min');
    for (var i = 0; i < 4; i++) {
      s.press(button('Remove person'));
    }
    expect(s.lines['People'], '1');
    expect(ToolSession(tool).lines, {'People': '2', 'Time per person': '0 min'});
    expect(() => s.edit('people', '10'), throwsArgumentError);
  });

  test('fail closed on undeclared, surplus or unknown permissions, modules and UI', () {
    for (final permissions in [
      ['ui.tool'],
      ['ui.tool', 'copy', 'links'],
      ['network'],
      ['copy'],
    ]) {
      expect(check(source()..['permissions'] = permissions).ok, isFalse);
    }
    for (final update in [
      {
        'slots': ['workspace.menu', 'workspace.menu'],
      },
      {
        'slots': ['window.overlay'],
      },
      {
        'state': {'copy': 3},
      },
      {
        'buttons': {
          'Read': {
            'copy': [
              ['read', 'history'],
            ],
          },
        },
      },
      {
        'buttons': {
          'Reset': {
            'people': ['oops'],
          },
        },
      },
      {'script': 'do something'},
      {
        'inputs': {'people': 'Name'},
      },
      {'lines': {}},
    ]) {
      final raw = source();
      raw['rules']['tool'].addAll(update);
      expect(check(raw).errors.first.code, 'bad_tool', reason: '$update');
    }
    final mixed = source();
    mixed['rules']['messages'] = {};
    expect(check(mixed).errors.single.code, 'bad_module');
    expect(check(source()..['rules'] = {'future': {}}).errors.single.code, 'bad_module');
    expect(check(source()..['format'] = packFormat).ok, isFalse);
    expect(check(source()..['format'] = formFormat).ok, isFalse);
    expect(check(source()..['links'] = []).ok, isFalse);
    expect(check(source()..['settings'] = []).ok, isFalse);
  });

  test('programs reject invalid instructions before execution', () {
    for (final program in [
      [],
      [1, 2],
      [
        ['add'],
      ],
      [
        'x',
        3,
        ['mul'],
      ],
      [
        true,
        1,
        'two',
        ['if'],
      ],
      [
        ['read', 'unknown'],
      ],
      [
        ['read', 'text', 'extra'],
      ],
      [
        ['jump', 0],
      ],
      [
        ['fetch'],
      ],
      [1.2],
      [null],
      [90000001],
      ['a\nb'],
      ['x' * 201],
      [
        1,
        for (var i = 0; i < 64; i++) ['text'],
      ],
    ]) {
      expect(() => PluginProgram.compile(program, const {}), throwsFormatException, reason: '$program');
    }
  });

  test('typed Dart expressions compile to bounded portable operations', () {
    Object run(Expr e) => PluginProgram.compile(e.steps, const {}).run(const {});
    final a = Expr.literal(12), b = Expr.literal(5);
    expect(run((a * b + b - a) ~/ b), 10);
    expect(run(a % b), 2);
    expect(run(a ~/ Expr.literal(0)), 0);
    expect(run(Expr.literal(90000000) * a), 90000000);
    final word = Expr.literal('  Hello ').trim.lower;
    expect(
      run(word.contains(Expr.literal('ll')).and(word.startsWith(Expr.literal('he'))).choose(word.upper, Expr.literal('no'))),
      'HELLO',
    );
    expect(run(a.lessThan(b).not.or(a.equal(b))), true);
    expect(run(Expr.literal('🥭').length), 1);
    expect(run(Expr.literal('3.0').number), 0);
    expect(run(Expr.literal(' -2 ').number), -2);
    final repeat = [
      for (var i = 0; i < 14; i++) ...[
        'x' * 200,
        if (i > 0) ['concat'],
      ],
    ];
    expect(PluginProgram.compile(repeat, const {}).run({}).toString(), hasLength(PluginProgram.maxText));
  });

  test('computed tags cannot read other plugins, host data or each other', () {
    final m = source()..['permissions'] = ['sms.read', 'ui.card'];
    for (final name in ['secret', 'history', 'tag.unknown', 'tag.second']) {
      m['rules'] = {
        'messages': {
          'card': 'first',
          'compute': {
            'first': [
              ['read', name],
            ],
            'second': ['hello'],
          },
        },
      };
      expect(check(m).errors.first.code, 'bad_program');
    }
    m['rules'] = {
      'messages': {
        'card': 'first',
        'compute': {
          'first': [
            ['read', 'text'],
            ['upper'],
          ],
        },
      },
    };
    expect(check(m).ok, isTrue);
    expect(check(m..['permissions'] = ['sms.read']).errors.single.code, 'needs_permission');
  });

  test('CLI initializes, checks and builds canonical bytes, refuses invalid output', () async {
    final dir = Directory.systemTemp.createTempSync('uplink-sdk-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = '${dir.path}/source.json', out = '${dir.path}/plugin.uplinkplugin';
    Future<ProcessResult> cli(List<String> args) => Process.run(Platform.resolvedExecutable, ['bin/uplink_plugin.dart', ...args]);
    expect((await cli(['init', 'sampletool', file])).exitCode, 0);
    expect((await cli(['check', file])).exitCode, 0);
    expect((await cli(['check', file, '--submission'])).exitCode, 1);
    expect((await cli(['build', file, out])).exitCode, 0);
    expect(File(out).readAsBytesSync(), parsePack(File(file).readAsBytesSync(), appVersion: '0.14.4').canonical);
    expect((await cli(['build', file, out])).exitCode, 64);
    File(file).writeAsStringSync('bad');
    expect((await cli(['build', file, out, '--force'])).exitCode, 1);
    expect(parsePack(File(out).readAsBytesSync(), appVersion: '0.14.4').ok, isTrue);
  });
}
