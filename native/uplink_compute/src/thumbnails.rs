//! One decode per preview. Keep just a small, premultiplied master for
//! retries, and apply orientation after reduction to avoid a full-size copy.
use image::{
    DynamicImage, ImageDecoder, ImageEncoder, ImageFormat, ImageReader, Limits,
    codecs::png::{CompressionType, FilterType, PngEncoder},
    imageops::FilterType::Triangle,
    metadata::Orientation,
};
use std::{io::Cursor, panic::catch_unwind};

const SOURCE_LIMIT: usize = 40 << 20;
const OUTPUT_LIMIT: usize = (128 << 10) + 8;
const MAX_DIMENSION: u32 = 16_384;
const MAX_PIXELS: u64 = 64_000_000;
const DECODE_LIMIT: u64 = 64 << 20;
const REGULAR_BUDGET: usize = 18 * 1024;

pub(super) enum Failure {
    // Keep the device codec for HEIC, other system formats and scaled
    // decodes that would require too much memory at full resolution.
    SystemCodec,
    NoPreview,
}

fn oriented_dimensions((w, h): (u32, u32), orientation: Orientation) -> (u32, u32) {
    match orientation {
        Orientation::Rotate90
        | Orientation::Rotate270
        | Orientation::Rotate90FlipH
        | Orientation::Rotate270FlipH => (h, w),
        _ => (w, h),
    }
}

pub(super) fn decode(source: &[u8]) -> Result<(DynamicImage, Orientation), Failure> {
    use Failure::*;
    let format = image::guess_format(source).map_err(|_| SystemCodec)?;
    if !matches!(
        format,
        ImageFormat::Jpeg
            | ImageFormat::Png
            | ImageFormat::Gif
            | ImageFormat::Bmp
            | ImageFormat::WebP
    ) {
        return Err(SystemCodec);
    }
    let mut limits = Limits::default();
    limits.max_image_width = Some(MAX_DIMENSION);
    limits.max_image_height = Some(MAX_DIMENSION);
    limits.max_alloc = Some(DECODE_LIMIT);
    let mut reader = ImageReader::with_format(Cursor::new(source), format);
    reader.limits(limits);
    let mut decoder = reader.into_decoder().map_err(|_| NoPreview)?;
    let (width, height) = decoder.dimensions();
    let pixels = u64::from(width) * u64::from(height);
    if pixels == 0 || pixels > MAX_PIXELS {
        return Err(NoPreview);
    }
    // Check before allocating the raster, allowing for four channels on
    // conversion. Decoder-specific limits alone don't cover this allocation.
    if decoder.total_bytes().max(pixels * 4) > DECODE_LIMIT {
        return Err(SystemCodec);
    }
    let orientation = decoder.orientation().unwrap_or(Orientation::NoTransforms);
    let decoded = DynamicImage::from_decoder(decoder).map_err(|_| NoPreview)?;
    Ok((decoded, orientation))
}

// Filtering straight RGBA would bleed the hidden colour of transparent
// pixels into visible edges. Undo premultiplication only on the tiny PNG.
fn master(source: DynamicImage, orientation: Orientation) -> DynamicImage {
    let image = if source.has_alpha() {
        let mut rgba = source.into_rgba8();
        for p in rgba.pixels_mut() {
            let a = u16::from(p[3]);
            if a < 255 {
                for c in &mut p.0[..3] {
                    *c = ((u16::from(*c) * a + 127) / 255) as u8;
                }
            }
        }
        DynamicImage::ImageRgba8(rgba)
    } else {
        DynamicImage::ImageRgb8(source.into_rgb8())
    };
    let mut small = if image.width().max(image.height()) > 320 {
        image.thumbnail(160, 160)
    } else {
        image.resize(160, 160, Triangle)
    };
    small.apply_orientation(orientation);
    small
}

