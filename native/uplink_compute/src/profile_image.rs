//! The platform supplies the same oriented crop, its colours not multiplied by
//! its alpha, for every size. Encode each variant within the base64 limits in me/pictures.dart.
use image::{
    ImageBuffer, Rgb, RgbImage, Rgba,
    imageops::{FilterType::Triangle, resize},
};
use jpeg_encoder::{ColorType, Encoder, EncodingError, SamplingFactor};
use std::panic::catch_unwind;

const SIDE: std::ops::RangeInclusive<u32> = 256..=640;
const SHARP: usize = 40_000 / 4 * 3;
const SMALL: usize = 14_000 / 4 * 3;
const FULL: usize = 280_000 / 4 * 3;
const CAPACITY: usize = 12 + SHARP + SMALL + FULL;

type Crop<'a> = ImageBuffer<Rgba<u8>, &'a [u8]>;

// Match the Dart JPEG encoder's white background applied to rawStraightRgba.
fn composite(pixel: &Rgba<u8>) -> Rgb<u8> {
    let alpha = u16::from(pixel[3]);
    let blend = |c| ((u16::from(c) * alpha + 127) / 255 + (255 - alpha)) as u8;
    Rgb([blend(pixel[0]), blend(pixel[1]), blend(pixel[2])])
}

// These JPEGs come out 1 to 3% larger than the Dart encoder's. A little under
// each quality asked for is tried too, so that never costs a whole step of
// quality or size. (Not the encoder's optimized tables: those write a scan for
// each colour, which the decoder in apps already out there misreads.)
fn steps(qualities: &[u8]) -> impl Iterator<Item = u8> {
    qualities.iter().enumerate().flat_map(move |(i, &quality)| {
        let next = qualities.get(i + 1).copied().unwrap_or(0);
        let under = quality.checked_sub(3).filter(|&under| under > next);
        [Some(quality), under].into_iter().flatten()
    })
}

fn encode(crop: &RgbImage, sizes: &[u32], qualities: &[u8], limit: usize) -> Vec<u8> {
    let mut jpeg = Vec::new();
    for &side in sizes {
        if side > crop.width() {
            continue;
        }
        let smaller;
        let rgb = if side == crop.width() {
            crop
        } else {
            smaller = resize(crop, side, side, Triangle);
            &smaller
        };
        for quality in steps(qualities) {
            jpeg.clear();
            let mut encoder = Encoder::new(&mut jpeg, quality);
            encoder.set_sampling_factor(SamplingFactor::R_4_2_0);
            if encoder
                .encode(rgb.as_raw(), side as u16, side as u16, ColorType::Rgb)
                .is_ok()
                && jpeg.len() <= limit
            {
                return jpeg;
            }
        }
    }
    Vec::new()
}

fn variants(bytes: &[u8], side: u32, output: &mut [u8]) -> Option<i32> {
    // On white before it is made smaller: the colour of clear pixels is no part
    // of the picture and must not run into its edges.
    let crop = Crop::from_raw(side, side, bytes)?;
    let crop = RgbImage::from_fn(side, side, |x, y| composite(crop.get_pixel(x, y)));
    let sharp = encode(&crop, &[256, 224, 192, 160, 128], &[84, 74, 64], SHARP);
    if sharp.is_empty() {
        return None;
    }
    let small = encode(&crop, &[128, 112, 96, 80, 64], &[72, 60], SMALL);
    let full = encode(&crop, &[640, 512, 384], &[90, 82], FULL);
    // Three little-endian byte lengths, then the JPEGs in the same order.
    let mut at = 12;
    for (i, jpeg) in [sharp, small, full].iter().enumerate() {
        output[i * 4..i * 4 + 4].copy_from_slice(&(jpeg.len() as u32).to_le_bytes());
        output[at..at + jpeg.len()].copy_from_slice(jpeg);
        at += jpeg.len();
    }
    Some(at as i32)
}

/// # Safety
/// The caller supplies initialized, disjoint buffers of the stated lengths.
/// Neither pointer is retained.
#[allow(unsafe_code)]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn uplink_profile_image_v1(
    input: *const u8,
    length: usize,
    side: u32,
    output: *mut u8,
    capacity: usize,
) -> i32 {
    if input.is_null()
        || output.is_null()
        || !SIDE.contains(&side)
        || length != (side * side * 4) as usize
        || capacity != CAPACITY
    {
        return 0;
    }
    catch_unwind(|| {
        // SAFETY: bounds checked above. Caller owns both buffers.
        variants(
            unsafe { std::slice::from_raw_parts(input, length) },
            side,
            unsafe { std::slice::from_raw_parts_mut(output, capacity) },
        )
    })
    .ok()
    .flatten()
    .unwrap_or(0)
}

