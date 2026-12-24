// Build the same locked compute crate for Flutter run, tests, and packaged
// apps. Flutter bundles, signs and resolves the asset for the target ABI.
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

Future<void> main(List<String> args) => build(args, (input, output) async {
  if (!input.config.buildCodeAssets) return;
  final code = input.config.code;
  final os = code.targetOS;
  final cpu = switch (code.targetArchitecture) {
    Architecture.arm64 => 'aarch64',
    Architecture.x64 => 'x86_64',
    Architecture.arm => 'armv7',
    _ => throw UnsupportedError('Unsupported search architecture: ${code.targetArchitecture}'),
  };
  final target = switch (os) {
    OS.macOS => '$cpu-apple-darwin',
    OS.iOS when cpu == 'aarch64' && code.iOS.targetSdk == IOSSdk.iPhoneSimulator => 'aarch64-apple-ios-sim',
    OS.iOS => '$cpu-apple-ios',
    OS.windows => '$cpu-pc-windows-msvc',
    OS.linux => '$cpu-unknown-linux-gnu',
    OS.android when cpu == 'armv7' => 'armv7-linux-androideabi',
    OS.android => '$cpu-linux-android',
    _ => throw UnsupportedError('Unsupported search platform: $os'),
  };
  final crate = input.packageRoot.resolve('../../native/uplink_compute/');
  for (final file in ['Cargo.toml', 'Cargo.lock', 'rust-toolchain.toml']) {
    output.dependencies.add(crate.resolve(file));
  }
  // Watch every module, including the independent operation bindings.
  await for (final file in Directory.fromUri(crate.resolve('src/')).list(recursive: true)) {
    if (file is File && file.path.endsWith('.rs')) output.dependencies.add(file.uri);
  }
  final out = input.outputDirectory.resolve('cargo/');
  final env = <String, String>{'CARGO_TARGET_DIR': out.toFilePath(), 'CARGO_PROFILE_RELEASE_STRIP': 'false'};
  final flags = <String>[];
  if (os == OS.android) {
    final cc = code.cCompiler!.compiler;
    final triple = cpu == 'armv7' ? 'armv7a-linux-androideabi' : target;
    final clang = cc.resolve('$triple${code.android.targetNdkApi}-clang${Platform.isWindows ? '.cmd' : ''}');
    env['CARGO_TARGET_${target.toUpperCase().replaceAll('-', '_')}_LINKER'] = clang.toFilePath();
    flags.addAll(['-C', 'link-arg=-Wl,-z,max-page-size=16384', '-C', 'link-arg=-Wl,-soname,libuplink_compute.so']);
  } else if (os == OS.iOS || os == OS.macOS) {
    final v = os == OS.iOS ? code.iOS.deploymentVersion : code.macOS.deploymentVersion;
    env[os == OS.iOS ? 'IPHONEOS_DEPLOYMENT_TARGET' : 'MACOSX_DEPLOYMENT_TARGET'] = '${v.major}.${v.minor}.${v.patch}';
  }

  final proc = await Process.run(
    'cargo',
    ['rustc', '--release', '--locked', '--lib', '--target', target, '--', ...flags],
    workingDirectory: crate.toFilePath(),
    environment: env,
  );
  if (proc.exitCode != 0) {
    throw StateError('Native compute build failed for $target. Check rustup target add $target.\n${proc.stderr}');
  }
  final library = os.dylibFileName('uplink_compute');
  output.assets.code.add(
    CodeAsset(
      package: input.packageName,
      name: 'compute/native_search_io.dart',
      file: out.resolve('$target/release/$library'),
      linkMode: DynamicLoadingBundled(),
    ),
  );
});
