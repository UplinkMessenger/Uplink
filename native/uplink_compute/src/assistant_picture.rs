//! Prepare image attachments without moving the provider or tool lifecycle.
use image::{
    DynamicImage, GenericImageView, ImageEncoder, ImageFormat, Rgba, RgbaImage,
    codecs::{jpeg::JpegEncoder, png::PngEncoder},
};
use std::panic::catch_unwind;

const MAX_INPUT: usize = 40 << 20;
const MAX_OUTPUT: usize = 1100 * 1024;
const KEEP_ORIGINAL: i32 = -1;

// Match the app's average interpolation. Boundaries are floored, unlike
// image::thumbnail which rounds source windows toward the opposite edge.
fn reduced(image: &DynamicImage, w: u32, h: u32) -> DynamicImage {
    let alpha = image.has_alpha();
    let dx = image.width() as f64 / w as f64;
    let dy = image.height() as f64 / h as f64;
    let pixels = RgbaImage::from_fn(w, h, |x, y| {
        let left = (x as f64 * dx) as u32;
        let right = ((x + 1) as f64 * dx) as u32;
        let top = (y as f64 * dy) as u32;
        let bottom = ((y + 1) as f64 * dy) as u32;
        let mut sum = [0u32; 4];
        for row in top..bottom {
            for col in left..right {
                let pixel = image.get_pixel(col, row);
                for (value, c) in sum.iter_mut().zip(pixel.0) {
                    *value += u32::from(c);
                }
            }
        }
        let inv = 1.0 / f64::from((right - left) * (bottom - top));
        Rgba(sum.map(|value| (f64::from(value) * inv) as u8))
    });
    if alpha {
        DynamicImage::ImageRgba8(pixels)
    } else {
        DynamicImage::ImageRgb8(DynamicImage::ImageRgba8(pixels).into_rgb8())
    }
}

fn jpeg_source(image: DynamicImage) -> image::RgbImage {
    if !image.has_alpha() {
        return image.into_rgb8();
    }
    // Composite on the same white page as the Dart path.
    let rgba = image.into_rgba8();
    image::RgbImage::from_fn(rgba.width(), rgba.height(), |x, y| {
        let [r, g, b, a] = rgba.get_pixel(x, y).0;
        image::Rgb([r, g, b].map(|c| (255 - (255 - u16::from(c)) * u16::from(a) / 255) as u8))
    })
}

fn prepare(source: &[u8], out: &mut [u8]) -> Option<i32> {
    let capacity = out.len();
    let format = image::guess_format(source).ok()?;
    let (mut pic, orientation) = crate::thumbnails::decode(source).ok()?;
    let (w, h) = pic.dimensions();
    let mut scale = (2576.0 / f64::from(w.max(h))).min(1.0);
    let patches = |edge, scale: f64| (f64::from(edge) * scale / 28.0).ceil() as u32;
    while patches(w, scale) * patches(h, scale) > 4784 {
        scale *= 0.97;
    }
    if scale == 1.0
        && source.len() <= out.len()
        && matches!(
            format,
            ImageFormat::Png | ImageFormat::Jpeg | ImageFormat::Gif | ImageFormat::WebP
        )
    {
        return Some(KEEP_ORIGINAL);
    }
    if scale < 1.0 {
        let side = |n| ((f64::from(n) * scale).round() as u32).max(1);
        pic = reduced(&pic, side(w), side(h));
    }
    pic.apply_orientation(orientation);
    if matches!(format, ImageFormat::Png | ImageFormat::Gif) || pic.has_alpha() {
        let mut sink = &mut out[..];
        let ok = PngEncoder::new(&mut sink)
            .write_image(
                pic.as_bytes(),
                pic.width(),
                pic.height(),
                pic.color().into(),
            )
            .is_ok();
        let used = capacity - sink.len();
        if ok && out[..used].ends_with(b"IEND\xaeB\x60\x82") {
            return Some(used as i32);
        }
    }
    let mut rgb = jpeg_source(pic);
    loop {
        for q in [85, 70, 55] {
            let mut sink = &mut out[..];
            if JpegEncoder::new_with_quality(&mut sink, q)
                .encode_image(&rgb)
                .is_ok()
            {
                return Some((capacity - sink.len()) as i32);
            }
        }
        // A very noisy photo may still exceed the budget at quality 55.
        // Reduce again instead of publishing a partial or oversized file.
        if rgb.width().max(rgb.height()) <= 32 {
            return None;
        }
        rgb = image::imageops::thumbnail(
            &rgb,
            (rgb.width() * 3 / 4).max(1),
            (rgb.height() * 3 / 4).max(1),
        );
    }
}

/// Return -1 to keep the original, 0 for the compatible decoder, otherwise
/// the number of output bytes (PNG or JPEG).
///
/// # Safety
/// The caller supplies initialized disjoint buffers of the stated lengths.
/// Neither pointer is retained.
#[allow(unsafe_code)]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn uplink_assistant_picture_v1(
    input: *const u8,
    length: usize,
    output: *mut u8,
    capacity: usize,
) -> i32 {
    if input.is_null()
        || output.is_null()
        || !(1..=MAX_INPUT).contains(&length)
        || capacity != MAX_OUTPUT
    {
        return 0;
    }
    catch_unwind(|| {
        // SAFETY: length and capacity checked, ownership as above.
        prepare(
            unsafe { std::slice::from_raw_parts(input, length) },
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
    use image::{Rgb, RgbImage};

    #[test]
    fn png_clip_and_white_composite() {
        let src = RgbaImage::from_fn(4, 2, |x, _| Rgba([x as u8 * 30, 20, 10, 0]));
        let resized = reduced(&DynamicImage::ImageRgba8(src), 2, 1);
        assert_eq!(resized.get_pixel(1, 0), Rgba([75, 20, 10, 0]));
        assert_eq!(jpeg_source(resized)[(0, 0)], Rgb([255, 255, 255]));
    }

    #[test]
    fn retain_a_fitting_original_and_reduce_noise_until_it_fits() {
        let mut random = 18u32;
        let src = RgbImage::from_fn(384, 256, |_, _| {
            random = random.wrapping_mul(1664525).wrapping_add(1013904223);
            Rgb([
                (random >> 24) as u8,
                (random >> 16) as u8,
                (random >> 8) as u8,
            ])
        });
        let mut encoded = std::io::Cursor::new(Vec::new());
        src.write_to(&mut encoded, ImageFormat::Png).unwrap();
        let input = encoded.get_ref();
        let mut out = vec![0; MAX_OUTPUT];
        assert_eq!(prepare(input, &mut out), Some(KEEP_ORIGINAL));
        let budget = 8192;
        let len = prepare(input, &mut out[..budget]).unwrap() as usize;
        assert!(len <= budget);
        let jpeg = image::load_from_memory_with_format(&out[..len], ImageFormat::Jpeg).unwrap();
        assert!(jpeg.width() < 384);
        assert!(prepare(&input[..24], &mut out).is_none());
    }
}