fn png(mut frame: DynamicImage, out: &mut Vec<u8>) -> image::ImageResult<()> {
    if let Some(rgba) = frame.as_mut_rgba8() {
        for p in rgba.pixels_mut() {
            let a = u16::from(p[3]);
            if a != 0 && a < 255 {
                for c in &mut p.0[..3] {
                    *c = ((u16::from(*c) * 255 + a / 2) / a).min(255) as u8;
                }
            }
        }
    }
    out.clear();
    PngEncoder::new_with_quality(out, CompressionType::Level(2), FilterType::Adaptive).write_image(
        frame.as_bytes(),
        frame.width(),
        frame.height(),
        frame.color().into(),
    )
}

fn thumbnail(source: &[u8], output: &mut [u8]) -> Result<usize, Failure> {
    let (image, orientation) = decode(source)?;
    let (w, h) = oriented_dimensions((image.width(), image.height()), orientation);
    let small = master(image, orientation);
    let (header, payload) = output.split_at_mut(8);
    let mut encoded = Vec::new();
    // Match the list/grid and smaller attachment budget ladders.
    for side in [160, 120, 88, 64, 48, 32] {
        if side < 64 && payload.len() >= REGULAR_BUDGET {
            break;
        }
        let frame = if side == 160 {
            small.clone()
        } else {
            small.resize(side, side, Triangle)
        };
        png(frame, &mut encoded).map_err(|_| Failure::NoPreview)?;
        if encoded.len() <= payload.len() {
            header[..4].copy_from_slice(&w.to_le_bytes());
            header[4..].copy_from_slice(&h.to_le_bytes());
            payload[..encoded.len()].copy_from_slice(&encoded);
            return Ok(encoded.len() + 8);
        }
    }
    Err(Failure::NoPreview)
}

