import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';

/// A compiled plugin with no imports from the app. The action reads the
/// current composer snapshot and leaves the draft untouched.
class DraftSize extends UplinkPlugin {
  const DraftSize() : super(id: 'draftsize', name: 'Draft length');

  @override
  String get description => 'Count the Unicode code points in a draft.';

  @override
  List<SlotFill> get slots => [
    Slots.composer.fill(
      (place, prefs) => [
        if (place.text.isNotEmpty)
          PluginAction(label: name, icon: icon, run: (host) => host.say('${place.text.runes.length} code points')),
      ],
    ),
  ];
}
