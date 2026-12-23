//! Sticker cutouts run on the existing worker after Flutter's bounded decode.
//! Alpha and ambiguous artwork keep the original Flutter encoder.
use image::{
    ExtendedColorType, ImageEncoder,
    codecs::png::{CompressionType, FilterType, PngEncoder},
};
use std::panic::catch_unwind;

type Pixel = [u8; 4];

fn neutral([r, g, b, _]: Pixel) -> u8 {
    let low = r.min(g).min(b);
    if r.max(g).max(b) - low <= 10 { low } else { 0 }
}

// Reject stripes by checking opposite corners along two adjacent margins.
fn checkerboard(pixels: &[Pixel], w: usize, h: usize) -> bool {
    let light = |x: usize, y: usize| pixels[y * w + x][1];
    for step in 2..=w.min(h) / 8 {
        let mut matches = 0;
        for n in 0..64 {
            let inset = n * step / 64;
            let (x, y) = if n % 2 == 0 {
                ((w - step) * n / 64, inset)
            } else {
                (inset, (h - step) * n / 64)
            };
            let a = light(x, y);
            let b = light(x + step, y);
            if a.abs_diff(b) >= 9
                && a.abs_diff(light(x + step, y + step)) <= 5
                && b.abs_diff(light(x, y + step)) <= 5
            {
                matches += 1;
                if matches >= 32 {
                    return true;
                }
            }
        }
    }
    false
}

// Mark only the four-connected exterior. White lettering and highlights
// enclosed by the subject remain untouched.
fn exterior(pixels: &[Pixel], w: usize, floor: u8) -> Option<Vec<u8>> {
    let count = pixels.len();
    let mut distance = vec![0; count];
    let mut queue = Vec::with_capacity(count);
    distance[0] = 255;
    queue.push(0u32);
    let mut head = 0;
    while head < queue.len() {
        let i = queue[head] as usize;
        head += 1;
        let mut visit = |at: usize| {
            if distance[at] == 0 && neutral(pixels[at]) >= floor {
                distance[at] = 255;
                queue.push(at as u32);
            }
        };
        if !i.is_multiple_of(w) {
            visit(i - 1);
        }
        if i % w != w - 1 {
            visit(i + 1);
        }
        if i >= w {
            visit(i - w);
        }
        if i + w < count {
            visit(i + w);
        }
    }
    (queue.len() < count).then_some(distance)
}

// Three chamfer units per pixel, four per diagonal. Skip the outermost
// margin in both directions, as it must stay transparent.
fn outline(distance: &mut [u8], w: usize, h: usize) {
    for forward in [true, false] {
        for y in 1..h - 1 {
            for x in 1..w - 1 {
                let mut i = y * w + x;
                if !forward {
                    i = distance.len() - 1 - i;
                }
                if distance[i] == 0 {
                    continue;
                }
                let (next, row) = if forward {
                    (i - 1, i - w)
                } else {
                    (i + 1, i + w)
                };
                let straight = distance[next].min(distance[row]).saturating_add(3);
                let diagonal = distance[row - 1].min(distance[row + 1]).saturating_add(4);
                distance[i] = distance[i].min(straight).min(diagonal);
            }
        }
    }
}

fn cutout(pixels: &mut [Pixel], w: usize, h: usize) -> bool {
    if w.min(h) < 32 || pixels.iter().any(|p| p[3] != 255) {
        return false;
    }
    let mut darkest = 255;
    for row in pixels.chunks_exact(w) {
        darkest = darkest.min(neutral(row[0])).min(neutral(row[w - 1]));
    }
    for x in 0..w {
        darkest = darkest
            .min(neutral(pixels[x]))
            .min(neutral(pixels[pixels.len() - 1 - x]));
    }
    let floor = match darkest {
        249.. => 243,
        170.. if checkerboard(pixels, w, h) => darkest - 20,
        _ => return false,
    };
    let Some(mut distance) = exterior(pixels, w, floor) else {
        return false;
    };
    outline(&mut distance, w, h);
    let radius = w.min(h) as f64 / 56.0;
    let rim: [Pixel; 256] = std::array::from_fn(|d| {
        let alpha = ((radius + 0.5 - d as f64 / 3.0).clamp(0.0, 1.0) * 255.0).round() as u8;
        if alpha == 0 {
            [0; 4]
        } else {
            [255, 255, 255, alpha]
        }
    });
    for (pixel, d) in pixels.iter_mut().zip(distance) {
        if d != 0 {
            *pixel = rim[d as usize];
        }
    }
    true
}

fn sticker(rgba: &mut [u8], w: u32, h: u32, output: &mut [u8]) -> i32 {
    if !cutout(rgba.as_chunks_mut::<4>().0, w as usize, h as usize) {
        return 0;
    }
    let capacity = output.len();
    let mut sink = &mut output[..];
    let ok = PngEncoder::new_with_quality(&mut sink, CompressionType::Level(3), FilterType::Paeth)
        .write_image(rgba, w, h, ExtendedColorType::Rgba8)
        .is_ok();
    let used = capacity - sink.len();
    if ok && output[..used].ends_with(b"IEND\xaeB\x60\x82") {
        used as i32
    } else {
        -1
    }
}

/// Returns the PNG byte count, 0 for unchanged artwork, or -1 on failure.
///
/// # Safety
/// Caller supplies two initialized disjoint writable buffers of the stated
/// lengths. The input is a scratch copy. No pointers are retained.
#[allow(unsafe_code)]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn uplink_sticker_v1(
    rgba: *mut u8,
    length: usize,
    w: u32,
    h: u32,
    output: *mut u8,
    capacity: usize,
) -> i32 {
    if rgba.is_null()
        || output.is_null()
        || !(1..=512).contains(&w)
        || !(1..=512).contains(&h)
        || length != (w * h * 4) as usize
        || capacity != length + 65536
    {
        return -1;
    }
    catch_unwind(|| {
        // SAFETY: bounds checked above. Caller owns both buffers.
        sticker(
            unsafe { std::slice::from_raw_parts_mut(rgba, length) },
            w,
            h,
            unsafe { std::slice::from_raw_parts_mut(output, capacity) },
        )
    })
    .unwrap_or(-1)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn alpha_or_uniform_background_is_untouched() {
        let mut pixels = vec![[255; 4]; 64 * 32];
        assert!(!cutout(&mut pixels, 64, 32));
        pixels[100][3] = 254;
        assert!(!cutout(&mut pixels, 64, 32));
        assert_eq!(pixels[100][3], 254);
    }

    #[test]
    fn a_short_sink_never_returns_a_truncated_png() {
        let mut rgba = vec![255; 64 * 32 * 4];
        rgba[64 * 16 * 4 + 32 * 4] = 0;
        assert_eq!(sticker(&mut rgba, 64, 32, &mut [0; 32]), -1);
    }
}
