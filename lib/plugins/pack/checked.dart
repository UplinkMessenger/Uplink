/// A pack checked by the core and its data for Flutter.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_plugin_sdk/plugin_manifest.dart';

export 'package:uplink_plugin_sdk/plugin_manifest.dart';

Uint8List _bytes(List<int> bytes) => bytes is Uint8List ? bytes : Uint8List.fromList(bytes);

String sha256Hex(List<int> bytes) => core.checksumOf(bytes: _bytes(bytes), last: true).sha!;

Uint8List canonicalBytes(Object? json) {
  final checked = core.authorCheck(bytes: utf8.encode(jsonEncode(json)), app: '', submission: false);
  return checked.canonical ?? (throw ArgumentError('No canonical bytes for this package'));
}

String canonicalJson(Object? json) => utf8.decode(canonicalBytes(json));

PackParse parsePack(List<int> bytes, {required String appVersion, bool submission = false, bool checkMinApp = true}) {
  final source = _bytes(bytes);
  final checked = core.authorCheck(bytes: source, app: checkMinApp ? appVersion : '', submission: submission);
  return checkedPack(checked, source);
}

PackParse parsePackJson(Object? json, {required String appVersion, bool submission = false, bool checkMinApp = true}) {
  try {
    return parsePack(utf8.encode(jsonEncode(json)), appVersion: appVersion, submission: submission, checkMinApp: checkMinApp);
  } on JsonUnsupportedObjectError {
    return const PackParse(issues: [PackIssue('wrong_type', '', 'Use a JSON value with quoted object keys.')]);
  } catch (_) {
    return const PackParse(issues: [PackIssue('bad_json', '', 'This plugin could not be read as JSON.')]);
  }
}

List<PackIssue> lintPack(PluginPack pack) => parsePackJson(pack.json, appVersion: '').warnings.toList();

/// Construct the UI view only after the core accepted these exact bytes.
PluginPack? displayCheckedPack(Uint8List source) {
  try {
    return pluginView(jsonDecode(utf8.decode(source)) as Map<String, dynamic>);
  } catch (_) {
    return null;
  }
}

PackParse checkedPack(core.AuthorCheck check, Uint8List source) {
  PluginPack? pack;
  if (check.valid) {
    pack = displayCheckedPack(source);
    if (pack == null) {
      return PackParse(
        issues: const [PackIssue('bad_json', '', 'This plugin could not be displayed.')],
        canonical: check.canonical, sha256: check.sha256,
      );
    }
  }
  final issues = [
    for (final i in check.issues)
      PackIssue(i.code, i.path, _issue(i, pack), severity: check.valid ? PackSeverity.warning : PackSeverity.error),
    if (check.more > 0)
      PackIssue('too_many_issues', '', 'And ${check.more} more ${check.more == 1 ? 'problem' : 'problems'} like these: fix the ones above and check it again.'),
  ];
  return PackParse(pack: pack, issues: issues, canonical: check.canonical, sha256: check.sha256);
}

String _issue(core.AuthorIssue i, PluginPack? pack) {
  final words = switch (i.code) {
    'bad_json' => 'Save the plugin as a JSON object.',
    'bad_utf8' => 'Save the file as UTF-8.',
    'too_large' => 'A plugin is at most ${PackLimits.packageBytes} bytes.',
    'too_deep' => 'The plugin nests more than ${PackLimits.depth} levels deep.',
    'not_object' => 'The file must hold one JSON object.',
    'missing' => 'This field is required.',
    'bad_version' => 'Use three numbers separated by dots, like 1.0.0.',
    'needs_newer_app' => 'This plugin needs a newer version of Uplink.',
    'bad_text' => 'Remove invisible characters, unexpected line breaks or spaces at either end.',
    'bad_icon' => 'Use a square PNG between ${PackLimits.iconMin} and ${PackLimits.iconMax} pixels on each side.',
    'bad_hue' => 'Choose a colour from the plugin palette.',
    'id_example' => "That's the example's id: give your plugin an id of its own.",
    'bad_id' => 'Start with a lowercase letter and use 3 to 24 lowercase letters or digits.',
    'bad_support' => 'Use a help email or an HTTPS link.',
    'bad_url' => 'Use an HTTPS address with a public domain name.',
    'bad_label' => 'Choose a label from the list of plugin labels.',
    'bad_icon_name' => 'Use an icon from the plugin list, such as calculator or map-pin.',
    'bad_key' => 'Use a short identifier starting with a lowercase letter.',
    'bad_shelf' => 'Choose a shelf from the Marketplace list.',
    'bad_shot' => 'Check the size and format of this screenshot.',
    'bad_developer' => 'Use a valid Uplink name for the developer.',
    'bad_core' => 'Check the built-in feature and its parameters.',
    'bad_module' => 'Give this plugin one module. Choose messages, form, spaces, mcp or tool.',
    'bad_mcp' => 'Check the image provider, HTTPS service, sign-in details and cover.',
    'bad_form' => 'Check the form fields and the rules that read them.',
    'bad_spaces' => 'List the space features this plugin adds.',
    'bad_effect' => 'Check the visual effect and its settings.',
    'bad_tool' => 'Check the tool layout and the commands its controls use.',
    'bad_program' => 'Check the expression and the values it reads.',
    'bad_color' => 'Specify the colour as six hexadecimal digits after #.',
    'id_reserved' || 'name_reserved' => 'This is reserved for Uplink. Choose another name.',
    'duplicate' => 'Remove the repeated entry.',
    'unknown_field' => 'Remove this field or correct its spelling.',
    'wrong_type' => 'Use the type of value shown in the plugin format.',
    'fraction' => 'Use a whole number.',
    'format_unknown' => 'Use a supported plugin format.',
    'empty_pack' => 'Add at least one rule or action.',
    'too_many' => 'Remove some entries from this list.',
    'too_few' => 'Add the required entries to this list.',
    'too_short' => 'Write a longer value here.',
    'too_long' => 'Shorten this text.',
    'unknown_setting' => 'Use the key of a setting declared in this plugin.',
    'unknown_section' => 'Use the key of a section declared in this plugin.',
    'unknown_tag' => 'Use the name of a tag declared in this plugin.',
    'tag_rule_no_trigger' => 'Give the tag a phrase or condition to match.',
    'too_many_anchorless' || 'too_many_phrases' => 'Reduce the number of phrases or make them more specific.',
    'bad_verb' => 'Choose a supported action.',
    'verb_fields' => 'Use the fields required for this action.',
    'bad_slot' || 'verb_not_here' => 'Choose a location where this action is available.',
    'slot_full' || 'header_full' => 'Move a button elsewhere or remove one from here.',
    'link_not_declared' => 'Add the address to the plugin links.',
    'incoming_needs_toggle' => 'Give this rule a switch in the plugin settings.',
    'choice_default' => 'Choose the default from the listed options.',
    'needs_permission' => 'Declare the permission needed by this rule.',
    'permission_unused' => 'Remove the permission this plugin does not use.',
    'bad_permission' => 'Check the permissions this plugin asks for.',
    'opens_links' => "Opens ${pack?.links.firstOrNull} when pressed: check it is the developer's own page.",
    'broad_phrase' => 'This phrase could match many unrelated messages.',
    'description_link' => 'Check the link in the description.',
    'unused_tag' => 'No section or action uses this tag.',
    _ => 'Check this part of the package (${i.code.replaceAll('_', ' ')}).',
  };
  return i.path.isEmpty ? words : '${i.path}: $words';
}
