// The app's own lock on Windows (lib/app_lock/app_lock.dart, lib/app_lock/security_key.dart): Windows Hello in the
// PIN's place (app_lock.cpp), and a security key as the optional second step (security_key.cpp).
#ifndef RUNNER_APP_LOCK_H_
#define RUNNER_APP_LOCK_H_

#include <windows.h>

#include <flutter/encodable_value.h>
#include <flutter/method_call.h>
#include <flutter/method_result.h>

#include <functional>
#include <memory>

using LockResult = std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>>;

// Made once, on the app's thread, with the app's own window: Windows Hello's prompt and the security key's sit over it.
void RegisterAppLock(HWND window);

// As the window closes: nothing is answered after.
void ShutdownAppLock();

// Answers "lockBioCan", "lockBioAsk", "lockKeyCan", "lockKeyMake" and "lockKeyAsk" on "ghost_desktop/system"
// (clipboard.cpp's channel, which is the Mac's DeskChannels' too); false where [call] is none of them and [result] is
// left for the caller.
bool AppLockHandle(const flutter::MethodCall<flutter::EncodableValue>& call,
                   std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>& result);

// The app's window, as RegisterAppLock was given it.
HWND AppLockWindow();

// What came of something waited for, answered on the app's thread (main_thread.h), where Flutter's channels are
// spoken; not at all once the window has closed.
void AppLockAnswer(LockResult result, flutter::EncodableValue value);

// security_key.cpp: "lockKeyCan", "lockKeyMake" or "lockKeyAsk", which AppLockHandle has already seen [call] is.
void SecurityKeyHandle(const flutter::MethodCall<flutter::EncodableValue>& call, LockResult result);

#endif
