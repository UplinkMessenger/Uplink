//! Block mixer for finalized 48 kHz mono PCM. Dart owns the files. Each
//! worker keeps one input/output block and one sum, regardless of duration
//! or track count. Track order and f64 arithmetic match uplink_voice.
const BLOCK: usize = 48_000;
const MAX_POINTS: usize = 1 << 20;

#[repr(C)]
pub struct Point {
    sample: i64,
    gain: f64,
}

#[repr(C)]
pub struct Envelope {
    next: usize,
    gain: f64,
}

fn add(samples: &[i16], sum: &mut [f64], start: i64, points: &[Point], state: &mut Envelope) {
    // RecordingMix.most over a 10 ms ramp. Do not interpolate from a
    // starting value: repeated additions also determine ties when rounding.
    const STEP: f64 = 2.0 / 480.0;
    let mut i = 0;
    while i < samples.len() {
        while state.next < points.len() && points[state.next].sample <= start + i as i64 {
            state.next += 1;
        }
        let target = if state.next == 0 {
            1.0
        } else {
            points[state.next - 1].gain
        };
        let end = points.get(state.next).map_or(samples.len(), |p| {
            (p.sample - start).min(samples.len() as i64) as usize
        });
        while i < end && state.gain != target {
            state.gain = if state.gain < target {
                (state.gain + STEP).min(target)
            } else {
                (state.gain - STEP).max(target)
            };
            sum[i] += f64::from(i16::from_le(samples[i])) * state.gain;
            i += 1;
        }
        // Most samples are between fader movements. Keep the loop over
        // constant gain independent of the ramp and the point cursor.
        if state.gain != 0.0 {
            for (&x, y) in samples[i..end].iter().zip(&mut sum[i..end]) {
                *y += f64::from(i16::from_le(x)) * state.gain;
            }
        }
        i = end;
    }
}

fn render(sum: &mut [f64], output: &mut [i16]) {
    for (value, sample) in sum.iter_mut().zip(output) {
        // Ties away from zero, saturating cast after all tracks are added.
        *sample = (value.round() as i16).to_le();
        *value = 0.0;
    }
}

/// Add one track to the shared accumulator, advancing its envelope.
///
/// # Safety
/// The caller lends aligned, disjoint buffers for this call only. Input
/// and sum contain count elements, points contains len (possibly zero)
/// elements, and state is a single initialized envelope.
#[allow(unsafe_code)]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn uplink_recording_v1_add(
    input: *const i16,
    sum: *mut f64,
    count: usize,
    start: i64,
    points: *const Point,
    len: usize,
    state: *mut Envelope,
) -> i32 {
    if input.is_null()
        || !input.is_aligned()
        || sum.is_null()
        || !sum.is_aligned()
        || points.is_null()
        || !points.is_aligned()
        || state.is_null()
        || !state.is_aligned()
        || count > BLOCK
        || len > MAX_POINTS
        || start < 0
        || start.checked_add(count as i64).is_none()
    {
        return 0;
    }
    std::panic::catch_unwind(|| {
        // SAFETY: bounds above keep byte sizes within isize even on armv7.
        // The caller retains all four allocations until we return.
        let (samples, sum, points, state) = unsafe {
            (
                std::slice::from_raw_parts(input, count),
                std::slice::from_raw_parts_mut(sum, count),
                std::slice::from_raw_parts(points, len),
                &mut *state,
            )
        };
        if state.next > len {
            return 0;
        }
        add(samples, sum, start, points, state);
        1
    })
    .unwrap_or(0)
}

/// Write the mixed samples, clearing the sum for the next block.
///
/// # Safety
/// Both buffers are writable, disjoint and aligned for count elements.
#[allow(unsafe_code)]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn uplink_recording_v1_render(
    sum: *mut f64,
    output: *mut i16,
    count: usize,
) -> i32 {
    if sum.is_null()
        || !sum.is_aligned()
        || output.is_null()
        || !output.is_aligned()
        || count > BLOCK
    {
        return 0;
    }
    std::panic::catch_unwind(|| {
        // SAFETY: the same caller-owned arrays as add, capped at one block.
        unsafe {
            render(
                std::slice::from_raw_parts_mut(sum, count),
                std::slice::from_raw_parts_mut(output, count),
            );
        }
        1
    })
    .unwrap_or(0)
}

// One second of interleaved audio for conversion, or several whole bins
// for an existing track. Cap borrowed input at the original 960 kB.
const MAX_SAMPLES: usize = 480_000;

fn peaks(input: &[i16], step: usize, output: &mut [u16]) -> Option<usize> {
    if step == 0 || step > MAX_SAMPLES {
        return None;
    }
    let count = input.len().div_ceil(step);
    for (bin, peak) in input.chunks(step).zip(output.get_mut(..count)?) {
        *peak = bin
            .iter()
            .map(|&x| i16::from_le(x).unsigned_abs())
            .max()
            .unwrap_or(0);
    }
    Some(count)
}

