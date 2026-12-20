/// Translation for every message source, through local Apple packs or local/linked Android ML Kit.
library;

import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

import '../platform_info.dart';
import '../sms.dart';
import 'plugin.dart';
import 'translate.dart' show languageAliases;

class DeviceTextHost implements TextHost {
  const DeviceTextHost() : _appleOverride = null;

  @visibleForTesting
  const DeviceTextHost.forTest({required bool apple}) : _appleOverride = apple;
  final bool? _appleOverride;

  /// The language this device is set to: on the phone the phone's, on a computer the computer's, so each reads its
  /// texts in its own.
  @override
  String get language {
    final code = PlatformDispatcher.instance.locale.languageCode.toLowerCase();
    // Norwegian's "nb", Filipino's "fil" and the like, as the models name them ([languageAliases]).
    return code.isEmpty || code == 'und' ? 'en' : (languageAliases[code] ?? code);
  }

  static const _apple = MethodChannel('ghost/local_ai');
  bool get _appleDevice => _appleOverride ?? (PlatformInfo.isMacOS || PlatformInfo.isIOS);

  @override
  bool get canTranslate => Sms.texts || _appleDevice;

  @override
  Future<DeviceTranslation> translate(String text, {required String to, List<String> known = const [], bool fetch = true, bool wifiOnly = true}) async {
    if (_appleDevice) {
      try {
        return DeviceTranslation.from(await _apple.invokeMethod<Map>('translate', {'text': text, 'to': to, 'known': known}));
      } on MissingPluginException {
        return const DeviceTranslation('unsupported');
      } on PlatformException {
        return const DeviceTranslation('failed');
      }
    }
    if (!Sms.texts) return const DeviceTranslation('unavailable');
    return DeviceTranslation.from(await Sms.instance.translate(text, to: to, known: known, fetch: fetch, wifiOnly: wifiOnly));
  }

  @override
  Future<List<DeviceLanguage>> languages() async => [
        if (!_appleDevice) for (final l in await Sms.instance.translateLanguages())
          if (l['tag'] is String) DeviceLanguage(l['tag'] as String, downloaded: l['downloaded'] == true, fetching: l['fetching'] == true),
      ];

  @override
  Future<bool> model(String tag, {bool delete = false, bool wifiOnly = true}) => _appleDevice ? Future.value(false) : Sms.instance.translateModel(tag, delete: delete, wifiOnly: wifiOnly);
}
