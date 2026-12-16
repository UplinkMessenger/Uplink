// A security key (a YubiKey or any FIDO2 key) as the app lock's optional second step, on Windows (Matt, 2026-12-16:
// "the yubikey is an optional 2FA just like authy"). The channel's shape is lib/app_lock/security_key.dart's, the same
// on every system; this is Windows' half, through Windows' own WebAuthn (webauthn.dll):
//
// - "lockKeyCan" → bool: whether webauthn.dll is here and has what is used below. Windows can't say whether a key is
//   plugged in before it is asked; its own prompt says to insert one.
// - "lockKeyMake" {rpId, rpName, userId, userName, challenge} → {id, pub: null, authData, clientData}, or null: a new
//   credential on the key (WebAuthNAuthenticatorMakeCredential) for ES256 only, on a key and not Windows Hello's own
//   (cross-platform), user verification discouraged (the app's PIN or Hello was the first step), no resident key, no
//   attestation. The public key is read in Dart from authData.
// - "lockKeyAsk" {rpId, challenge, ids, clientDataHash} → {id, authData, sig, clientData}, or null: the key signs
//   (WebAuthNAuthenticatorGetAssertion) for one of [ids]. sig is ASN.1 DER, as Dart reads it.
//
// webauthn.dll is given the client data JSON itself and hashes it, so the app's clientDataHash is not used: the JSON
// made here ({"type", "challenge", "origin": "https://" + rpId}) is answered as clientData, and Dart checks the
// signature over its hash. All bytes go both ways as base64url without padding.
//
// webauthn.dll is loaded when first asked for (LoadLibrary, GetProcAddress), so the app starts where it is missing
// (Windows before 10 1903) and links nothing more. Its calls wait on Windows' prompt, so each runs on a thread of its own
// (with COM, as Windows' prompt may want it), owned by the app's window, and is answered on the app's thread
// (app_lock.cpp AppLockAnswer). Cancelled, timed out or anything else gone wrong is null.
#include "app_lock.h"

#include <flutter/standard_method_codec.h>
#include <windows.h>
#include <webauthn.h>

#include <atomic>
#include <cstdint>
#include <string>
#include <thread>
#include <utility>
#include <vector>

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Bytes = std::vector<uint8_t>;

// How long Windows' prompt waits for the key to be touched.
constexpr DWORD kTimeout = 60000;

// One request to the key at a time: a second asked while one is up is null.
std::atomic<bool> g_busy{false};

// What is used of webauthn.dll, where it has it all.
struct WebAuthn {
  decltype(&WebAuthNAuthenticatorMakeCredential) make = nullptr;
  decltype(&WebAuthNAuthenticatorGetAssertion) ask = nullptr;
  decltype(&WebAuthNFreeCredentialAttestation) free_made = nullptr;
  decltype(&WebAuthNFreeAssertion) free_asked = nullptr;
  bool ok() const { return make && ask && free_made && free_asked; }
};

