// Drive the production capture filter without opening a device. The caller
// reads back the exact samples a WebRTC sender and the room taps would see.
#include "../../../../native/whispers/whisper.h"

WhisperCapture *create_gate(void) { return whisper_create(); }
void free_gate(WhisperCapture *w) {
  pthread_mutex_destroy(&w->lock);
  free(w);
}
void set_gate(WhisperCapture *w, int mode) { whisper_set(w, mode); }
int read_gate(WhisperCapture *w, int16_t *out) { return whisper_read(w, out); }

int capture(WhisperCapture *w, int value) {
  float block[480];
  for (int i = 0; i < 480; i++) block[i] = value;
  int hidden = whisper_filter(w, block, 480);
  for (int i = 0; i < 480; i++) {
    if (block[i] != (hidden ? 0 : value)) return -1;
  }
  return hidden ? 0 : value;
}
