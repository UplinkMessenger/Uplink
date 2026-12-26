// The core's own thread in a browser: a second copy of uplink_core.wasm, for what may take its time. dart/lib/src/door_web.dart
// sends it the core once and then what it asks, which is answered in that order.
let module, core;

onmessage = ({ data }) => {
  if (data.module) {
    module = data.module;
    core = new WebAssembly.Instance(module).exports;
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
  } catch {
    // A fault stops a copy where it stands. The next request gets a new one, which has kept nothing of the old one's.
    core = new WebAssembly.Instance(module).exports;
  }
  postMessage({ ticket, said }, said ? [said.buffer] : []);
};