// webauthn.dll, loaded once from System32 alone (never a copy beside the app), and kept for as long as the app runs.
const WebAuthn& Api() {
  static const WebAuthn api = [] {
    WebAuthn a;
    HMODULE dll = LoadLibraryExW(L"webauthn.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!dll) return a;
    a.make = reinterpret_cast<decltype(a.make)>(GetProcAddress(dll, "WebAuthNAuthenticatorMakeCredential"));
    a.ask = reinterpret_cast<decltype(a.ask)>(GetProcAddress(dll, "WebAuthNAuthenticatorGetAssertion"));
    a.free_made = reinterpret_cast<decltype(a.free_made)>(GetProcAddress(dll, "WebAuthNFreeCredentialAttestation"));
    a.free_asked = reinterpret_cast<decltype(a.free_asked)>(GetProcAddress(dll, "WebAuthNFreeAssertion"));
    return a;
  }();
  return api;
}

// Base64url without padding, as lib/app_lock/security_key.dart SecurityKey.b64 writes it.
std::string B64(const uint8_t* data, size_t size) {
  static const char kAlphabet[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
  std::string out;
  out.reserve((size * 4 + 2) / 3);
  size_t i = 0;
  for (; i + 2 < size; i += 3) {
    const uint32_t n = (uint32_t{data[i]} << 16) | (uint32_t{data[i + 1]} << 8) | data[i + 2];
    out += kAlphabet[(n >> 18) & 63];
    out += kAlphabet[(n >> 12) & 63];
    out += kAlphabet[(n >> 6) & 63];
    out += kAlphabet[n & 63];
  }
  if (size - i == 1) {
    const uint32_t n = uint32_t{data[i]} << 16;
    out += kAlphabet[(n >> 18) & 63];
    out += kAlphabet[(n >> 12) & 63];
  } else if (size - i == 2) {
    const uint32_t n = (uint32_t{data[i]} << 16) | (uint32_t{data[i + 1]} << 8);
    out += kAlphabet[(n >> 18) & 63];
    out += kAlphabet[(n >> 12) & 63];
    out += kAlphabet[(n >> 6) & 63];
  }
  return out;
}

std::string B64(const Bytes& bytes) { return B64(bytes.data(), bytes.size()); }

// Base64url (or plain base64; padding or none) to bytes; false where it is not base64.
bool Unb64(const std::string& text, Bytes& out) {
  out.clear();
  uint32_t n = 0;
  int bits = 0;
  for (const char c : text) {
    int v = 0;
    if (c >= 'A' && c <= 'Z') v = c - 'A';
    else if (c >= 'a' && c <= 'z') v = c - 'a' + 26;
    else if (c >= '0' && c <= '9') v = c - '0' + 52;
    else if (c == '-' || c == '+') v = 62;
    else if (c == '_' || c == '/') v = 63;
    else if (c == '=') break;
    else return false;
    n = (n << 6) | static_cast<uint32_t>(v);
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      out.push_back(static_cast<uint8_t>((n >> bits) & 0xFF));
    }
  }
  return true;
}

// UTF-8 to Windows' UTF-16.
std::wstring Wide(const std::string& text) {
  if (text.empty()) return std::wstring();
  const int size = MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
  if (size <= 0) return std::wstring();
  std::wstring out(static_cast<size_t>(size), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), &out[0], size);
  return out;
}

// A call's argument by [key]; null where it is not there.
const EncodableValue* Arg(const EncodableValue* args, const char* key) {
  const auto* map = std::get_if<EncodableMap>(args);
  if (!map) return nullptr;
  auto it = map->find(EncodableValue(key));
  return it == map->end() ? nullptr : &it->second;
}

std::string StringArg(const EncodableValue* args, const char* key) {
  const EncodableValue* v = Arg(args, key);
  const auto* s = v ? std::get_if<std::string>(v) : nullptr;
  return s ? *s : std::string();
}

// A relying party's id as a site's name: lower-case letters, digits, dots and hyphens alone, so it may be written into
// the client data's JSON as it is.
bool PlainRpId(const std::string& id) {
  if (id.empty() || id.size() > 253) return false;
  for (const char c : id) {
    if (!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '.' || c == '-')) return false;
  }
  return true;
}

// The client data JSON webauthn.dll is given: what WebAuthn's own client would make for [origin]'s page. The
// challenge is base64url, the id a plain site name, so nothing in it needs escaping.
Bytes ClientData(const char* type, const Bytes& challenge, const std::string& rp_id) {
  const std::string json = std::string("{\"type\":\"") + type + "\",\"challenge\":\"" + B64(challenge) +
                           "\",\"origin\":\"https://" + rp_id + "\"}";
  return Bytes(json.begin(), json.end());
}

