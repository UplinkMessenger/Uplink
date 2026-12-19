// Shared by WebRTC's Apple and Android capture hooks. This runs BEFORE any
// stateful processing (including the voice changer), recording or caption tap.
// Only the main thread changes modes. The audio callback never waits for it.
#pragma once
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

enum { whisper_block = 160, whisper_capacity = 12 * whisper_block };
typedef struct {
  pthread_mutex_t lock;
  int mode, count, discard;
  int16_t samples[whisper_capacity];
} WhisperCapture;

static inline WhisperCapture *whisper_create(void) {
  WhisperCapture *w = (WhisperCapture *)calloc(1, sizeof(WhisperCapture));
  if (w) pthread_mutex_init(&w->lock, NULL);
  return w;
}

// 0 = room, 1 = nobody, 2 = private. Purge on EVERY change, including
// reselecting the same peer. Drain by actual capture blocks, not wall time:
// a suspended microphone must not skip the guard on its way back up.
static inline void whisper_set(WhisperCapture *w, int mode) {
  pthread_mutex_lock(&w->lock);
  memset(w->samples, 0, sizeof(w->samples));
  w->count = 0;
  if ((mode == 0 && w->mode != 0) || w->mode == 2) w->discard = 25;
  if (mode == 2 && w->discard < 3) w->discard = 3;
  w->mode = mode;
  pthread_mutex_unlock(&w->lock);
}

// A 10 ms block, floats on WebRTC's 16-bit scale. True means the caller
// must silence ALL remaining channels and skip the public processing chain.
static inline int whisper_filter(WhisperCapture *w, float *mono, int frames) {
  if (!w || frames <= 0) return 0;
  if (pthread_mutex_trylock(&w->lock) != 0) {
    memset(mono, 0, frames * sizeof(float));
    return 1;
  }
  int hidden = w->mode != 0 || w->discard > 0;
  if (w->discard > 0) {
    w->discard--;
  } else if (w->mode == 2 && frames >= 80 && frames <= 960) {
    // Bound latency if the UI thread stalls. Send mono PCM16 at 16 kHz.
    if (w->count + whisper_block > whisper_capacity) w->count = 0;
    for (int i = 0; i < whisper_block; ++i) {
      int start = i * frames / whisper_block, end = (i + 1) * frames / whisper_block;
      if (end == start) end++;
      float sum = 0;
      for (int j = start; j < end; j++) sum += mono[j];
      float x = sum / (end - start);
      w->samples[w->count++] = x != x ? 0 : x < -32768 ? -32768 : x > 32767 ? 32767 : (int16_t)x;
    }
  }
  if (hidden) memset(mono, 0, frames * sizeof(float));
  pthread_mutex_unlock(&w->lock);
  return hidden;
}

static inline int whisper_read(WhisperCapture *w, int16_t *out) {
  pthread_mutex_lock(&w->lock);
  int n = w->count;
  memcpy(out, w->samples, n * sizeof(int16_t));
  memset(w->samples, 0, n * sizeof(int16_t));
  w->count = 0;
  pthread_mutex_unlock(&w->lock);
  return n;
}
