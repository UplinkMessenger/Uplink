// A security key (a YubiKey or any FIDO2 key) as the app lock's optional second step on Linux (Matt, 2026-12-16: "the
// yubikey is an optional 2FA just like authy"). lib/app_lock/security_key.dart is the contract; the app checks the
// signature there, in Dart, so nothing here decides whether the lock opens.
//
// libfido2 (Yubico, BSD-2) speaks to the key: loaded as the app runs (dlopen "libfido2.so.1"), so the app still starts
// where it isn't installed, and nothing is linked at build time but dl. The .deb recommends libfido2-1
// (.github/workflows/linux.yml), which also brings the udev rule that lets the person's session open the key.
//
// `lockKeyCan` is true where the library loads, whether or not a key is plugged in now: a key plugged in later works,
// as on the other systems. `lockKeyMake` and `lockKeyAsk` run on a worker thread (GTask), so the window stays
// responsive while the key waits to be touched, up to a minute. Their reply is the contract's map, or null where the
// touch didn't come (cancelled, timed out, the key pulled out), or {error: …} where the app has something to say:
//   "pin"      the key asks for its FIDO PIN (or its PIN is blocked), which the lock doesn't pass it;
//   "noKey"    no security key is plugged in;
//   "otherKey" (lockKeyAsk) the key touched doesn't hold the credential added: another key.
#include "security_key.h"
#include "clipboard.h"

#include <dlfcn.h>
#include <string.h>

#include <atomic>
#include <string>
#include <vector>

namespace {

// libfido2's own numbers (fido/param.h, fido/types.h, fido/err.h).
constexpr int kCoseEs256 = -7;
constexpr int kOptFalse = 1;  // FIDO_OPT_FALSE
constexpr int kOptTrue = 2;   // FIDO_OPT_TRUE
constexpr int kOk = 0;        // FIDO_OK
constexpr int kNoCredentials = 0x2e;

// How long the key is given to be touched, and to say whether it holds a credential (several keys plugged in).
constexpr int kTouchMs = 60000;
constexpr int kProbeMs = 5000;
constexpr size_t kMaxDevices = 16;

// The part of libfido2 used here; its types are opaque, so void* stands for each. The ones marked optional came in
// later versions than some distributions have (Ubuntu 22.04 has 1.10, 24.04 has 1.14).
struct Fido {
  void (*init)(int);
  void* (*dev_info_new)(size_t);
  void (*dev_info_free)(void**, size_t);
  int (*dev_info_manifest)(void*, size_t, size_t*);
  const void* (*dev_info_ptr)(const void*, size_t);
  const char* (*dev_info_path)(const void*);
  void* (*dev_new)();
  int (*dev_open)(void*, const char*);
  int (*dev_close)(void*);
  void (*dev_free)(void**);
  int (*dev_set_timeout)(void*, int);  // optional (1.9)

  void* (*cred_new)();
  void (*cred_free)(void**);
  int (*cred_set_type)(void*, int);
  int (*cred_set_clientdata_hash)(void*, const unsigned char*, size_t);
  int (*cred_set_rp)(void*, const char*, const char*);
  int (*cred_set_user)(void*, const unsigned char*, size_t, const char*, const char*, const char*);
  int (*dev_make_cred)(void*, void*, const char*);
  const unsigned char* (*cred_id_ptr)(const void*);
  size_t (*cred_id_len)(const void*);
  const unsigned char* (*cred_authdata_ptr)(const void*);  // CBOR-wrapped
  size_t (*cred_authdata_len)(const void*);
  const unsigned char* (*cred_authdata_raw_ptr)(const void*);  // optional
  size_t (*cred_authdata_raw_len)(const void*);
  const unsigned char* (*cred_pubkey_ptr)(const void*);
  size_t (*cred_pubkey_len)(const void*);

