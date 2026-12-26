//! A call's recording. Each voice is a file of its own: samples of 16 bits, 48,000 a second, one channel. An hour of
//! one is 346 MB, so a file is only ever read a second or so at a time.
use crate::calls::Refusal;
use crate::{calls, wire};
use std::fs::File;
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::Path;

/// How many samples a second has.
const SECOND: usize = 48_000;
/// How many each reading of a waveform is the loudest of: a tenth of a second.
const READING: usize = SECOND / 10;
/// How far a voice's loudness goes from one sample to the next. A mute or a fader's move takes a hundredth of a second,
/// so that it is never a click.
const FADE: f64 = 2.0 / 480.0;

type Sample = [u8; 2];

wire! {
    /// A voice for the mix.
    pub struct VoiceTrack<'a> {
        pub path: &'a str,
        /// How loud it is to be, from each of these samples on. As it was recorded until the first.
        pub gains: Vec<GainPoint>,
        /// Where its samples are to go too, as they are.
        pub alone: Option<&'a str>,
    }
    pub struct GainPoint {
        pub sample: i64,
        pub gain: f64,
    }
    /// What a waveform is drawn from.
    pub struct Waveform {
        /// How loud it gets in each stretch of it, 0 to 1.
        pub peaks: Vec<f64>,
        /// How many samples it has.
        pub samples: i64,
    }
}

calls! {
    aside {
        /// Mixes voices into one, at `out`. Their files begin with `header` bytes that are no sound; what is written has
        /// none.
        pub fn mix_voices(voices: Vec<VoiceTrack>, header: u32, out: &str) -> Result<(), Refusal> {
            let mut out = File::create(out)?;
            let mut tracks = voices.into_iter().map(|voice| Track::open(voice, header)).collect::<Result<Vec<_>, _>>()?;
            let (mut bytes, mut sum) = (Vec::new(), vec![0.0; SECOND]);
            for start in (0..).step_by(SECOND) {
                let mut longest = 0;
                for track in &mut tracks {
                    some(&mut track.file, SECOND, &mut bytes)?;
                    if let Some(alone) = &mut track.alone {
                        alone.write_all(&bytes)?;
                    }
                    let samples = bytes.as_chunks().0;
                    track.add(samples, &mut sum, start);
                    longest = longest.max(samples.len());
                }
                if longest == 0 {
                    break;
                }
                bytes.clear();
                bytes.extend(sum[..longest].iter().flat_map(|sum| (sum.round() as i16).to_le_bytes()));
                sum.fill(0.0);
                out.write_all(&bytes)?;
            }
            Ok(())
        }

        /// The waveform of the sound at `path`, past a `header` of so many bytes: the loudest of each `step` samples.
        pub fn waveform(path: &str, header: u32, step: u32) -> Result<Waveform, Refusal> {
            let mut sound = File::open(path)?;
            sound.seek(SeekFrom::Start(header.into()))?;
            let step = step.max(1) as usize;
            let (mut bytes, mut wave) = (Vec::new(), Waveform { peaks: Vec::new(), samples: 0 });
            while some(&mut sound, (SECOND / step).max(1) * step, &mut bytes)? {
                wave.add(bytes.as_chunks().0, step);
            }
            Ok(wave)
        }

        /// Makes a voice of the sound a device decoded to `raw` (`rate` samples a second for each of its `channels`, side
        /// by side): a WAV at `wav`, for a player, there only once all of it is on the disk. Until then it is
        /// `.part.wav`. Its waveform has a reading for each tenth of a second.
        pub fn voice_wav(raw: &str, rate: u32, channels: u32, wav: &str) -> Result<Waveform, Refusal> {
            let (rate, channels) = (rate.max(1) as usize, channels.max(1) as usize);
            let (whole, part) = (wav, Path::new(wav).with_extension("part.wav"));
            let (mut raw, mut wav) = (File::open(raw)?, File::create(&part)?);
            let (mut bytes, mut wave) = (Vec::new(), Waveform { peaks: Vec::new(), samples: 0 });
            wav.write_all(&wav_header(0))?;
            // By whole seconds, so that each begins on a sample of both rates.
            while some(&mut raw, rate * channels, &mut bytes)? {
                if (rate, channels) != (SECOND, 1) {
                    bytes = voice(bytes.as_chunks().0, rate, channels);
                }
                let samples = bytes.as_chunks().0;
                wave.add(samples, READING);
                wav.write_all(samples.as_flattened())?;
            }
            wav.rewind()?;
            wav.write_all(&wav_header(wave.samples * 2))?;
            wav.sync_all()?;
            drop(wav);
            std::fs::rename(part, whole)?;
            Ok(wave)
        }
    }
}

