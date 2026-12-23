# A stand-in sound for the call sign films: struck glass, four notes each, from the notes a film wrote. The real one is
# to be built round the app's notification sound.
#
#   node tool/motion/film.mjs call-sign
#   python3 tool/motion/call_sign.py build/motion/call-sign.notes.json build/motion/call-sign.wav 7.8
import json, sys, wave, numpy as np
src, out, length = sys.argv[1], sys.argv[2], float(sys.argv[3])
R = 48000
mix = np.zeros(int(R * (length + 1)))
for s in json.load(open(src)):
    for n in s['notes']:
        a = int(R * (s['at'] / 1000 + n['at'])); ring = max(.9, n['long'] * 2.6)
        t = np.arange(int(R * ring)) / R; f = n['hz']
        tone = sum(g * np.sin(2 * np.pi * f * m * t) * np.exp(-t * d) for m, g, d in ((1, 1, 4.2), (2, .22, 7), (2.756, .16, 12), (5.4, .05, 26)))
        tone *= np.minimum(1, t / .004) * np.minimum(1, (ring - t) / .08)
        b = min(len(mix), a + len(tone)); mix[a:b] += tone[:b - a]
room = np.zeros_like(mix)
for d, g in ((.031, .3), (.047, .24), (.083, .18), (.127, .13), (.19, .08), (.27, .05)):
    k = int(R * d); room[k:] += mix[:-k] * g
mix = (mix + room)[:int(R * length)]
mix *= .5 / np.abs(mix).max()
w = wave.open(out, 'wb'); w.setnchannels(1); w.setsampwidth(2); w.setframerate(R); w.writeframes((mix * 32767).astype('<i2').tobytes()); w.close()
