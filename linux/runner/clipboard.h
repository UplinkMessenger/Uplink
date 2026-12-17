#ifndef RUNNER_CLIPBOARD_H_
#define RUNNER_CLIPBOARD_H_

#include <flutter_linux/flutter_linux.h>

// Answers pasteImage with a temporary PNG path, or null to let the field paste text.
void paste_image(FlMethodCall* call);

#endif  // RUNNER_CLIPBOARD_H_