/// Reads the next `count` samples, or as many as are left. False where none is.
fn some(from: &mut File, count: usize, to: &mut Vec<u8>) -> std::io::Result<bool> {
    to.clear();
    Ok(from.take(count as u64 * 2).read_to_end(to)? > 0)
}

struct Track {
    file: File,
    gains: Vec<GainPoint>,
    alone: Option<File>,
    /// The gain to come next, and how loud it is now.
    next: usize,
    gain: f64,
}

impl Track {
    fn open(voice: VoiceTrack, header: u32) -> std::io::Result<Self> {
        let mut file = File::open(voice.path)?;
        file.seek(SeekFrom::Start(header.into()))?;
        let alone = voice.alone.map(File::create).transpose()?;
        Ok(Self { file, gains: voice.gains, alone, next: 0, gain: 1.0 })
    }

    /// Adds the next of its samples, the first of them being the recording's `start`th.
    fn add(&mut self, samples: &[Sample], sum: &mut [f64], start: i64) {
        let loud = |sample: Sample, gain: f64| f64::from(i16::from_le_bytes(sample)) * gain;
        let mut i = 0;
        while i < samples.len() {
            while self.gains.get(self.next).is_some_and(|point| point.sample <= start + i as i64) {
                self.next += 1;
            }
            let goal = self.next.checked_sub(1).map_or(1.0, |last| self.gains[last].gain);
            let until = self.gains.get(self.next).map_or(samples.len(), |point| samples.len().min((point.sample - start) as usize));
            // Added up a step at a time, not worked out: where a sum lies halfway between two samples goes by it.
            while i < until && self.gain != goal {
                self.gain = if self.gain < goal { (self.gain + FADE).min(goal) } else { (self.gain - FADE).max(goal) };
                sum[i] += loud(samples[i], self.gain);
                i += 1;
            }
            for (sum, &sample) in sum[i..until].iter_mut().zip(&samples[i..until]) {
                *sum += loud(sample, self.gain);
            }
            i = until;
        }
    }
}

impl Waveform {
    fn add(&mut self, samples: &[Sample], step: usize) {
        self.samples += samples.len() as i64;
        self.peaks.extend(samples.chunks(step).map(|some| {
            let loudest = some.iter().map(|&sample| i16::from_le_bytes(sample).unsigned_abs()).max();
            f64::from(loudest.unwrap_or(0)) / 32768.0
        }));
    }
}

/// A second of sound, or the last of one, as a voice's: its channels' average, from the frame each sample falls in.
fn voice(sound: &[Sample], rate: usize, channels: usize) -> Vec<u8> {
    let frames = sound.len() / channels;
    let samples = 0..frames * SECOND / rate;
    let average = |i: usize| {
        let frame = &sound[i * rate / SECOND * channels..][..channels];
        frame.iter().map(|&sample| i64::from(i16::from_le_bytes(sample))).sum::<i64>() / channels as i64
    };
    samples.flat_map(|i| (average(i) as i16).to_le_bytes()).collect()
}

