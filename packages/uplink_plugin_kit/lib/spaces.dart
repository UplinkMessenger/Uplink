/// Declarative, host-rendered collections. No provider data is passed to a pack.
const spacesFormat = 'ghost-plugin/3';

Set<String> parseSpaces(Map pack) {
  final rules = pack['rules'];
  if (pack['format'] != spacesFormat || rules is! Map || rules.length != 1) {
    throw const FormatException('Provide rules.spaces alone.');
  }
  for (final key in ['permissions', 'links', 'settings']) {
    final value = pack[key];
    if (key != 'permissions' && !pack.containsKey(key)) continue;
    if (value is! List || value.isNotEmpty) {
      throw FormatException('Spaces cannot request $key.');
    }
  }
  final items = rules['spaces'];
  const allowed = {'channels', 'pins', 'notes', 'tasks', 'quiet'};
  if (items is! List ||
      !items.contains('channels') ||
      items.length > allowed.length ||
      !items.every(allowed.contains) ||
      items.toSet().length != items.length) {
    throw const FormatException(
      'Choose channels and optionally pins, notes, tasks and quiet, once each.',
    );
  }
  return Set<String>.unmodifiable(items.cast<String>());
}

/// The SDK wire format keeps the module name separate from its parameters.
/// A legacy file called this ghost-plugin/3, also used for typing effects.
/// Never infer the module from the version alone.
Set<String> parseSpaceModule(Map pack) {
  final module = pack['rules']['spaces'];
  final permissions = pack['permissions'];
  if (module is! Map || module.length != 1 || !module.containsKey('features') ||
      permissions is! List || permissions.length != 1 || permissions.single != 'ui.spaces' ||
      pack.containsKey('settings') || pack.containsKey('links')) {
    throw const FormatException('Use only ui.spaces and rules.spaces.features.');
  }
  return parseSpaces({
    'format': spacesFormat,
    'permissions': [],
    'rules': {'spaces': module['features']},
  });
}
