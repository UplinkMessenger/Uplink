//! A picture made ready to be shown to an assistant.
use super::{open, within};
use crate::calls::Refusal;
use crate::{calls, wire};
use image::codecs::{jpeg::JpegEncoder, png::PngEncoder};
use image::{DynamicImage, GenericImageView, ImageEncoder, ImageFormat, Rgb, RgbImage, Rgba, RgbaImage, imageops};

/// The most a ready picture weighs, and the longest side and the most 28-pixel patches of one Claude reads as it is.
const WEIGHT: usize = 1100 * 1024;
const LONGEST: f64 = 2576.0;
const PATCHES: u32 = 4784;
/// The largest opened here: a photo of 200 million pixels, which some phones take.
const PIXELS: u64 = 256 << 20;
const OPENED: u64 = 1 << 30;

wire! {
    /// A picture as an assistant takes one.
    pub struct ReadyPicture {
        /// `image/png`, `image/jpeg`, `image/gif` or `image/webp`.
        pub mime: String,
        pub picture: Vec<u8>,
    }
}

calls! {
    aside {
        /// The picture at `path` as Claude takes one: as it is where that fits, else smaller, or a JPEG. None where it
        /// is no picture that can be opened here.
        pub fn assistant_picture(path: &str) -> Result<Option<ReadyPicture>, Refusal> {
            Ok(ready(std::fs::read(path)?, WEIGHT))
        }
    }
}

fn ready(picture: Vec<u8>, most: usize) -> Option<ReadyPicture> {
    let (mut opened, format, orientation) = open(&picture, PIXELS, OPENED).ok()?;
    let as_it_is = match format {
        ImageFormat::Png | ImageFormat::Jpeg | ImageFormat::Gif | ImageFormat::WebP => picture.len() <= most,
        _ => false,
    };
    let (width, height) = opened.dimensions();
    let scale = scale(width, height);
    if scale == 1.0 && as_it_is {
        return Some(ReadyPicture { mime: format.to_mime_type().into(), picture });
    }
    drop(picture);
    if scale < 1.0 {
        let side = |n| ((f64::from(n) * scale).round() as u32).max(1);
        opened = averaged(&opened, side(width), side(height));
    }
    opened.apply_orientation(orientation);
    if matches!(format, ImageFormat::Png | ImageFormat::Gif) || opened.color().has_alpha() {
        let png = within(most, |to| PngEncoder::new(to).write_image(opened.as_bytes(), opened.width(), opened.height(), opened.color().into()));
        if let Some(picture) = png {
            return Some(ReadyPicture { mime: "image/png".into(), picture });
        }
    }
    let mut page = on_white(opened);
    loop {
        for quality in [85, 70, 55] {
            if let Some(picture) = within(most, |to| JpegEncoder::new_with_quality(to, quality).encode_image(&page)) {
                return Some(ReadyPicture { mime: "image/jpeg".into(), picture });
            }
        }
        // A very noisy photo is too heavy even so.
        let smaller = |side: u32| (side * 3 / 4).max(1);
        if page.width().max(page.height()) <= 32 {
            return None;
        }
        page = imageops::thumbnail(&page, smaller(page.width()), smaller(page.height()));
    }
}

/// How much smaller a picture has to be for Claude to read it as it is.
fn scale(width: u32, height: u32) -> f64 {
    let patches = |side, scale: f64| (f64::from(side) * scale / 28.0).ceil() as u32;
    let mut scale = (LONGEST / f64::from(width.max(height))).min(1.0);
    while patches(width, scale) * patches(height, scale) > PATCHES {
        scale *= 0.97;
    }
    scale
}