// One big-endian integer of an ECDSA signature, as ASN.1 DER: its leading zeros dropped (one kept), a zero put before
// it where its top bit is set, so it reads as positive.
void DerInteger(const uint8_t* data, size_t size, Bytes& out) {
  size_t start = 0;
  while (start + 1 < size && data[start] == 0) start++;
  const bool pad = (data[start] & 0x80) != 0;
  out.push_back(0x02);
  out.push_back(static_cast<uint8_t>(size - start + (pad ? 1 : 0)));
  if (pad) out.push_back(0x00);
  out.insert(out.end(), data + start, data + size);
}

// The signature as DER, which is what an ES256 key gives (CTAP2) and webauthn.dll passes on: kept as it is where it
// reads as a DER SEQUENCE, made one from r ‖ s where it came as 64 bytes. Empty where it is neither.
Bytes DerSignature(const uint8_t* sig, size_t size) {
  if (size >= 8 && sig[0] == 0x30 && sig[1] < 0x80 && static_cast<size_t>(sig[1]) + 2 == size) return Bytes(sig, sig + size);
  if (size != 64) return Bytes();
  Bytes body;
  DerInteger(sig, 32, body);
  DerInteger(sig + 32, 32, body);
  Bytes out;
  out.push_back(0x30);
  out.push_back(static_cast<uint8_t>(body.size()));  // At most 70: one byte of length.
  out.insert(out.end(), body.begin(), body.end());
  return out;
}

// [work] on a thread of its own with COM, its answer given on the app's thread; one at a time (g_busy, which the caller
// has taken and which is let go here however it ends).
void OnThread(LockResult result, std::function<EncodableValue()> work) {
  auto run = [result, work] {
    EncodableValue answer;
    const HRESULT com = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    try {
      answer = work();
    } catch (...) {
      answer = EncodableValue();
    }
    if (SUCCEEDED(com)) CoUninitialize();
    g_busy = false;
    AppLockAnswer(result, answer);
  };
  try {
    std::thread(run).detach();
  } catch (...) {
    // No thread to be had: null, now.
    g_busy = false;
    result->Success();
  }
}

