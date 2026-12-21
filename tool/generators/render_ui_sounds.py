#!/usr/bin/env python3
"""Render experimental sounds under build/ without replacing the Satellite HUD recordings.

Run python3 tool/generators/render_ui_sounds.py from anywhere. Requires ffmpeg with libopus.
Pass --reel path.wav for a listening copy, with every cue at its authored level.
"""
import argparse
import array
import math
from pathlib import Path
import subprocess
import sys
import wave

ROOT = Path(__file__).resolve().parents[2]
OUTPUT = ROOT / 'build/experimental-sounds'
ASSETS = OUTPUT / 'sounds'
RAW = OUTPUT / 'raw'
RATE = 44100
TAU = 2 * math.pi
# D major pentatonic, expressed in semitones from concert A.
D, E, FS, A, B = -7, -5, -3, 0, 2


class Cue:
    def __init__(self, ms, peak):
        self.samples = [0.] * round(ms * RATE / 1000)
        self.peak = peak

    def strike(self, at, note, duration, level=1., *, glass=.5, bend=0., attack=4):
        """A rounded mallet, with a short pitch scoop and two faster-decaying glass modes.

        All times in ms. Bend is the initial pitch offset in semitones. Integrating
        the pitch envelope keeps the phase continuous even for a fast sweep.
        """
        start = round(at * RATE / 1000)
        length = round(duration * RATE / 1000)
        assert start + length <= len(self.samples) + 1
        frequency = 440 * 2 ** (note / 12)
        offset = 2 ** (bend / 12) - 1
        slide = min(.045, duration / 5000)
        for i in range(min(length, len(self.samples) - start)):
            t = i / RATE
            x = i / length
            p = TAU * frequency * (t + offset * slide * (1 - math.exp(-t / slide)))
            env = math.sin(min(1, 1000 * t / attack) * math.pi / 2) ** 2
            env *= math.exp(-4.6 * x) * min(1., (1 - x) * 10) ** 2
            # The contact has a little edge. The tail resolves to the fundamental
            # and a much quieter, slightly detuned pair an octave above it.
            touch = math.exp(-t / .014)
            body = math.sin(p + (.15 + .44 * glass) * touch * math.sin(2.01 * p))
            body += .26 * math.sin(.5 * p) * math.exp(-2 * x)
            body += (.09 + .18 * glass) * math.cos(TAU * 3.1 * t) * math.sin(2 * p)
            top = .27 * math.sin(3.012 * p) + .13 * math.sin(5.17 * p)
            self.samples[start + i] += level * env * (body + glass * math.exp(-12 * x) * top)

    def air(self, at, duration, opening):
        """A narrow, airy swell for the headphones and screen, mirrored on close."""
        start = round(at * RATE / 1000)
        length = round(duration * RATE / 1000)
        seed, slow, fast = 71, 0., 0.
        for i in range(length):
            x = i / length if opening else 1 - i / length
            seed = (1664525 * seed + 1013904223) & 0xffffffff
            noise = seed / 2147483648 - 1
            slow += .039 * (noise - slow)
            fast += (.07 + .32 * x * x) * (noise - fast)
            self.samples[start + i] += .28 * math.sin(math.pi * x) ** 2 * (fast - slow)

    def pcm(self):
        gain = 32767 * self.peak / max(map(abs, self.samples))
        return array.array('h', (round(s * gain) for s in self.samples))