/// Returns bytes written (two little-endian u32 dimensions followed by PNG),
/// 0 for no preview, or -1 to use the device's codec.
///
/// # Safety
/// The caller provides disjoint buffers valid for reading `length` bytes
/// and writing `capacity` bytes respectively. Neither pointer is retained.
#[allow(unsafe_code)]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn uplink_thumbnail_v1(
    input: *const u8,
    length: usize,
    output: *mut u8,
    capacity: usize,
) -> i32 {
    if input.is_null()
        || output.is_null()
        || !(1..=SOURCE_LIMIT).contains(&length)
        || !(9..=OUTPUT_LIMIT).contains(&capacity)
    {
        return 0;
    }
    catch_unwind(|| {
        // SAFETY: caller guarantees the lifetime and disjointness, and
        // both lengths are bounded above by small, 32-bit safe values.
        let source = unsafe { std::slice::from_raw_parts(input, length) };
        let target = unsafe { std::slice::from_raw_parts_mut(output, capacity) };
        match thumbnail(source, target) {
            Ok(size) => size as i32,
            Err(Failure::SystemCodec) => -1,
            Err(Failure::NoPreview) => 0,
        }
    })
    .unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::{
        ExtendedColorType::Rgb8,
        Frame, Rgb, RgbImage, Rgba, RgbaImage,
        codecs::{gif::GifEncoder, jpeg::JpegEncoder},
    };
    fn result(input: &[u8], limit: usize) -> (u32, u32, DynamicImage) {
        let mut output = vec![0; limit + 8];
        let n = thumbnail(input, &mut output)
            .ok()
            .expect("expected a preview");
        assert!(n <= limit + 8);
        let w = u32::from_le_bytes(output[0..4].try_into().unwrap());
        let h = u32::from_le_bytes(output[4..8].try_into().unwrap());
        (
            w,
            h,
            image::load_from_memory_with_format(&output[8..n], ImageFormat::Png).unwrap(),
        )
    }

    #[test]
    fn jpeg_camera_orientation_swaps_metadata_and_preview() {
        let mut bytes = Vec::new();
        let mut encoder = JpegEncoder::new(&mut bytes);
        // Little-endian TIFF with one orientation entry, rotate clockwise.
        encoder
            .set_exif_metadata(vec![
                73, 73, 42, 0, 8, 0, 0, 0, 1, 0, 18, 1, 3, 0, 1, 0, 0, 0, 6, 0, 0, 0, 0, 0, 0, 0,
            ])
            .unwrap();
        let source = RgbImage::from_fn(32, 16, |x, _| {
            if x < 16 {
                Rgb([255, 0, 0])
            } else {
                Rgb([0, 0, 255])
            }
        });
        encoder.write_image(source.as_raw(), 32, 16, Rgb8).unwrap();
        let (w, h, image) = result(&bytes, REGULAR_BUDGET);
        assert_eq!((w, h, image.width(), image.height()), (16, 32, 80, 160));
        let rgb = image.into_rgb8();
        assert!(rgb[(40, 8)][0] > 240 && rgb[(40, 150)][2] > 240);
    }

    // Encoders that tune their tables, as many sites and cameras do, write each
    // colour in a scan of its own. The decoder once read half of such a picture.
    #[test]
    fn a_scan_for_each_colour_reads_as_one_for_all() {
        use jpeg_encoder::{ColorType, Encoder, SamplingFactor};
        let source = RgbImage::from_fn(240, 176, |x, y| {
            Rgb([x as u8, (y + 40) as u8, 255 - (x / 2 + y / 3) as u8])
        });
        for sampling in [
            SamplingFactor::R_4_2_0,
            SamplingFactor::R_4_2_2,
            SamplingFactor::R_4_4_4,
        ] {
            let read = |scans: bool| {
                let mut bytes = Vec::new();
                let mut encoder = Encoder::new(&mut bytes, 90);
                encoder.set_sampling_factor(sampling);
                encoder.set_optimized_huffman_tables(scans);
                encoder
                    .encode(source.as_raw(), 240, 176, ColorType::Rgb)
                    .unwrap();
                result(&bytes, REGULAR_BUDGET).2.into_rgb8()
            };
            assert!(read(true) == read(false), "{sampling:?}");
        }
    }

    #[test]
    fn animated_first_frame_and_transparency() {
        let mut gif = Vec::new();
        {
            let mut encoder = GifEncoder::new(&mut gif);
            for color in [Rgba([255, 0, 0, 255]), Rgba([0, 0, 255, 255])] {
                encoder
                    .encode_frame(Frame::new(RgbaImage::from_pixel(4, 1, color)))
                    .unwrap();
            }
        }
        let (w, h, first) = result(&gif, 4096);
        assert_eq!((w, h, first.width(), first.height()), (4, 1, 160, 40));
        assert_eq!(first.into_rgba8()[(8, 8)], Rgba([255, 0, 0, 255]));

        let hidden = RgbaImage::from_fn(640, 320, |x, _| {
            if x % 2 == 0 {
                Rgba([0, 255, 0, 255])
            } else {
                Rgba([255, 0, 0, 0])
            }
        });
        let mut bytes = Cursor::new(Vec::new());
        hidden.write_to(&mut bytes, ImageFormat::Png).unwrap();
        let rgba = result(bytes.get_ref(), 4096).2.into_rgba8();
        assert_eq!(rgba[(80, 40)], Rgba([0, 255, 0, 128]));
    }

    #[test]
    fn limits_and_invalid_inputs() {
        let too_wide = RgbImage::new(MAX_DIMENSION + 1, 1);
        let mut out = Cursor::new(Vec::new());
        too_wide.write_to(&mut out, ImageFormat::Png).unwrap();
        assert!(matches!(decode(out.get_ref()), Err(Failure::NoPreview)));
        assert!(matches!(
            decode(&out.get_ref()[..18]),
            Err(Failure::NoPreview)
        ));
        assert!(matches!(
            decode(b"\0\0\0\x18ftypheic"),
            Err(Failure::SystemCodec)
        ));
        for format in [ImageFormat::Bmp, ImageFormat::WebP] {
            let mut out = Cursor::new(Vec::new());
            RgbImage::new(24, 8).write_to(&mut out, format).unwrap();
            let (w, h, thumb) = result(out.get_ref(), REGULAR_BUDGET);
            assert_eq!((w, h, thumb.width(), thumb.height()), (24, 8, 160, 53));
            assert!(matches!(
                thumbnail(out.get_ref(), &mut [0; 16]),
                Err(Failure::NoPreview)
            ));
        }
    }
}
