// A security key (a YubiKey or any FIDO2 key) as the app lock's optional second step on Linux (security_key.cc),
// through libfido2, loaded as the app runs: lib/app_lock/security_key.dart is the contract.
#ifndef RUNNER_SECURITY_KEY_H_
#define RUNNER_SECURITY_KEY_H_

#include <flutter_linux/flutter_linux.h>

// Answers "ghost_desktop/system" from [view]'s engine: the lockKey methods and pasteImage (clipboard.cc). The channel has
// one handler on Linux, this one, so any other method the app asks of the system here goes in its method_call too;
// the rest are answered "not implemented", as they were before there was a handler.
void security_key_attach(FlView* view);

#endif  // RUNNER_SECURITY_KEY_H_