/// # Safety
/// Dart lends aligned, disjoint arrays of count signed PCM samples and
/// capacity unsigned peaks, valid until this synchronous call returns.
#[allow(unsafe_code)]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn uplink_recording_v1_peaks(
    input: *const i16,
    count: usize,
    step: usize,
    output: *mut u16,
    capacity: usize,
) -> i32 {
    if input.is_null()
        || !input.is_aligned()
        || output.is_null()
        || !output.is_aligned()
        || count > MAX_SAMPLES
        || capacity > MAX_SAMPLES
    {
        return -1;
    }
    std::panic::catch_unwind(|| {
        // SAFETY: capped lengths fit isize including on 32-bit Android.
        let input = unsafe { std::slice::from_raw_parts(input, count) };
        let output = unsafe { std::slice::from_raw_parts_mut(output, capacity) };
        peaks(input, step, output)
    })
    .ok()
    .flatten()
    .map_or(-1, |n| n as i32)
}

// Every non-final input block covers exactly one second. Resampling from
// frame zero again on each block therefore keeps the global sample phase.
fn mono(input: &[i16], rate: usize, channels: usize, output: &mut [i16]) -> Option<usize> {
    if rate == 0
        || channels == 0
        || rate.checked_mul(channels)? > MAX_SAMPLES
        || input.len() > rate * channels
    {
        return None;
    }
    let frames = input.len() / channels;
    let count = (frames as u64 * BLOCK as u64 / rate as u64) as usize;
    for (i, sample) in output.get_mut(..count)?.iter_mut().enumerate() {
        let frame = (i as u64 * rate as u64 / BLOCK as u64) as usize;
        let start = frame * channels;
        let total = input[start..start + channels]
            .iter()
            .map(|&x| i64::from(i16::from_le(x)))
            .sum::<i64>();
        *sample = ((total / channels as i64) as i16).to_le();
    }
    Some(count)
}

/// # Safety
/// Dart lends aligned, disjoint arrays of count interleaved samples and
/// capacity output samples. Both remain valid until this call returns.
#[allow(unsafe_code)]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn uplink_recording_v1_mono(
    input: *const i16,
    count: usize,
    rate: usize,
    channels: usize,
    output: *mut i16,
    capacity: usize,
) -> i32 {
    if input.is_null()
        || !input.is_aligned()
        || output.is_null()
        || !output.is_aligned()
        || count > MAX_SAMPLES
        || capacity > BLOCK
    {
        return -1;
    }
    std::panic::catch_unwind(|| {
        // SAFETY: capped lengths fit isize including on 32-bit Android.
        let input = unsafe { std::slice::from_raw_parts(input, count) };
        let output = unsafe { std::slice::from_raw_parts_mut(output, capacity) };
        mono(input, rate, channels, output)
    })
    .ok()
    .flatten()
    .map_or(-1, |n| n as i32)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn magnitude_handles_negative_full_scale_and_final_partial_bin() {
        let pcm = [i16::MIN, 123, -32767, 0, -10].map(i16::to_le);
        let mut out = [0; 3];
        assert_eq!(peaks(&pcm, 2, &mut out), Some(3));
        assert_eq!(out, [32768, 32767, 10]);
        assert_eq!(peaks(&pcm, 0, &mut out), None);
        assert_eq!(peaks(&pcm, 1, &mut out), None);
        assert_eq!(peaks(&[], 4800, &mut out), Some(0));
    }

    #[test]
    fn stereo_truncates_toward_zero_and_ignores_partial_frames() {
        let pcm = [-7_i16, 2, 4, 9, 32].map(i16::to_le);
        let mut out = [0; 4];
        assert_eq!(mono(&pcm, 24000, 2, &mut out), Some(4));
        assert_eq!(out.map(i16::from_le), [-2, -2, 6, 6]);
        assert_eq!(mono(&pcm, 0, 2, &mut out), None);
        assert_eq!(mono(&pcm, 44100, 0, &mut out), None);
        assert_eq!(mono(&pcm, 24000, 2, &mut out[..3]), None);
        assert_eq!(mono(&pcm, usize::MAX, 2, &mut out), None);
    }

    #[test]
    fn interrupted_ramp_continues_across_blocks_and_simultaneous_points() {
        let points = [
            Point {
                sample: 1,
                gain: 0.0,
            },
            Point {
                sample: 3,
                gain: 0.5,
            },
            Point {
                sample: 3,
                gain: 2.0,
            },
        ];
        let mut state = Envelope { next: 0, gain: 1.0 };
        let samples = [240_i16.to_le(); 5];
        let mut sum = [0.0; 5];
        add(&samples[..2], &mut sum[..2], 0, &points, &mut state);
        add(&samples[2..], &mut sum[2..], 2, &points, &mut state);
        let mut out = [0; 5];
        render(&mut sum, &mut out);
        assert_eq!(out.map(i16::from_le), [240, 239, 238, 239, 240]);
        assert_eq!(state.next, 3);
        assert_eq!(sum, [0.0; 5]);
    }

    #[test]
    fn round_once_and_clip_at_both_limits() {
        let mut sum = [0.5, -1.5, 70_000.0, -70_000.0];
        let mut out = [0; 4];
        render(&mut sum, &mut out);
        assert_eq!(out.map(i16::from_le), [1, -2, 32767, -32768]);
    }
}
