/// Runtime and baseline environment provenance for visual, pixel, and geometry reference tests.
///
/// Records OS, Dart/Flutter SDK versions, text/graphics renderer, and bundled font families so any
/// reference mismatch can be traced to host differences rather than masked by loosened tolerances.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// Path to the checked-in reference provenance manifest beside the editor fixtures.
const String referenceEnvironmentManifestPath = 'test/editor/reference_environment.json';

/// Snapshot of the environment executing the current test run.
class TestEnvironmentInfo {
  const TestEnvironmentInfo({
    required this.os,
    required this.osVersion,
    required this.flutterVersion,
    required this.flutterFrameworkRevision,
    required this.flutterEngineRevision,
    required this.dartVersion,
    required this.renderer,
    required this.fontManifestSha256,
    required this.loadedFontFamilies,
  });

  final String os;
  final String osVersion;
  final String flutterVersion;
  final String flutterFrameworkRevision;
  final String flutterEngineRevision;
  final String dartVersion;
  final String renderer;
  final String fontManifestSha256;
  final List<String> loadedFontFamilies;

  /// One-line reproducibility stamp suitable for test logs and failure diagnostics.
  String summary() {
    final flutter = flutterVersion.isEmpty ? 'unknown' : flutterVersion;
    final engine = flutterEngineRevision.isEmpty ? '' : ' (engine $flutterEngineRevision)';
    final dartShort = dartVersion.split(' ').first;
    return 'os=$os ($osVersion) | flutter=$flutter$engine | dart=$dartShort | '
        'renderer=$renderer | fonts=${loadedFontFamilies.length} families (manifest:${fontManifestSha256.substring(0, 12)})';
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'os': os,
        'osVersion': osVersion,
        'flutterVersion': flutterVersion,
        'flutterFrameworkRevision': flutterFrameworkRevision,
        'flutterEngineRevision': flutterEngineRevision,
        'dartVersion': dartVersion,
        'renderer': renderer,
        'fontManifestSha256': fontManifestSha256,
        'loadedFontFamilies': loadedFontFamilies,
      };
}

/// Reads the checked-in baseline manifest ([referenceEnvironmentManifestPath]).
Map<String, dynamic> loadReferenceEnvironmentManifest() =>
    jsonDecode(File(referenceEnvironmentManifestPath).readAsStringSync()) as Map<String, dynamic>;

/// SHA-256 hex digest of a file on disk.
String sha256OfFile(String path) => sha256.convert(File(path).readAsBytesSync()).toString();

/// Captures the current test host's OS, SDK, renderer, and loaded fonts.
TestEnvironmentInfo currentTestEnvironment({Iterable<String> loadedFontFamilies = const <String>[]}) {
  const flutterVersion = String.fromEnvironment('FLUTTER_VERSION');
  const frameworkRev = String.fromEnvironment('FLUTTER_FRAMEWORK_REVISION');
  const engineRev = String.fromEnvironment('FLUTTER_ENGINE_REVISION');
  final os = Platform.operatingSystem;
  final textEngine = switch (os) {
    'macos' => 'CoreText',
    'linux' => 'FreeType+HarfBuzz',
    'windows' => 'DirectWrite',
    _ => os,
  };
  final families = loadedFontFamilies.toSet().toList()..sort();
  return TestEnvironmentInfo(
    os: os,
    osVersion: Platform.operatingSystemVersion,
    flutterVersion: flutterVersion.isNotEmpty ? flutterVersion : (Platform.environment['FLUTTER_VERSION'] ?? ''),
    flutterFrameworkRevision: frameworkRev,
    flutterEngineRevision: engineRev,
    dartVersion: Platform.version,
    renderer: 'flutter_tester (Skia software + $textEngine)',
    fontManifestSha256: sha256OfFile('test/assets/fonts.yaml'),
    loadedFontFamilies: families,
  );
}
