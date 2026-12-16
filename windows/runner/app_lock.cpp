// The app's own lock on Windows (lib/app_lock/app_lock.dart AppLockPlatform, GMFB-46; Matt, 2026-12-16): Windows Hello
// (a fingerprint, a face or Hello's own PIN) in the app PIN's place, where the person switched that on. As on the Mac
// (DeskChannels.swift), it is only ever yes or no: the app's PIN is checked in Dart and always works too.
//
// - "lockBioCan" → bool: whether Windows Hello is set up here (UserConsentVerifier.CheckAvailabilityAsync).
// - "lockBioAsk" {reason} → bool: whether the person just verified, with [reason] shown in Hello's prompt
//   (IUserConsentVerifierInterop.RequestVerificationForWindowAsync, so the prompt is the app window's own and sits over
//   it, not behind it as the plain RequestVerificationAsync's can from a desktop app).
//
// Both wait on a thread of their own, with its own COM, and answer on the app's thread (main_thread.h). Anything that
// goes wrong is a no.
//
// The security key's three methods are security_key.cpp's; this file hands them on.
#include "app_lock.h"

#include "main_thread.h"

#include <flutter/standard_method_codec.h>
#include <unknwn.h>
#include <inspectable.h>

#pragma warning(push, 0)
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Security.Credentials.UI.h>
#pragma warning(pop)

// The desktop app's way to Hello's prompt, owned by a window. In the Windows SDK's own header where it has it; else
// declared here as the SDK declares it.
#if __has_include(<UserConsentVerifierInterop.h>)
#include <UserConsentVerifierInterop.h>
#else
MIDL_INTERFACE("39E050C3-4E74-441A-8DC0-B81104DF949C")
IUserConsentVerifierInterop : public IInspectable {
 public:
  virtual HRESULT STDMETHODCALLTYPE RequestVerificationForWindowAsync(HWND appWindow, HSTRING message, REFIID riid,
                                                                      void** asyncOperation) = 0;
};
#endif

#include <atomic>
#include <string>
#include <thread>

namespace {

namespace ui = winrt::Windows::Security::Credentials::UI;
using flutter::EncodableMap;
using flutter::EncodableValue;

HWND g_window = nullptr;

// The app's thread alone: false once the window closes, and nothing is answered after.
bool g_open = false;

// One Hello prompt at a time: a second asked while one is up is a no.
std::atomic<bool> g_asking{false};

// A string argument of a call; [fallback] where it is not said.
std::string StringOf(const EncodableValue* args, const char* key, const std::string& fallback) {
  if (const auto* map = std::get_if<EncodableMap>(args)) {
    auto it = map->find(EncodableValue(key));
    if (it != map->end()) {
      if (const auto* s = std::get_if<std::string>(&it->second)) return *s;
    }
  }
  return fallback;
}

// Whether Windows Hello is set up and may be asked. Waits: on a thread of its own, with COM.
bool Available() {
  return ui::UserConsentVerifier::CheckAvailabilityAsync().get() == ui::UserConsentVerifierAvailability::Available;
}

// Hello's prompt over [window], with [reason]; whether the person verified. Waits: on a thread of its own, with COM.
bool Verify(HWND window, const std::string& reason) {
  if (!Available()) return false;
  const winrt::hstring message = winrt::to_hstring(reason);
  winrt::Windows::Foundation::IAsyncOperation<ui::UserConsentVerificationResult> asked{nullptr};
  if (window) {
    auto interop = winrt::get_activation_factory<ui::UserConsentVerifier, IUserConsentVerifierInterop>();
    winrt::check_hresult(interop->RequestVerificationForWindowAsync(
        window, reinterpret_cast<HSTRING>(winrt::get_abi(message)),
        winrt::guid_of<winrt::Windows::Foundation::IAsyncOperation<ui::UserConsentVerificationResult>>(),
        winrt::put_abi(asked)));
  } else {
    // No window yet (never so once the app is up): the plain prompt, which may open behind the app.
    asked = ui::UserConsentVerifier::RequestVerificationAsync(message);
  }
  return asked.get() == ui::UserConsentVerificationResult::Verified;
}

// [work] on a thread of its own, with COM (the multithreaded kind: .get() may not wait on a single-threaded one), and
// its yes or no answered on the app's thread. A throw is a no. [after], where given, runs on that thread however it
// ended, before the answer.
void OnThread(LockResult result, std::function<bool()> work, std::function<void()> after = nullptr) {
  auto run = [result, work, after] {
    bool ok = false;
    try {
      winrt::init_apartment(winrt::apartment_type::multi_threaded);
      try {
        ok = work();
      } catch (...) {
        ok = false;
      }
      winrt::uninit_apartment();
    } catch (...) {
      ok = false;
    }
    if (after) after();
    AppLockAnswer(result, EncodableValue(ok));
  };
  try {
    std::thread(run).detach();
  } catch (...) {
    // No thread to be had: a no, now.
    if (after) after();
    result->Success(EncodableValue(false));
  }
}

}  // namespace

void RegisterAppLock(HWND window) {
  MainThreadInit();
  g_window = window;
  g_open = true;
}

void ShutdownAppLock() { g_open = false; }

HWND AppLockWindow() { return g_window; }

void AppLockAnswer(LockResult result, EncodableValue value) {
  RunOnMain([result, value] {
    if (g_open) result->Success(value);
  });
}

bool AppLockHandle(const flutter::MethodCall<EncodableValue>& call,
                   std::unique_ptr<flutter::MethodResult<EncodableValue>>& result) {
  const std::string& name = call.method_name();
  if (name == "lockKeyCan" || name == "lockKeyMake" || name == "lockKeyAsk") {
    SecurityKeyHandle(call, LockResult(result.release()));
    return true;
  }
  if (name == "lockBioCan") {
    OnThread(LockResult(result.release()), [] { return Available(); });
    return true;
  }
  if (name == "lockBioAsk") {
    LockResult held(result.release());
    if (g_asking.exchange(true)) {
      held->Success(EncodableValue(false));
      return true;
    }
    const std::string reason = StringOf(call.arguments(), "reason", "Unlock Uplink");
    HWND window = g_window;
    OnThread(
        held, [window, reason] { return Verify(window, reason.empty() ? std::string("Unlock Uplink") : reason); },
        // Let go however it ended, so the next ask is not refused.
        [] { g_asking = false; });
    return true;
  }
  return false;
}