/// What a WAV of a voice begins with, `length` being the bytes of sound in it.
fn wav_header(length: i64) -> Vec<u8> {
    let (length, second) = (length as u32, SECOND as u32);
    let mut to = Vec::with_capacity(44);
    to.extend(b"RIFF");
    to.extend(length.wrapping_add(36).to_le_bytes());
    to.extend(b"WAVEfmt ");
    to.extend(16u32.to_le_bytes());
    // Plain samples, one channel; how many a second, in samples and in bytes; two bytes a sample, of 16 bits.
    to.extend([1u16, 1].iter().flat_map(|n| n.to_le_bytes()));
    to.extend([second, second * 2].iter().flat_map(|n| n.to_le_bytes()));
    to.extend([2u16, 16].iter().flat_map(|n| n.to_le_bytes()));
    to.extend(b"data");
    to.extend(length.to_le_bytes());
    to
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    struct Folder(PathBuf);

    impl Folder {
        fn new(name: &str) -> Self {
            let folder = std::env::temp_dir().join(format!("uplink-core-{name}-{}", std::process::id()));
            std::fs::create_dir_all(&folder).unwrap();
            Self(folder)
        }
        fn at(&self, name: &str) -> String {
            self.0.join(name).to_str().unwrap().into()
        }
        fn write(&self, name: &str, samples: &[i16]) -> String {
            std::fs::write(self.at(name), bytes(samples)).unwrap();
            self.at(name)
        }
        fn read(&self, name: &str) -> Vec<i16> {
            let bytes = std::fs::read(self.at(name)).unwrap();
            bytes.as_chunks().0.iter().map(|&sample| i16::from_le_bytes(sample)).collect()
        }
    }

    impl Drop for Folder {
        fn drop(&mut self) {
            std::fs::remove_dir_all(&self.0).unwrap();
        }
    }

    fn bytes(samples: &[i16]) -> Vec<u8> {
        samples.iter().flat_map(|sample| sample.to_le_bytes()).collect()
    }

    fn track<'a>(path: &'a str, gains: &[(i64, f64)], alone: Option<&'a str>) -> VoiceTrack<'a> {
        VoiceTrack { path, gains: gains.iter().map(|&(sample, gain)| GainPoint { sample, gain }).collect(), alone }
    }

    #[test]
    fn a_mix_is_rounded_once_and_never_more_than_a_sample_holds() {
        let dir = Folder::new("mix");
        let (a, b) = (dir.write("a", &[1, -3, 30_000, -30_000, 7]), dir.write("b", &[0, 0, 30_000, -30_000]));
        let (alone, out) = (dir.at("alone"), dir.at("out"));
        let half = [(-480, 0.5)];
        mix_voices(vec![track(&a, &half, Some(&alone)), track(&b, &[], None)], 0, &out).unwrap();
        // The gain began before the sound did, but only comes on with it: a two-hundred-and-fortieth a sample.
        assert_eq!(dir.read("out"), [1, -3, 32_767, -32_768, 7]);
        assert_eq!(dir.read("alone"), dir.read("a"));
        mix_voices(vec![track(&a, &[], None)], 4, &out).unwrap();
        assert_eq!(dir.read("out"), [30_000, -30_000, 7]);
        mix_voices(vec![], 0, &out).unwrap();
        assert!(dir.read("out").is_empty());
        assert!(mix_voices(vec![track(&dir.at("none"), &[], None)], 0, &out).is_err());
    }

    #[test]
    fn a_fade_goes_on_from_one_second_to_the_next() {
        let dir = Folder::new("fade");
        let voice = dir.write("voice", &[24_000; SECOND + 1000]);
        let near = SECOND as i64 - 3;
        let gains = [(near, 0.0), (near + 2, 0.5), (near + 2, 2.0)];
        mix_voices(vec![track(&voice, &gains, None)], 0, &dir.at("out")).unwrap();
        let mixed = dir.read("out");
        // Down for two samples, then up again until it is twice as loud.
        assert_eq!(mixed[SECOND - 4..SECOND + 2], [24_000, 23_900, 23_800, 23_900, 24_000, 24_100]);
        assert_eq!((mixed.len(), mixed[SECOND + 999]), (SECOND + 1000, 32_767));
    }

    #[test]
    fn a_waveform_has_the_loudest_of_each_step_either_way() {
        let dir = Folder::new("wave");
        let sound = dir.write("sound", &[i16::MIN, 123, -32_767, 0, -10]);
        let wave = waveform(&sound, 0, 2).unwrap();
        assert_eq!((wave.peaks, wave.samples), (vec![1.0, 32_767.0 / 32_768.0, 10.0 / 32_768.0], 5));
        assert_eq!(waveform(&sound, 8, 4800).unwrap(), Waveform { peaks: vec![10.0 / 32_768.0], samples: 1 });
        assert_eq!(waveform(&sound, 10, 1).unwrap().samples, 0);
    }

    #[test]
    fn a_voice_is_one_channel_at_one_rate() {
        assert_eq!(voice(bytes(&[-7, 2, 4, 9, 32]).as_chunks().0, 24_000, 2), bytes(&[-2, -2, 6, 6]));
        let dir = Folder::new("voice");
        for (rate, channels) in [(44_100, 2), (48_000, 1), (8_000, 1)] {
            let sound: Vec<i16> = (0..(rate * channels * 5 / 2) as i32).map(|i| (i * 37 % 20_011) as i16).collect();
            let raw = dir.write("raw", &sound);
            let wave = voice_wav(&raw, rate, channels, &dir.at("wav")).unwrap();
            let wav = std::fs::read(dir.at("wav")).unwrap();
            assert_eq!((wave.samples, wave.peaks.len(), wav.len()), (120_000, 25, 44 + 240_000));
            assert_eq!(wav[..44], wav_header(240_000));
            // The same as if it had been made whole.
            assert!(wav[44..] == voice(bytes(&sound).as_chunks().0, rate as usize, channels as usize));
            assert_eq!(waveform(&dir.at("wav"), 44, 4800).unwrap(), wave);
        }
        assert_eq!(wav_header(2)[..8], *b"RIFF\x26\0\0\0");
    }
}
