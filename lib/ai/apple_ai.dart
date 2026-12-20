import 'package:flutter/services.dart';

import '../platform_info.dart';

const appleAi = MethodChannel('ghost/local_ai');

/// Only desktop needs to choose between a native model and an installed GGUF.
/// A status check never asks the system to download or generate anything.
Future<bool> hasNativeMacModel() async {
  if (!PlatformInfo.isMacOS) return false;
  try {
    return await appleAi.invokeMethod<String>('status') == 'available';
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}