  void* (*assert_new)();
  void (*assert_free)(void**);
  int (*assert_set_clientdata_hash)(void*, const unsigned char*, size_t);
  int (*assert_set_rp)(void*, const char*);
  int (*assert_allow_cred)(void*, const unsigned char*, size_t);
  int (*assert_set_up)(void*, int);
  int (*dev_get_assert)(void*, void*, const char*);
  size_t (*assert_count)(const void*);
  const unsigned char* (*assert_authdata_ptr)(const void*, size_t);  // CBOR-wrapped
  size_t (*assert_authdata_len)(const void*, size_t);
  const unsigned char* (*assert_authdata_raw_ptr)(const void*, size_t);  // optional (1.15)
  size_t (*assert_authdata_raw_len)(const void*, size_t);
  const unsigned char* (*assert_sig_ptr)(const void*, size_t);
  size_t (*assert_sig_len)(const void*, size_t);
  const unsigned char* (*assert_id_ptr)(const void*, size_t);
  size_t (*assert_id_len)(const void*, size_t);
};

template <typename T>
bool sym(void* lib, const char* name, T* out, bool needed = true) {
  void* p = dlsym(lib, name);
  *out = reinterpret_cast<T>(p);
  return p != nullptr || !needed;
}

const Fido* load() {
  void* lib = dlopen("libfido2.so.1", RTLD_NOW | RTLD_LOCAL);
  if (lib == nullptr) lib = dlopen("libfido2.so", RTLD_NOW | RTLD_LOCAL);
  if (lib == nullptr) return nullptr;
  Fido* f = new Fido();
  bool ok = sym(lib, "fido_init", &f->init) && sym(lib, "fido_dev_info_new", &f->dev_info_new) &&
            sym(lib, "fido_dev_info_free", &f->dev_info_free) &&
            sym(lib, "fido_dev_info_manifest", &f->dev_info_manifest) &&
            sym(lib, "fido_dev_info_ptr", &f->dev_info_ptr) && sym(lib, "fido_dev_info_path", &f->dev_info_path) &&
            sym(lib, "fido_dev_new", &f->dev_new) && sym(lib, "fido_dev_open", &f->dev_open) &&
            sym(lib, "fido_dev_close", &f->dev_close) && sym(lib, "fido_dev_free", &f->dev_free) &&
            sym(lib, "fido_dev_set_timeout", &f->dev_set_timeout, false) &&
            sym(lib, "fido_cred_new", &f->cred_new) && sym(lib, "fido_cred_free", &f->cred_free) &&
            sym(lib, "fido_cred_set_type", &f->cred_set_type) &&
            sym(lib, "fido_cred_set_clientdata_hash", &f->cred_set_clientdata_hash) &&
            sym(lib, "fido_cred_set_rp", &f->cred_set_rp) && sym(lib, "fido_cred_set_user", &f->cred_set_user) &&
            sym(lib, "fido_dev_make_cred", &f->dev_make_cred) && sym(lib, "fido_cred_id_ptr", &f->cred_id_ptr) &&
            sym(lib, "fido_cred_id_len", &f->cred_id_len) &&
            sym(lib, "fido_cred_authdata_ptr", &f->cred_authdata_ptr) &&
            sym(lib, "fido_cred_authdata_len", &f->cred_authdata_len) &&
            sym(lib, "fido_cred_authdata_raw_ptr", &f->cred_authdata_raw_ptr, false) &&
            sym(lib, "fido_cred_authdata_raw_len", &f->cred_authdata_raw_len, false) &&
            sym(lib, "fido_cred_pubkey_ptr", &f->cred_pubkey_ptr) &&
            sym(lib, "fido_cred_pubkey_len", &f->cred_pubkey_len) && sym(lib, "fido_assert_new", &f->assert_new) &&
            sym(lib, "fido_assert_free", &f->assert_free) &&
            sym(lib, "fido_assert_set_clientdata_hash", &f->assert_set_clientdata_hash) &&
            sym(lib, "fido_assert_set_rp", &f->assert_set_rp) &&
            sym(lib, "fido_assert_allow_cred", &f->assert_allow_cred) &&
            sym(lib, "fido_assert_set_up", &f->assert_set_up) &&
            sym(lib, "fido_dev_get_assert", &f->dev_get_assert) && sym(lib, "fido_assert_count", &f->assert_count) &&
            sym(lib, "fido_assert_authdata_ptr", &f->assert_authdata_ptr) &&
            sym(lib, "fido_assert_authdata_len", &f->assert_authdata_len) &&
            sym(lib, "fido_assert_authdata_raw_ptr", &f->assert_authdata_raw_ptr, false) &&
            sym(lib, "fido_assert_authdata_raw_len", &f->assert_authdata_raw_len, false) &&
            sym(lib, "fido_assert_sig_ptr", &f->assert_sig_ptr) && sym(lib, "fido_assert_sig_len", &f->assert_sig_len) &&
            sym(lib, "fido_assert_id_ptr", &f->assert_id_ptr) && sym(lib, "fido_assert_id_len", &f->assert_id_len);
  if (!ok) {
    delete f;
    dlclose(lib);
    return nullptr;
  }
  // A raw pointer without its length (or the other way round) is no use.
  if (f->cred_authdata_raw_ptr == nullptr || f->cred_authdata_raw_len == nullptr) {
    f->cred_authdata_raw_ptr = nullptr;
    f->cred_authdata_raw_len = nullptr;
  }
  if (f->assert_authdata_raw_ptr == nullptr || f->assert_authdata_raw_len == nullptr) {
    f->assert_authdata_raw_ptr = nullptr;
    f->assert_authdata_raw_len = nullptr;
  }
  f->init(0);
  return f;  // Kept for the app's life, as the library is.
}

// libfido2, loaded the first time it is wanted (thread-safe: a function's static); null where it isn't installed.
const Fido* fido() {
  static const Fido* loaded = load();
  return loaded;
}

std::string bytes(const unsigned char* p, size_t n) {
  return p == nullptr || n == 0 ? std::string() : std::string(reinterpret_cast<const char*>(p), n);
}

const unsigned char* data(const std::string& s) { return reinterpret_cast<const unsigned char*>(s.data()); }

// base64url without padding, as the Dart side writes it (SecurityKey.b64).
std::string b64(const std::string& raw) {
  gchar* s = g_base64_encode(data(raw), raw.size());
  std::string out(s);
  g_free(s);
  for (char& c : out) {
    if (c == '+') c = '-';
    if (c == '/') c = '_';
  }
  while (!out.empty() && out.back() == '=') out.pop_back();
  return out;
}

std::string unb64(const char* text) {
  std::string s(text);
  for (char& c : s) {
    if (c == '-') c = '+';
    if (c == '_') c = '/';
  }
  while (s.size() % 4 != 0) s.push_back('=');
  gsize n = 0;
  guchar* b = g_base64_decode(s.c_str(), &n);
  std::string out = bytes(b, n);
  g_free(b);
  return out;
}

std::string sha256(const std::string& in) {
  GChecksum* c = g_checksum_new(G_CHECKSUM_SHA256);
  g_checksum_update(c, data(in), static_cast<gssize>(in.size()));
  guint8 digest[32];
  gsize len = sizeof(digest);
  g_checksum_get_digest(c, digest, &len);
  g_checksum_free(c);
  return bytes(digest, len);
}

// The authenticator data out of the CBOR byte string libfido2's non-raw getters give; empty where it isn't one.
std::string unwrap(const unsigned char* p, size_t n) {
  if (p == nullptr || n == 0 || (p[0] >> 5) != 2) return std::string();
  const size_t info = p[0] & 31;
  size_t len = 0, at = 1;
  if (info < 24) {
    len = info;
  } else if (info == 24 && n >= 2) {
    len = p[1];
    at = 2;
  } else if (info == 25 && n >= 3) {
    len = (static_cast<size_t>(p[1]) << 8) | p[2];
    at = 3;
  } else if (info == 26 && n >= 5) {
    len = (static_cast<size_t>(p[1]) << 24) | (static_cast<size_t>(p[2]) << 16) | (static_cast<size_t>(p[3]) << 8) | p[4];
    at = 5;
  } else {
    return std::string();
  }
  return at + len == n ? bytes(p + at, len) : std::string();
}

// A P-256 key's x ‖ y (64 bytes, libfido2's es256_pk_t) as a COSE_Key: {1: 2, 3: -7, -1: 1, -2: x, -3: y}.
std::string cose(const unsigned char* xy) {
  static const unsigned char kHead[] = {0xa5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21, 0x58, 0x20};
  static const unsigned char kY[] = {0x22, 0x58, 0x20};
  std::string out = bytes(kHead, sizeof(kHead));
  out += bytes(xy, 32);
  out += bytes(kY, sizeof(kY));
  out += bytes(xy + 32, 32);
  return out;
}

enum class Kind { kMake, kAsk };

// What the app asked, copied out of the call for the worker thread.
struct Job {
  Kind kind = Kind::kMake;
  std::string rp_id, rp_name, user_id, user_name, challenge, client_data_hash;
  std::vector<std::string> ids;
};

// What the key said: nothing (the reply is null), an error for the app to show, or the answer.
struct Outcome {
  bool none = true;
  std::string error, id, auth_data, pub, sig;
};

Outcome error(const char* what) {
  Outcome o;
  o.none = false;
  o.error = what;
  return o;
}

Outcome failed(int r) {
  switch (r) {
    case 0x31:  // FIDO_ERR_PIN_INVALID
    case 0x32:  // FIDO_ERR_PIN_BLOCKED
    case 0x33:  // FIDO_ERR_PIN_AUTH_INVALID
    case 0x34:  // FIDO_ERR_PIN_AUTH_BLOCKED
    case 0x35:  // FIDO_ERR_PIN_NOT_SET: a key that always wants its PIN, and has none yet
    case 0x36:  // FIDO_ERR_PIN_REQUIRED (CTAP 2.1: PUAT_REQUIRED)
    case 0x3c:  // FIDO_ERR_UV_BLOCKED
      return error("pin");
    case kNoCredentials:
      return error("otherKey");
    default:
      return Outcome();  // Not touched in time, cancelled, pulled out: the contract's null.
  }
}

// The paths of the keys plugged in now (hidraw), in the order the system lists them.
std::vector<std::string> device_paths(const Fido* f) {
  std::vector<std::string> paths;
  void* list = f->dev_info_new(kMaxDevices);
  if (list == nullptr) return paths;
  size_t found = 0;
  if (f->dev_info_manifest(list, kMaxDevices, &found) == kOk) {
    for (size_t i = 0; i < found && i < kMaxDevices; i++) {
      const char* p = f->dev_info_path(f->dev_info_ptr(list, i));
      if (p != nullptr) paths.push_back(p);
    }
  }
  f->dev_info_free(&list, kMaxDevices);
  return paths;
}

void* open_device(const Fido* f, const std::string& path, int timeout_ms) {
  void* dev = f->dev_new();
  if (dev == nullptr) return nullptr;
  if (f->dev_open(dev, path.c_str()) != kOk) {
    f->dev_free(&dev);
    return nullptr;
  }
  if (f->dev_set_timeout != nullptr) f->dev_set_timeout(dev, timeout_ms);
  return dev;
}

void close_device(const Fido* f, void* dev) {
  f->dev_close(dev);
  f->dev_free(&dev);
}

// The first key plugged in that opens; null where none does.
void* first_device(const Fido* f, const std::vector<std::string>& paths, int timeout_ms) {
  for (const std::string& p : paths) {
    void* dev = open_device(f, p, timeout_ms);
    if (dev != nullptr) return dev;
  }
  return nullptr;
}

Outcome make(const Fido* f, const Job& job) {
  const std::vector<std::string> paths = device_paths(f);
  if (paths.empty()) return error("noKey");
  // Several keys plugged in: the first is the one made on (the person adds one key at a time).
  void* dev = first_device(f, paths, kTouchMs);
  if (dev == nullptr) return error("noKey");
  const std::string client_data = "{\"type\":\"webauthn.create\",\"challenge\":\"" + job.challenge +
                                  "\",\"origin\":\"https://" + job.rp_id + "\"}";
  const std::string cdh = sha256(client_data);
  void* cred = f->cred_new();
  Outcome o;
  if (cred != nullptr) {
    // ES256 only; no resident key (rk left out is off); user verification left out (the lock's PIN or fingerprint
    // was the first step); user presence is always asked for in a make.
    int r = f->cred_set_type(cred, kCoseEs256);
    if (r == kOk) r = f->cred_set_clientdata_hash(cred, data(cdh), cdh.size());
    if (r == kOk) r = f->cred_set_rp(cred, job.rp_id.c_str(), job.rp_name.c_str());
    if (r == kOk) {
      r = f->cred_set_user(cred, data(job.user_id), job.user_id.size(), job.user_name.c_str(), job.user_name.c_str(),
                           nullptr);
    }
    if (r == kOk) r = f->dev_make_cred(dev, cred, nullptr);
    if (r != kOk) {
      o = failed(r);
    } else {
      Outcome got;
      got.none = false;
      got.id = bytes(f->cred_id_ptr(cred), f->cred_id_len(cred));
      got.auth_data = f->cred_authdata_raw_ptr != nullptr
                          ? bytes(f->cred_authdata_raw_ptr(cred), f->cred_authdata_raw_len(cred))
                          : unwrap(f->cred_authdata_ptr(cred), f->cred_authdata_len(cred));
      if (f->cred_pubkey_len(cred) == 64 && f->cred_pubkey_ptr(cred) != nullptr) got.pub = cose(f->cred_pubkey_ptr(cred));
      if (!got.id.empty() && (!got.auth_data.empty() || !got.pub.empty())) o = got;
    }
    f->cred_free(&cred);
  }
  close_device(f, dev);
  return o;
}

// An assertion of [job] on [dev], with the key's touch asked for or not ([up]); FIDO_OK or libfido2's error. [out] is
// the assertion, freed by the caller, where one is wanted.
int assert_on(const Fido* f, void* dev, const Job& job, int up, void** out) {
  void* as = f->assert_new();
  if (as == nullptr) return -9;  // FIDO_ERR_INTERNAL
  int r = f->assert_set_rp(as, job.rp_id.c_str());
  if (r == kOk) r = f->assert_set_clientdata_hash(as, data(job.client_data_hash), job.client_data_hash.size());
  for (const std::string& id : job.ids) {
    if (r == kOk) r = f->assert_allow_cred(as, data(id), id.size());
  }
  if (r == kOk) r = f->assert_set_up(as, up);
  if (r == kOk) r = f->dev_get_assert(dev, as, nullptr);
  if (r == kOk && out != nullptr) {
    *out = as;
  } else {
    f->assert_free(&as);
  }
  return r;
}

Outcome ask(const Fido* f, const Job& job) {
  const std::vector<std::string> paths = device_paths(f);
  if (paths.empty()) return error("noKey");
  void* dev = nullptr;
  if (paths.size() > 1) {
    // Several keys plugged in: the one that holds the credential, asked without a touch (CTAP's up=false, U2F's
    // check-only). Where none says so (some keys don't answer such a question), the first.
    for (const std::string& p : paths) {
      void* probe = open_device(f, p, kProbeMs);
      if (probe == nullptr) continue;
      const bool holds = assert_on(f, probe, job, kOptFalse, nullptr) == kOk;
      close_device(f, probe);
      if (holds) {
        dev = open_device(f, p, kTouchMs);
        if (dev != nullptr) break;
      }
    }
  }
  if (dev == nullptr) dev = first_device(f, paths, kTouchMs);
  if (dev == nullptr) return error("noKey");
  void* as = nullptr;
  const int r = assert_on(f, dev, job, kOptTrue, &as);
  Outcome o;
  if (r != kOk) {
    o = failed(r);
  } else if (f->assert_count(as) >= 1) {
    Outcome got;
    got.none = false;
    got.auth_data = f->assert_authdata_raw_ptr != nullptr
                        ? bytes(f->assert_authdata_raw_ptr(as, 0), f->assert_authdata_raw_len(as, 0))
                        : unwrap(f->assert_authdata_ptr(as, 0), f->assert_authdata_len(as, 0));
    got.sig = bytes(f->assert_sig_ptr(as, 0), f->assert_sig_len(as, 0));
    got.id = bytes(f->assert_id_ptr(as, 0), f->assert_id_len(as, 0));
    // A key asked with one credential may leave out which one it used (CTAP 2: allowed for a list of one).
    if (got.id.empty() && job.ids.size() == 1) got.id = job.ids[0];
    if (!got.auth_data.empty() && !got.sig.empty() && !got.id.empty()) o = got;
  }
  if (as != nullptr) f->assert_free(&as);
  close_device(f, dev);
  return o;
}

FlMethodChannel* g_channel = nullptr;
// One make or ask at a time: a key answers one question at once. A second while one runs is answered null.
std::atomic<bool> g_busy{false};

void job_free(gpointer p) { delete static_cast<Job*>(p); }
void outcome_free(gpointer p) { delete static_cast<Outcome*>(p); }

void worker(GTask* task, gpointer source, gpointer task_data, GCancellable* cancellable) {
  const Job* job = static_cast<const Job*>(task_data);
  const Fido* f = fido();
  Outcome* o = new Outcome();
  if (f != nullptr) *o = job->kind == Kind::kMake ? make(f, *job) : ask(f, *job);
  g_task_return_pointer(task, o, outcome_free);
}

FlValue* reply_of(const Outcome* o, Kind kind) {
  if (o == nullptr || o->none) return fl_value_new_null();
  FlValue* map = fl_value_new_map();
  if (!o->error.empty()) {
    fl_value_set_string_take(map, "error", fl_value_new_string(o->error.c_str()));
    return map;
  }
  fl_value_set_string_take(map, "id", fl_value_new_string(b64(o->id).c_str()));
  fl_value_set_string_take(map, "authData", fl_value_new_string(b64(o->auth_data).c_str()));
  if (kind == Kind::kMake) {
    fl_value_set_string_take(map, "pub", o->pub.empty() ? fl_value_new_null() : fl_value_new_string(b64(o->pub).c_str()));
  } else {
    fl_value_set_string_take(map, "sig", fl_value_new_string(b64(o->sig).c_str()));
    // The key signed the client data hash the app gave: there is no client data JSON of the system's.
    fl_value_set_string_take(map, "clientData", fl_value_new_null());
  }
  return map;
}

// Back on the main thread: the answer to the call the job came from.
void done(GObject* source, GAsyncResult* result, gpointer user_data) {
  FlMethodCall* call = FL_METHOD_CALL(user_data);
  const Job* job = static_cast<const Job*>(g_task_get_task_data(G_TASK(result)));
  const Kind kind = job != nullptr ? job->kind : Kind::kMake;
  Outcome* o = static_cast<Outcome*>(g_task_propagate_pointer(G_TASK(result), nullptr));
  g_busy = false;
  g_autoptr(FlValue) reply = reply_of(o, kind);
  delete o;
  fl_method_call_respond_success(call, reply, nullptr);
  g_object_unref(call);
}

const gchar* text(FlValue* args, const char* key) {
  FlValue* v = fl_value_lookup_string(args, key);
  return v != nullptr && fl_value_get_type(v) == FL_VALUE_TYPE_STRING ? fl_value_get_string(v) : nullptr;
}

// The call's arguments as a job; false where something the contract names is missing.
bool parse(FlValue* args, Kind kind, Job* job) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) return false;
  job->kind = kind;
  const gchar* rp_id = text(args, "rpId");
  job->rp_id = rp_id != nullptr && rp_id[0] != '\0' ? rp_id : "satellite.im";
  const gchar* challenge = text(args, "challenge");
  if (challenge == nullptr) return false;
  job->challenge = challenge;
  if (kind == Kind::kMake) {
    const gchar* rp_name = text(args, "rpName");
    const gchar* user_id = text(args, "userId");
    const gchar* user_name = text(args, "userName");
    if (user_id == nullptr || user_name == nullptr) return false;
    job->rp_name = rp_name != nullptr ? rp_name : "Uplink";
    job->user_id = unb64(user_id);
    job->user_name = user_name;
    return !job->user_id.empty();
  }
  const gchar* cdh = text(args, "clientDataHash");
  if (cdh != nullptr) {
    job->client_data_hash = unb64(cdh);
  } else {
    // Not given: the one the Dart side would have made (SecurityKeyPlatform.ask).
    job->client_data_hash = sha256("{\"type\":\"webauthn.get\",\"challenge\":\"" + job->challenge +
                                   "\",\"origin\":\"https://" + job->rp_id + "\"}");
  }
  if (job->client_data_hash.size() != 32) return false;
  FlValue* ids = fl_value_lookup_string(args, "ids");
  if (ids == nullptr || fl_value_get_type(ids) != FL_VALUE_TYPE_LIST) return false;
  for (size_t i = 0; i < fl_value_get_length(ids); i++) {
    FlValue* id = fl_value_get_list_value(ids, i);
    if (fl_value_get_type(id) != FL_VALUE_TYPE_STRING) continue;
    std::string raw = unb64(fl_value_get_string(id));
    if (!raw.empty()) job->ids.push_back(raw);
  }
  // No credential to ask for: the lock's are not kept on the key (no resident key), so there is nothing to sign.
  return !job->ids.empty();
}

