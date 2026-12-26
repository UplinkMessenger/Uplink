// The core's own thread in a browser: a second copy of uplink_core.wasm, for what may take its time. dart/lib/src/door_web.dart
// sends it the core once and then what it asks, which is answered in that order.
let module, core;

/** A copy of the core, which has its random bytes from the browser. */
const start = () => {
  const { exports } = new WebAssembly.Instance(module, {
    env: { uplink_random: (at, length) => crypto.getRandomValues(new Uint8Array(exports.memory.buffer, at, length)) },
  });
  return exports;
};

onmessage = ({ data }) => {
  if (data.module) {
    module = data.module;
    core = start();
    return;
  }
  const { ticket, number, request } = data;
  let said = null;
  try {
    const room = core.uplink_room(0, request.length);
    new Uint8Array(core.memory.buffer, room, request.length).set(request);
    const at = core.uplink_call(number, room, request.length);
    said = new Uint8Array(core.memory.buffer, at, core.uplink_len(at)).slice();
    core.uplink_free(at);
    // A copy never gives memory back: one that took much (a password's stretching takes 64 MB) makes way for another.
    if (core.memory.buffer.byteLength > 32 << 20) core = start();
  } catch {
    // A fault stops a copy where it stands. The next request gets a new one, which has kept nothing of the old one's.
    core = start();
  }
  postMessage({ ticket, said }, said ? [said.buffer] : []);
};