// Profile banners and circle stand-ins use 4:2:0 within a packet budget.
// Full cuts use 4:4:4 at the requested quality, irrespective of its value.
fn picture_jpeg(
    rgba: &mut [u8],
    width: u16,
    height: u16,
    qualities: &[u8],
    bounded: bool,
    output: &mut [u8],
) -> i32 {
    // Work in the caller's scratch copy. Keep RGB interleaved with alpha so
    // even a full 3840x1280 cut needs no second full-size RGB allocation.
    for pixel in rgba.as_chunks_mut::<4>().0 {
        if pixel[3] != 255 {
            let rgb = composite(&Rgba(*pixel));
            pixel[..3].copy_from_slice(&rgb.0);
        }
    }
    for quality in steps(qualities) {
        let mut sink = &mut output[..];
        let mut encoder = Encoder::new(&mut sink, quality);
        encoder.set_sampling_factor(if bounded {
            SamplingFactor::R_4_2_0
        } else {
            SamplingFactor::R_4_4_4
        });
        match encoder.encode(rgba, width, height, ColorType::Rgba) {
            Ok(()) => {
                let remaining = sink.len();
                return (output.len() - remaining) as i32;
            }
            // Stop an oversized attempt as soon as the slice is full.
            Err(EncodingError::IoError(err))
                if bounded && err.kind() == std::io::ErrorKind::WriteZero =>
            {
                continue;
            }
            Err(_) => return -1,
        }
    }
    0
}

/// Returns JPEG length, zero if no quality fits, or -1 to use the Dart codec.
///
/// # Safety
/// The caller owns three disjoint initialized buffers of the given lengths.
/// The RGBA scratch copy and output are writable. No pointers are retained.
#[allow(unsafe_code)]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn uplink_picture_jpeg_v1(
    rgba: *mut u8,
    length: usize,
    width: u32,
    height: u32,
    qualities: *const u8,
    count: usize,
    bounded: u8,
    output: *mut u8,
    capacity: usize,
) -> i32 {
    if rgba.is_null()
        || qualities.is_null()
        || output.is_null()
        || !(1..=3840).contains(&width)
        || !(1..=2048).contains(&height)
        || width * height > 5_000_000
        || length != (width * height * 4) as usize
        || !(1..=16).contains(&count)
        || bounded > 1
        || !(1..=length + 65536).contains(&capacity)
    {
        return -1;
    }
    catch_unwind(|| {
        // SAFETY: buffers are disjoint and their lengths are bounded above.
        let qualities = unsafe { std::slice::from_raw_parts(qualities, count) };
        if qualities.iter().any(|q| !(1..=100).contains(q)) {
            return -1;
        }
        picture_jpeg(
            unsafe { std::slice::from_raw_parts_mut(rgba, length) },
            width as u16,
            height as u16,
            qualities,
            bounded == 1,
            unsafe { std::slice::from_raw_parts_mut(output, capacity) },
        )
    })
    .unwrap_or(-1)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn a_crop_goes_on_white_once() {
        assert_eq!(composite(&Rgba([255, 0, 0, 128])), Rgb([255, 127, 127]));
        assert_eq!(composite(&Rgba([0; 4])), Rgb([255; 3]));
    }

    #[test]
    fn band_retries_lower_quality_but_full_cut_never_returns_partial_bytes() {
        let mut rgba = vec![255u8; 128 * 64 * 4];
        for (i, p) in rgba.chunks_exact_mut(4).enumerate() {
            p[0] = (i * 71) as u8;
            p[1] = (i * 39) as u8;
        }
        let mut output = vec![0; rgba.len()];
        let low = picture_jpeg(&mut rgba, 128, 64, &[45], true, &mut output);
        assert!(low > 0);
        let expected = output[..low as usize].to_vec();
        let limited = &mut output[..low as usize];
        assert_eq!(picture_jpeg(&mut rgba, 128, 64, &[96], true, limited), 0);
        assert_eq!(
            picture_jpeg(&mut rgba, 128, 64, &[96, 45], true, limited),
            low
        );
        assert_eq!(limited, expected);
        assert_eq!(picture_jpeg(&mut rgba, 128, 64, &[96], false, limited), -1);
    }

    #[test]
    fn a_little_under_each_quality_is_tried_before_the_next() {
        assert_eq!(
            steps(&[84, 74, 72, 2]).collect::<Vec<_>>(),
            [84, 81, 74, 72, 69, 2]
        );
        let mut rgba: Vec<u8> = (0..160u32 * 64)
            .flat_map(|i| [(i * 71) as u8, (i * 39 / 7) as u8, (i / 5) as u8, 255])
            .collect();
        let mut output = vec![0; rgba.len()];
        let mut at = |quality: u8, room: usize| {
            picture_jpeg(&mut rgba, 160, 64, &[quality, 64], true, &mut output[..room]) as usize
        };
        let (asked, under) = (at(84, 1 << 15), at(81, 1 << 15));
        // As much too large as this encoder's files are: not down to 64.
        assert!(under < asked * 97 / 100);
        assert_eq!(at(84, asked * 97 / 100), under);
    }

    #[test]
    fn no_upscale_and_retry_at_smaller_sizes() {
        let crop = RgbImage::from_pixel(256, 256, Rgb([255; 3]));
        assert!(encode(&crop, &[384], &[90], FULL).is_empty());
        let bound = encode(&crop, &[128], &[84], SHARP).len();
        let bytes = encode(&crop, &[256, 128], &[84], bound);
        assert_eq!(image::load_from_memory(&bytes).unwrap().width(), 128);
        assert!(encode(&crop, &[128], &[84], 1).is_empty());
    }
}