// lockKeyMake's work: a new ES256 credential on a key, owned by [window]. Waits on Windows' prompt.
EncodableValue Make(HWND window, std::string rp_id, std::string rp_name, Bytes user_id, std::string user_name,
                    Bytes challenge) {
  const WebAuthn& api = Api();
  if (!api.ok()) return EncodableValue();
  const std::wstring rp_id_w = Wide(rp_id), rp_name_w = Wide(rp_name.empty() ? std::string("Uplink") : rp_name);
  const std::wstring user_name_w = Wide(user_name.empty() ? std::string("Uplink") : user_name);
  Bytes client = ClientData("webauthn.create", challenge, rp_id);

  WEBAUTHN_RP_ENTITY_INFORMATION rp = {};
  rp.dwVersion = WEBAUTHN_RP_ENTITY_INFORMATION_CURRENT_VERSION;
  rp.pwszId = rp_id_w.c_str();
  rp.pwszName = rp_name_w.c_str();

  WEBAUTHN_USER_ENTITY_INFORMATION user = {};
  user.dwVersion = WEBAUTHN_USER_ENTITY_INFORMATION_CURRENT_VERSION;
  user.cbId = static_cast<DWORD>(user_id.size());
  user.pbId = user_id.data();
  user.pwszName = user_name_w.c_str();
  user.pwszDisplayName = user_name_w.c_str();

  // ES256 (COSE -7) alone: the one Dart checks.
  WEBAUTHN_COSE_CREDENTIAL_PARAMETER es256 = {};
  es256.dwVersion = WEBAUTHN_COSE_CREDENTIAL_PARAMETER_CURRENT_VERSION;
  es256.pwszCredentialType = WEBAUTHN_CREDENTIAL_TYPE_PUBLIC_KEY;
  es256.lAlg = WEBAUTHN_COSE_ALGORITHM_ECDSA_P256_WITH_SHA256;
  WEBAUTHN_COSE_CREDENTIAL_PARAMETERS params = {};
  params.cCredentialParameters = 1;
  params.pCredentialParameters = &es256;

  WEBAUTHN_CLIENT_DATA data = {};
  data.dwVersion = WEBAUTHN_CLIENT_DATA_CURRENT_VERSION;
  data.cbClientDataJSON = static_cast<DWORD>(client.size());
  data.pbClientDataJSON = client.data();
  data.pwszHashAlgId = WEBAUTHN_HASH_ALGORITHM_SHA_256;

  // The first version of the options, which every webauthn.dll reads: nothing later is wanted.
  WEBAUTHN_AUTHENTICATOR_MAKE_CREDENTIAL_OPTIONS options = {};
  options.dwVersion = WEBAUTHN_AUTHENTICATOR_MAKE_CREDENTIAL_OPTIONS_VERSION_1;
  options.dwTimeoutMilliseconds = kTimeout;
  options.dwAuthenticatorAttachment = WEBAUTHN_AUTHENTICATOR_ATTACHMENT_CROSS_PLATFORM;
  options.bRequireResidentKey = FALSE;
  options.dwUserVerificationRequirement = WEBAUTHN_USER_VERIFICATION_REQUIREMENT_DISCOURAGED;
  options.dwAttestationConveyancePreference = WEBAUTHN_ATTESTATION_CONVEYANCE_PREFERENCE_NONE;

  PWEBAUTHN_CREDENTIAL_ATTESTATION made = nullptr;
  const HRESULT hr = api.make(window, &rp, &user, &params, &data, &options, &made);
  // Cancelled (NTE_USER_CANCELLED), timed out, or anything else: null.
  if (FAILED(hr) || !made) {
    if (made) api.free_made(made);
    return EncodableValue();
  }
  EncodableValue answer;
  if (made->cbCredentialId > 0 && made->pbCredentialId && made->cbAuthenticatorData > 0 && made->pbAuthenticatorData) {
    EncodableMap m;
    m[EncodableValue("id")] = EncodableValue(B64(made->pbCredentialId, made->cbCredentialId));
    // The key is read in Dart from authData's attested credential data (SecurityKey.coseFromAuthData).
    m[EncodableValue("pub")] = EncodableValue();
    m[EncodableValue("authData")] = EncodableValue(B64(made->pbAuthenticatorData, made->cbAuthenticatorData));
    m[EncodableValue("clientData")] = EncodableValue(B64(client));
    answer = EncodableValue(m);
  }
  api.free_made(made);
  return answer;
}