void respond_null(FlMethodCall* call) {
  g_autoptr(FlValue) none = fl_value_new_null();
  fl_method_call_respond_success(call, none, nullptr);
}

void method_call(FlMethodChannel* channel, FlMethodCall* call, gpointer user_data) {
  const gchar* name = fl_method_call_get_name(call);
  if (strcmp(name, "pasteImage") == 0) {
    paste_image(call);
    return;
  }
  if (strcmp(name, "lockKeyCan") == 0) {
    g_autoptr(FlValue) can = fl_value_new_bool(fido() != nullptr);
    fl_method_call_respond_success(call, can, nullptr);
    return;
  }
  Kind kind;
  if (strcmp(name, "lockKeyMake") == 0) {
    kind = Kind::kMake;
  } else if (strcmp(name, "lockKeyAsk") == 0) {
    kind = Kind::kAsk;
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  Job* job = new Job();
  if (fido() == nullptr || !parse(fl_method_call_get_args(call), kind, job)) {
    delete job;
    respond_null(call);
    return;
  }
  if (g_busy.exchange(true)) {
    delete job;
    respond_null(call);
    return;
  }
  GTask* task = g_task_new(nullptr, nullptr, done, g_object_ref(call));
  g_task_set_task_data(task, job, job_free);
  g_task_run_in_thread(task, worker);
  g_object_unref(task);
}

}  // namespace

void security_key_attach(FlView* view) {
  if (g_channel != nullptr) return;
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(fl_view_get_engine(view));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_channel = fl_method_channel_new(messenger, "ghost_desktop/system", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(g_channel, method_call, nullptr, nullptr);
}