def score():
    # A rising sixth for a message. Activity answers with a single, higher
    # chord. Two damped knocks a minor third apart mean a send failed.
    c = Cue(510, .41)
    c.strike(0, D+12, 230, .76, glass=.38, bend=-1.6)
    c.strike(91, B+12, 410, glass=.74, bend=-.45)
    c.strike(105, FS+12, 320, .22, glass=.2, attack=14)
    yield 'new-message', c

    c = Cue(400, .40)
    c.strike(0, A+12, 385, glass=.87, bend=-2.1)
    c.strike(28, D+24, 300, .42, glass=.48, attack=9)
    yield 'notification', c

    c = Cue(350, .43)
    c.strike(0, A, 165, glass=.12, bend=1.2)
    c.strike(128, FS, 212, .9, glass=.18, bend=1.8)
    yield 'error', c

    # The incoming call quotes the message interval, then answers lower.
    # Leave more than a second of digital silence before each repeat.
    c = Cue(3360, .38)
    for at, note, level in [(0, D+12, .8), (148, B+12, 1), (364, A+12, .76),
                            (882, FS+12, .73), (1030, A+12, .86), (1246, E+12, .62)]:
        c.strike(at, note, 690, level, glass=.58, bend=-.48, attack=9)
        c.strike(at+38, note-12, 790, level*.32, glass=.17, attack=26)
        c.strike(at+184, note+12, 372, level*.085, glass=.21, attack=19)
    yield 'incoming-call', c

    c = Cue(2880, .36)
    for at, level in [(0, 1), (366, .78)]:
        c.strike(at, A, 565, level, glass=.1, attack=36, bend=-.32)
        c.strike(at+12, E+12, 550, level*.38, glass=.19, attack=42)
    yield 'outgoing-call', c

    # Short tactile pairs. Closing always falls and darkens. Push to talk
    # needs only one tick, short enough to finish before the first syllable.
    for opening in [False, True]:
        first, last = (A, FS+12) if opening else (FS+12, A)
        c = Cue(174, .43)
        c.strike(0, first, 84, .7, glass=.32, attack=2)
        c.strike(49, last, 120, glass=.51 if opening else .07, bend=-2 if opening else 2, attack=2.8)
        yield 'unmute' if opening else 'mute', c

        c = Cue(294, .46)
        c.air(0, 179, opening)
        c.strike(0, D if opening else A, 188, .73, glass=.14, bend=2)
        c.strike(78, A if opening else D, 211, glass=.47 if opening else .06, bend=-5 if opening else 5)
        yield 'undeafen' if opening else 'deafen', c

        c = Cue(78, .32)
        c.strike(0, A+12 if opening else D+12, 76, glass=.24, bend=-4 if opening else 4, attack=1.7)
        yield 'ptt-on' if opening else 'ptt-off', c

    # Movement between rooms has a dip in the middle. A new participant
    # uses just the end of the connection motif, so it stays in the background.
    c = Cue(201, .33)
    c.strike(0, B, 194, glass=.37, bend=-5)
    c.strike(33, E+12, 158, .39, glass=.35, bend=-2)
    yield 'user-joined', c

    c = Cue(315, .38)
    for at, note in [(0, A+12), (63, E+12), (129, B+12)]:
        c.strike(at, note, 179, glass=.35, bend=-1.5)
    yield 'user-moved', c

    for opening in [True, False]:
        c = Cue(522, .41)
        notes = [D, A, E+12]
        for i, note in enumerate(notes if opening else reversed(notes)):
            c.strike(i*82, note, 220 if i < 2 else 350, .78 if i < 2 else 1.,
                     glass=.43 if opening else .24, bend=-1.6 if opening else 1.6)
        yield 'connected' if opening else 'disconnected', c

        c = Cue(594, .39)
        c.air(0, 330, opening)
        notes = [D+12, FS+12, A+12, D+24]
        for i, note in enumerate(notes if opening else reversed(notes)):
            c.strike(i*55, note, 420, .94 - i*.09, glass=.67, bend=-.5 if opening else .5, attack=11)
        yield 'stream-started' if opening else 'stream-ended', c


def write(path, samples):
    with wave.open(str(path), 'wb') as out:
        out.setparams((1, 2, RATE, 0, 'NONE', 'NONE'))
        if sys.byteorder != 'little':
            samples = samples[:]
            samples.byteswap()
        out.writeframes(samples.tobytes())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--reel', type=Path)
    args = parser.parse_args()
    ASSETS.mkdir(parents=True, exist_ok=True)
    RAW.mkdir(parents=True, exist_ok=True)
    cues = {name: cue.pcm() for name, cue in score()}
    for name, samples in cues.items():
        write(ASSETS / (name + '.wav'), samples)

    # The existing Messages channel points to the HUD resource. Keep its name
    # and its place first in res/raw for devices that stored a numeric URI.
    for name, resource, gain in [('new-message', 'notify_message_hud', 1),
                                 ('notification', 'notify_social', .33), ('error', 'notify_problem', .33)]:
        subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', ASSETS / (name + '.wav'),
                        '-af', f'volume={gain}', '-ar', '48000', '-c:a', 'libopus', '-b:a', '96k',
                        '-bitexact', RAW / (resource + '.ogg')], check=True)

    if args.reel:
        reel = array.array('h')
        for name in ['new-message', 'notification', 'error', 'incoming-call', 'outgoing-call',
                     'connected', 'user-joined', 'user-moved', 'disconnected', 'mute', 'unmute',
                     'deafen', 'undeafen', 'ptt-on', 'ptt-off', 'stream-started', 'stream-ended']:
            print(f'{len(reel)/RATE:5.2f}s  {name}')
            reel.extend(cues[name])
            reel.extend([0] * (RATE // 3))
        write(args.reel, reel)


if __name__ == '__main__':
    main()
