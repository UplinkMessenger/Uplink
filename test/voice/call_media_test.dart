import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/voice/spotify_lossless.dart' show Drift;
import 'package:uplink_voice/recording.dart' show RecordingMix;

void main() {
  final cases = jsonDecode(File('native/core/vectors/call_media_v1.json').readAsStringSync()) as Map;

  test('the mix keeps the changes that were audible at each sample', () {
    final mix = RecordingMix();
    addTearDown(mix.dispose);
    const voices = ['a', 'b'];
    for (final row in (cases['mix'] as List).cast<List>()) {
      final who = row[1] as String, at = row[3] as int;
      switch (row[0]) {
        case 'fader':
          mix.setFader(who, (row[2] as num).toDouble(), at, among: voices);
        case 'mute':
          mix.setMuted(who, row[2] as bool, at, among: voices);
        case 'solo':
          mix.setSolo(who, row[2] as bool, at, among: voices);
        default:
          fail('Unknown mixer control');
      }
      expect([mix.revision, mix.gain('a'), mix.gain('b')], row.sublist(4));
    }
    for (final who in voices) {
      expect([for (final p in mix.points(who)) [p.sample, p.gain]], cases['points'][who]);
    }
    expect(mix.gainAt('a', 19), 0);
    expect(mix.gainAt('a', 20), 1.25);
    mix.clear();
    expect(mix.points('a'), isEmpty);
    expect(mix.gain('a'), 1);
  });

  test('clock drift changes one stereo frame at the smallest step', () {
    for (final row in (cases['drift'] as List).cast<List>()) {
      final samples = Int16List.fromList((row[0] as List).cast<int>());
      expect(Drift.fewer(samples), row[1]);
      expect(Drift.more(samples), row[2]);
    }
  });
}
