import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../l10n/words.dart';
import 'navigation.dart';

/// The OS may decline access. Do not confirm a copy until it has succeeded.
Future<void> copyWithFeedback(BuildContext context, String text, String? confirmation) async {
  try {
    await Clipboard.setData(ClipboardData(text: text));
  } catch (_) {
    if (context.mounted) toast(context, "Couldn't copy to the clipboard".t, tone: GlacierToastTone.danger);
    return;
  }
  if (context.mounted && confirmation != null) toast(context, confirmation);
}

/// Empty text is an empty clipboard. Null means the OS could not read it.
Future<String?> readClipboardText(BuildContext context) async {
  try {
    return (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
  } catch (_) {
    if (context.mounted) toast(context, "Couldn't read the clipboard".t, tone: GlacierToastTone.danger);
    return null;
  }
}
