//! The platform supplies the same oriented, premultiplied crop for every
//! size. Encode each variant within the base64 limits in me/pictures.dart.
use image::{
    ImageBuffer, Rgb, RgbImage, Rgba,
    imageops::{FilterType::Triangle, resize},
};
use jpeg_encoder::{ColorType, Encoder, SamplingFactor};
use std::panic::catch_unwind;

const SIDE: std::ops::RangeInclusive<u32> = 256..=640;
const SHARP: usize = 40_000 / 4 * 3;
const SMALL: usize = 14_000 / 4 * 3;
const FULL: usize = 280_000 / 4 * 3;
const CAPACITY: usize = 12 + SHARP + SMALL + FULL;

type Crop<'a> = ImageBuffer<Rgba<u8>, &'a [u8]>;

// Match the Dart JPEG encoder's white background applied to rawRgba.
fn composite(pixel: &Rgba<u8>) -> Rgb<u8> {
    let alpha = u16::from(pixel[3]);
    let blend = |c| ((u16::from(c) * alpha + 127) / 255 + (255 - alpha)) as u8;
    Rgb([blend(pixel[0]), blend(pixel[1]), blend(pixel[2])])
}

fn encode(crop: &Crop, sizes: &[u32], qualities: &[u8], limit: usize) -> Vec<u8> {
    let mut jpeg = Vec::new();
    for &side in sizes {
        if side > crop.width() {
            continue;
        }
        let rgb = if side == crop.width() {
            RgbImage::from_fn(side, side, |x, y| composite(crop.get_pixel(x, y)))
        } else {
            let smaller = resize(crop, side, side, Triangle);
            RgbImage::from_fn(side, side, |x, y| composite(smaller.get_pixel(x, y)))
        };
        for &quality in qualities {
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
    let crop = Crop::from_raw(side, side, bytes)?;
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

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn premultiplied_crop_on_white() {
        assert_eq!(composite(&Rgba([128, 0, 0, 128])), Rgb([191, 127, 127]));
        assert_eq!(composite(&Rgba([0; 4])), Rgb([255; 3]));
    }

    #[test]
    fn no_upscale_and_retry_at_smaller_sizes() {
        let data = vec![255; 256 * 256 * 4];
        let crop = Crop::from_raw(256, 256, &data).unwrap();
        assert!(encode(&crop, &[384], &[90], FULL).is_empty());
        let bound = encode(&crop, &[128], &[84], SHARP).len();
        let bytes = encode(&crop, &[256, 128], &[84], bound);
        assert_eq!(image::load_from_memory(&bytes).unwrap().width(), 128);
        assert!(encode(&crop, &[128], &[84], 1).is_empty());
    }
}