// lockKeyAsk's work: one of [ids] signs, owned by [window]. Waits on Windows' prompt.
EncodableValue Ask(HWND window, std::string rp_id, std::vector<Bytes> ids, Bytes challenge) {
  const WebAuthn& api = Api();
  if (!api.ok()) return EncodableValue();
  const std::wstring rp_id_w = Wide(rp_id);
  Bytes client = ClientData("webauthn.get", challenge, rp_id);

  // The credentials made before (they are not resident: the key finds its own only by id).
  std::vector<WEBAUTHN_CREDENTIAL> allowed(ids.size());
  for (size_t i = 0; i < ids.size(); i++) {
    allowed[i] = {};
    allowed[i].dwVersion = WEBAUTHN_CREDENTIAL_CURRENT_VERSION;
    allowed[i].cbId = static_cast<DWORD>(ids[i].size());
    allowed[i].pbId = ids[i].data();
    allowed[i].pwszCredentialType = WEBAUTHN_CREDENTIAL_TYPE_PUBLIC_KEY;
  }

  WEBAUTHN_CLIENT_DATA data = {};
  data.dwVersion = WEBAUTHN_CLIENT_DATA_CURRENT_VERSION;
  data.cbClientDataJSON = static_cast<DWORD>(client.size());
  data.pbClientDataJSON = client.data();
  data.pwszHashAlgId = WEBAUTHN_HASH_ALGORITHM_SHA_256;

  // The first version of the options, as for Make: its CredentialList is the allow list.
  WEBAUTHN_AUTHENTICATOR_GET_ASSERTION_OPTIONS options = {};
  options.dwVersion = WEBAUTHN_AUTHENTICATOR_GET_ASSERTION_OPTIONS_VERSION_1;
  options.dwTimeoutMilliseconds = kTimeout;
  options.CredentialList.cCredentials = static_cast<DWORD>(allowed.size());
  options.CredentialList.pCredentials = allowed.data();
  options.dwAuthenticatorAttachment = WEBAUTHN_AUTHENTICATOR_ATTACHMENT_CROSS_PLATFORM;
  options.dwUserVerificationRequirement = WEBAUTHN_USER_VERIFICATION_REQUIREMENT_DISCOURAGED;

  PWEBAUTHN_ASSERTION asked = nullptr;
  const HRESULT hr = api.ask(window, rp_id_w.c_str(), &data, &options, &asked);
  if (FAILED(hr) || !asked) {
    if (asked) api.free_asked(asked);
    return EncodableValue();
  }
  EncodableValue answer;
  const Bytes sig = asked->pbSignature ? DerSignature(asked->pbSignature, asked->cbSignature) : Bytes();
  if (!sig.empty() && asked->cbAuthenticatorData > 0 && asked->pbAuthenticatorData) {
    EncodableMap m;
    // The key's own word for which credential signed; the only one asked for where it gives none.
    if (asked->Credential.cbId > 0 && asked->Credential.pbId) {
      m[EncodableValue("id")] = EncodableValue(B64(asked->Credential.pbId, asked->Credential.cbId));
    } else if (ids.size() == 1) {
      m[EncodableValue("id")] = EncodableValue(B64(ids[0]));
    }
    m[EncodableValue("authData")] = EncodableValue(B64(asked->pbAuthenticatorData, asked->cbAuthenticatorData));
    m[EncodableValue("sig")] = EncodableValue(B64(sig));
    m[EncodableValue("clientData")] = EncodableValue(B64(client));
    if (m.count(EncodableValue("id"))) answer = EncodableValue(m);
  }
  api.free_asked(asked);
  return answer;
}

}  // namespace

void SecurityKeyHandle(const flutter::MethodCall<EncodableValue>& call, LockResult result) {
  const std::string& name = call.method_name();
  const EncodableValue* args = call.arguments();
  if (name == "lockKeyCan") {
    result->Success(EncodableValue(Api().ok()));
    return;
  }

  // What both of the others are given; null at once where it is not what security_key.dart sends.
  std::string rp_id = StringArg(args, "rpId");
  if (rp_id.empty()) rp_id = "satellite.im";
  Bytes challenge;
  if (!PlainRpId(rp_id) || !Unb64(StringArg(args, "challenge"), challenge) || challenge.empty() || !Api().ok()) {
    result->Success();
    return;
  }
  HWND window = AppLockWindow();

  if (name == "lockKeyMake") {
    Bytes user_id;
    if (!Unb64(StringArg(args, "userId"), user_id) || user_id.empty() || user_id.size() > 64) {
      result->Success();
      return;
    }
    if (g_busy.exchange(true)) {
      result->Success();
      return;
    }
    const std::string rp_name = StringArg(args, "rpName"), user_name = StringArg(args, "userName");
    OnThread(result, [window, rp_id, rp_name, user_id, user_name, challenge] {
      return Make(window, rp_id, rp_name, user_id, user_name, challenge);
    });
    return;
  }

  // lockKeyAsk: the credential ids to allow, which there must be (none of the app's is resident).
  std::vector<Bytes> ids;
  const EncodableValue* given = Arg(args, "ids");
  if (const auto* list = given ? std::get_if<EncodableList>(given) : nullptr) {
    for (const auto& item : *list) {
      const auto* s = std::get_if<std::string>(&item);
      Bytes id;
      if (s && Unb64(*s, id) && !id.empty()) ids.push_back(std::move(id));
    }
  }
  if (ids.empty() || g_busy.exchange(true)) {
    result->Success();
    return;
  }
  OnThread(result, [window, rp_id, ids, challenge] { return Ask(window, rp_id, ids, challenge); });
}
