//! The small picture a file is shown by in a list, on a tile and in a chat.
use super::{Unopened, open, within};
use crate::calls::Refusal;
use crate::{calls, wire};
use image::codecs::png::{CompressionType, FilterType, PngEncoder};
use image::imageops::FilterType::Triangle;
use image::metadata::Orientation;
use image::{DynamicImage, GenericImageView, ImageEncoder};

/// The largest file one is made of, and the most its picture may come to while it is open. The device's codec brings a
/// larger one down as it reads it.
const FILE: u64 = 40 << 20;
const PIXELS: u64 = 64_000_000;
const OPENED: u64 = 64 << 20;
/// What a file in a list has room for. Under this, as in a message with several, it may be smaller still.
const ROOM: usize = 18 << 10;

wire! {
    /// What came of making a small picture.
    pub struct Thumbnail {
        /// Only this device's own codec may open it (HEIC, or too large to open whole).
        pub codec: bool,
        pub made: Option<SmallPicture>,
    }
    /// A small picture, and the size of the one it is of.
    pub struct SmallPicture {
        pub width: u32,
        pub height: u32,
        pub png: Vec<u8>,
    }
}

calls! {
    aside {
        /// A PNG of `picture`, no more than 160 pixels either way and `most` bytes.
        pub fn thumbnail(picture: &[u8], most: u32) -> Thumbnail {
            let made = if picture.len() as u64 > FILE { Err(Unopened::No) } else { small(picture, most as usize) };
            Thumbnail { codec: made == Err(Unopened::Codec), made: made.ok() }
        }

        /// The same of the picture in the file at `path`.
        pub fn file_thumbnail(path: &str, most: u32) -> Result<Thumbnail, Refusal> {
            if std::fs::metadata(path)?.len() > FILE {
                return Ok(Thumbnail { codec: false, made: None });
            }
            Ok(thumbnail(&std::fs::read(path)?, most))
        }
    }
}

fn small(picture: &[u8], most: usize) -> Result<SmallPicture, Unopened> {
    use Orientation::*;
    let (opened, _, orientation) = open(picture, PIXELS, OPENED)?;
    let (width, height) = match (opened.dimensions(), orientation) {
        ((w, h), Rotate90 | Rotate270 | Rotate90FlipH | Rotate270FlipH) => (h, w),
        (size, _) => size,
    };
    let master = master(opened, orientation);
    let sides: &[u32] = if most < ROOM { &[160, 120, 88, 64, 48, 32] } else { &[160, 120, 88, 64] };
    let png = sides.iter().find_map(|&side| {
        let smaller = (side < 160).then(|| master.resize(side, side, Triangle));
        png(smaller.unwrap_or_else(|| master.clone()), most)
    });
    Ok(SmallPicture { width, height, png: png.ok_or(Unopened::No)? })
}

/// The picture 160 pixels along its longest side, turned as it is to be: what every smaller one is made of. Its
/// colours are multiplied by their alpha, or what is hidden under clear pixels would run into the edges.
fn master(opened: DynamicImage, orientation: Orientation) -> DynamicImage {
    let mut opened = if opened.color().has_alpha() {
        let mut rgba = opened.into_rgba8();
        for p in rgba.pixels_mut() {
            let a = u16::from(p[3]);
            for c in &mut p.0[..3] {
                *c = ((u16::from(*c) * a + 127) / 255) as u8;
            }
        }
        DynamicImage::from(rgba)
    } else {
        opened.into_rgb8().into()
    };
    opened = if opened.width().max(opened.height()) > 320 { opened.thumbnail(160, 160) } else { opened.resize(160, 160, Triangle) };
    opened.apply_orientation(orientation);
    opened
}

