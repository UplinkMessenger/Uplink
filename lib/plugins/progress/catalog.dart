import '../pack/checked.dart';
import 'old_school.dart';
import 'provider.dart';

/// Trusted native integrations. A name, publisher string or version alone is
/// never a capability. The marketplace adds screenshot hashes on submission.
/// Compare every other byte with the portable program reviewed for this build.
/// The installer separately checks the approval over the full, final file.
const progressProviders = <ProgressProvider>[OldSchoolHiscores()];
final _matches = Expando<ProgressProvider>();

ProgressProvider? progressProvider(PluginPack pack) {
  if (_matches[pack] case final match?) return match;
  for (final provider in progressProviders) {
    if (pack.id != provider.id || pack.version != provider.version || pack.developer != provider.publisher || pack.tool == null) {
      continue;
    }
    try {
      final hash = sha256Hex(canonicalBytes({...pack.json}..remove('shots')));
      if (hash == provider.programHash) return _matches[pack] = provider;
    } on ArgumentError {
      return null;
    }
  }
  return null;
}