/// Made smaller, each pixel the average of those it stands for.
fn averaged(picture: &DynamicImage, width: u32, height: u32) -> DynamicImage {
    let across = f64::from(picture.width()) / f64::from(width);
    let down = f64::from(picture.height()) / f64::from(height);
    let from = |n: u32, step: f64| (f64::from(n) * step) as u32;
    let pixels = RgbaImage::from_fn(width, height, |x, y| {
        let (left, right) = (from(x, across), from(x + 1, across));
        let (top, bottom) = (from(y, down), from(y + 1, down));
        let mut sum = [0u32; 4];
        for (row, column) in (top..bottom).flat_map(|row| (left..right).map(move |column| (row, column))) {
            for (sum, c) in sum.iter_mut().zip(picture.get_pixel(column, row).0) {
                *sum += u32::from(c);
            }
        }
        let count = (right - left) * (bottom - top);
        Rgba(sum.map(|sum| (sum / count) as u8))
    });
    let pixels = DynamicImage::ImageRgba8(pixels);
    if picture.color().has_alpha() { pixels } else { DynamicImage::ImageRgb8(pixels.into_rgb8()) }
}

/// A JPEG has no clear pixels: on white, as a page would show it.
fn on_white(picture: DynamicImage) -> RgbImage {
    if !picture.color().has_alpha() {
        return picture.into_rgb8();
    }
    let picture = picture.into_rgba8();
    RgbImage::from_fn(picture.width(), picture.height(), |x, y| {
        let Rgba([r, g, b, a]) = *picture.get_pixel(x, y);
        Rgb([r, g, b].map(|c| (255 - (255 - u16::from(c)) * u16::from(a) / 255) as u8))
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Cursor;

    fn png(picture: impl Into<DynamicImage>) -> Vec<u8> {
        let mut to = Cursor::new(Vec::new());
        picture.into().write_to(&mut to, ImageFormat::Png).unwrap();
        to.into_inner()
    }

    #[test]
    fn made_smaller_by_averages_and_put_on_white() {
        let picture = RgbaImage::from_fn(4, 2, |x, _| Rgba([x as u8 * 30, 20, 10, 0]));
        let small = averaged(&picture.into(), 2, 1);
        assert_eq!(small.get_pixel(1, 0), Rgba([75, 20, 10, 0]));
        assert_eq!(on_white(small)[(0, 0)], Rgb([255; 3]));
    }

    #[test]
    fn one_that_fits_is_left_as_it_is_and_noise_is_made_smaller_until_it_does() {
        let mut random = 18u32;
        let noise = png(RgbImage::from_fn(384, 256, |_, _| {
            random = random.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            Rgb([24, 16, 8].map(|bits| (random >> bits) as u8))
        }));
        let kept = ready(noise.clone(), WEIGHT).unwrap();
        assert_eq!((kept.mime.as_str(), &kept.picture), ("image/png", &noise));
        let made = ready(noise.clone(), 8192).unwrap();
        assert!(made.mime == "image/jpeg" && made.picture.len() <= 8192);
        assert!(image::load_from_memory(&made.picture).unwrap().width() < 384);
        assert_eq!(ready(noise[..24].to_vec(), WEIGHT), None);
    }

    #[test]
    fn a_picture_larger_than_is_read_is_made_smaller() {
        assert_eq!(scale(2576, 1000), 1.0);
        assert!(scale(2576, 2576) < 0.76);
        let made = ready(png(RgbaImage::from_pixel(5152, 8, Rgba([1, 2, 3, 9]))), WEIGHT).unwrap();
        let read = image::load_from_memory(&made.picture).unwrap();
        assert_eq!((made.mime.as_str(), read.width(), read.height()), ("image/png", 2576, 4));
        assert_eq!(read.get_pixel(9, 1), Rgba([1, 2, 3, 9]));
    }

    #[test]
    fn a_picture_of_a_kind_claude_does_not_take_is_made_one_it_does() {
        let mut to = Cursor::new(Vec::new());
        DynamicImage::from(RgbImage::new(40, 20)).write_to(&mut to, ImageFormat::Bmp).unwrap();
        assert_eq!(ready(to.into_inner(), WEIGHT).unwrap().mime, "image/jpeg");
    }
}