fn png(mut picture: DynamicImage, most: usize) -> Option<Vec<u8>> {
    if let Some(rgba) = picture.as_mut_rgba8() {
        for p in rgba.pixels_mut() {
            let a = u16::from(p[3]).max(1);
            for c in &mut p.0[..3] {
                *c = ((u16::from(*c) * 255 + a / 2) / a).min(255) as u8;
            }
        }
    }
    within(most, |to| {
        PngEncoder::new_with_quality(to, CompressionType::Level(2), FilterType::Adaptive).write_image(
            picture.as_bytes(),
            picture.width(),
            picture.height(),
            picture.color().into(),
        )
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::codecs::{gif::GifEncoder, jpeg::JpegEncoder};
    use image::{Frame, ImageFormat, Rgb, RgbImage, Rgba, RgbaImage};
    use jpeg_encoder::SamplingFactor;
    use std::io::Cursor;

    fn made(picture: &[u8], most: usize) -> ((u32, u32), DynamicImage) {
        let small = small(picture, most).unwrap();
        assert!(small.png.len() <= most);
        ((small.width, small.height), image::load_from_memory_with_format(&small.png, ImageFormat::Png).unwrap())
    }

    fn written(picture: impl Into<DynamicImage>, format: ImageFormat) -> Vec<u8> {
        let mut to = Cursor::new(Vec::new());
        picture.into().write_to(&mut to, format).unwrap();
        to.into_inner()
    }

    #[test]
    fn a_photo_taken_sideways_is_turned_and_so_is_its_size() {
        // A TIFF of one entry, which says to turn it clockwise.
        let turned = [73, 73, 42, 0, 8, 0, 0, 0, 1, 0, 18, 1, 3, 0, 1, 0, 0, 0, 6, 0, 0, 0, 0, 0, 0, 0];
        let source = RgbImage::from_fn(32, 16, |x, _| if x < 16 { Rgb([255, 0, 0]) } else { Rgb([0, 0, 255]) });
        let mut bytes = Vec::new();
        let mut encoder = JpegEncoder::new(&mut bytes);
        encoder.set_exif_metadata(turned.to_vec()).unwrap();
        encoder.encode_image(&source).unwrap();
        let (size, small) = made(&bytes, ROOM);
        assert_eq!((size, small.width(), small.height()), ((16, 32), 80, 160));
        let rgb = small.into_rgb8();
        assert!(rgb[(40, 8)][0] > 240 && rgb[(40, 150)][2] > 240);
    }

    // Encoders that tune their tables, as many sites and cameras do, write each colour in a scan of its own. The
    // decoder once read half of such a picture.
    #[test]
    fn a_scan_for_each_colour_reads_as_one_for_all() {
        let source = RgbImage::from_fn(240, 176, |x, y| Rgb([x as u8, (y + 40) as u8, 255 - (x / 2 + y / 3) as u8]));
        for sampling in [SamplingFactor::R_4_2_0, SamplingFactor::R_4_2_2, SamplingFactor::R_4_4_4] {
            let read = |scans: bool| {
                let mut bytes = Vec::new();
                let mut encoder = jpeg_encoder::Encoder::new(&mut bytes, 90);
                encoder.set_sampling_factor(sampling);
                encoder.set_optimized_huffman_tables(scans);
                encoder.encode(&source, 240, 176, jpeg_encoder::ColorType::Rgb).unwrap();
                made(&bytes, ROOM).1.into_rgb8()
            };
            assert!(read(true) == read(false), "{sampling:?}");
        }
    }

    #[test]
    fn the_first_frame_and_what_can_be_seen_through() {
        let mut gif = Vec::new();
        for colour in [Rgba([255, 0, 0, 255]), Rgba([0, 0, 255, 255])] {
            let frame = Frame::new(RgbaImage::from_pixel(4, 1, colour));
            if gif.is_empty() {
                GifEncoder::new(&mut gif).encode_frames([frame.clone(), frame]).unwrap();
            }
        }
        let (size, first) = made(&gif, 4096);
        assert_eq!((size, first.width(), first.height()), ((4, 1), 160, 40));
        assert_eq!(first.into_rgba8()[(8, 8)], Rgba([255, 0, 0, 255]));

        // The red under every second, clear pixel is not in the picture.
        let hidden = RgbaImage::from_fn(640, 320, |x, _| if x % 2 == 0 { Rgba([0, 255, 0, 255]) } else { Rgba([255, 0, 0, 0]) });
        let (_, small) = made(&written(hidden, ImageFormat::Png), 4096);
        assert_eq!(small.into_rgba8()[(80, 40)], Rgba([0, 255, 0, 128]));
    }

    #[test]
    fn what_makes_none_and_what_is_left_to_the_device() {
        let wide = written(RgbImage::new(16_385, 1), ImageFormat::Png);
        assert_eq!(small(&wide, ROOM), Err(Unopened::No));
        assert_eq!(small(&wide[..18], ROOM), Err(Unopened::No));
        assert_eq!(small(b"\0\0\0\x18ftypheic", ROOM), Err(Unopened::Codec));
        // A lossless WebP of nine million pixels, by its first bytes alone.
        let size = (3000 - 1) | (3000 - 1) << 14;
        let webp = [&b"RIFF\x20\0\0\0WEBPVP8L\x10\0\0\0\x2f"[..], &u32::to_le_bytes(size), &[0; 16]].concat();
        assert_eq!(small(&webp, ROOM), Err(Unopened::Codec));
        for format in [ImageFormat::Bmp, ImageFormat::WebP] {
            let bytes = written(RgbImage::new(24, 8), format);
            let (size, thumb) = made(&bytes, ROOM);
            assert_eq!((size, thumb.width(), thumb.height()), ((24, 8), 160, 53));
            assert_eq!(small(&bytes, 8), Err(Unopened::No));
        }
        assert!(file_thumbnail("no such file", 9).is_err());
    }
}
