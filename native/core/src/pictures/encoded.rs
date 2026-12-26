//! Pixels the face has cut out of a picture, made into JPEGs small enough to be sent: a profile picture at its three
//! sizes, a banner, a circle's face.
use super::within;
use crate::{calls, wire};
use image::imageops::{FilterType::Triangle, resize};
use image::{ImageBuffer, Rgb, RgbImage, Rgba};
use jpeg_encoder::{ColorType, Encoder, SamplingFactor};

/// The most each may be in bytes: lib/me/pictures.dart has them as letters of base64.
const SHARP: usize = 40_000 / 4 * 3;
const SMALL: usize = 14_000 / 4 * 3;
const FULL: usize = 280_000 / 4 * 3;

wire! {
    /// A profile picture at its three sizes, each a square JPEG. Empty where none is small enough.
    pub struct ProfileSizes {
        pub sharp: Vec<u8>,
        pub small: Vec<u8>,
        pub full: Vec<u8>,
    }
}

calls! {
    aside {
        /// A profile picture of a square of pixels (RGBA), `side` each way. None where not even the sharp one fits.
        pub fn profile_sizes(rgba: &[u8], side: u32) -> Option<ProfileSizes> {
            // On white before it is made smaller: the colour of clear pixels is no part of the picture, and must not
            // run into its edges.
            let square = on_white(rgba, side, side);
            Some(ProfileSizes {
                sharp: fitted(&square, &[256, 224, 192, 160, 128], &[84, 74, 64], SHARP)?,
                small: fitted(&square, &[128, 112, 96, 80, 64], &[72, 60], SMALL).unwrap_or_default(),
                full: fitted(&square, &[640, 512, 384], &[90, 82], FULL).unwrap_or_default(),
            })
        }

        /// Pixels (RGBA) as a JPEG of the first of `qualities` that takes no more than `most` bytes. None where none
        /// does.
        pub fn jpeg_within(rgba: &[u8], width: u32, height: u32, qualities: &[u8], most: u32) -> Option<Vec<u8>> {
            let picture = on_white(rgba, width, height);
            steps(qualities).find_map(|quality| jpeg(&picture, quality, SamplingFactor::R_4_2_0, most as usize))
        }

        /// Pixels (RGBA) as a JPEG with every pixel's colour kept.
        pub fn jpeg_whole(rgba: &[u8], width: u32, height: u32, quality: u8) -> Option<Vec<u8>> {
            jpeg(&on_white(rgba, width, height), quality, SamplingFactor::R_4_4_4, usize::MAX)
        }
    }
}

/// A JPEG has no clear pixels: a picture is put on a white page.
fn on_white(rgba: &[u8], width: u32, height: u32) -> RgbImage {
    let picture: ImageBuffer<Rgba<u8>, _> = ImageBuffer::from_raw(width, height, rgba).expect("four bytes a pixel");
    RgbImage::from_fn(width, height, |x, y| {
        let Rgba([r, g, b, a]) = *picture.get_pixel(x, y);
        let alpha = u16::from(a);
        Rgb([r, g, b].map(|c| ((u16::from(c) * alpha + 127) / 255 + (255 - alpha)) as u8))
    })
}

fn jpeg(picture: &RgbImage, quality: u8, sampling: SamplingFactor, most: usize) -> Option<Vec<u8>> {
    let (width, height) = (picture.width().try_into().ok()?, picture.height().try_into().ok()?);
    within(most, |to| {
        let mut encoder = Encoder::new(to, quality);
        encoder.set_sampling_factor(sampling);
        encoder.encode(picture, width, height, ColorType::Rgb)
    })
}

/// These JPEGs come out 1 to 3% larger than those of the encoder the limits were first set with. A little under each
/// quality is tried too, so that this never costs a whole step of quality or size. (Not the encoder's optimized
/// tables: with those it writes a scan for each colour, which the decoder in apps already out there misreads.)
fn steps(qualities: &[u8]) -> impl Iterator<Item = u8> {
    qualities.iter().enumerate().flat_map(move |(i, &quality)| {
        let next = qualities.get(i + 1).copied().unwrap_or(0);
        let under = quality.checked_sub(3).filter(|&under| under > next);
        [Some(quality), under].into_iter().flatten()
    })
}

/// The first of `sizes`, none of them more than the square is, that fits at one of `qualities`.
fn fitted(square: &RgbImage, sizes: &[u32], qualities: &[u8], most: usize) -> Option<Vec<u8>> {
    sizes.iter().filter(|&&side| side <= square.width()).find_map(|&side| {
        let smaller = (side < square.width()).then(|| resize(square, side, side, Triangle));
        let picture = smaller.as_ref().unwrap_or(square);
        steps(qualities).find_map(|quality| jpeg(picture, quality, SamplingFactor::R_4_2_0, most))
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A picture no encoder can do much with.
    fn busy(width: u32, height: u32) -> Vec<u8> {
        (0..width * height).flat_map(|i| [(i * 71) as u8, (i * 39 / 7) as u8, (i / 5) as u8, 255]).collect()
    }

    #[test]
    fn what_can_be_seen_through_is_put_on_white() {
        let one = |rgba: [u8; 4]| on_white(&rgba, 1, 1).get_pixel(0, 0).0;
        assert_eq!(one([255, 0, 0, 128]), [255, 127, 127]);
        assert_eq!(one([0; 4]), [255; 3]);
        assert_eq!(one([1, 2, 3, 255]), [1, 2, 3]);
    }

    #[test]
    fn one_that_is_too_large_gives_way_to_the_next_and_none_is_cut_short() {
        let rgba = busy(128, 64);
        let low = jpeg_within(&rgba, 128, 64, &[45], 1 << 20).unwrap();
        let most = low.len() as u32;
        assert_eq!(jpeg_within(&rgba, 128, 64, &[96], most), None);
        assert_eq!(jpeg_within(&rgba, 128, 64, &[96, 45], most), Some(low));
        assert!(jpeg_whole(&rgba, 128, 64, 45).unwrap().len() > most as usize);
    }

    #[test]
    fn a_little_under_each_quality_is_tried_before_the_next() {
        assert_eq!(steps(&[84, 74, 72, 2]).collect::<Vec<_>>(), [84, 81, 74, 72, 69, 2]);
        let rgba = busy(160, 64);
        let at = |quality, most| jpeg_within(&rgba, 160, 64, &[quality, 64], most).unwrap().len() as u32;
        let (asked, under) = (at(84, 1 << 15), at(81, 1 << 15));
        // As much too large as this encoder's files are: not down to 64.
        assert!(under < asked * 97 / 100);
        assert_eq!(at(84, asked * 97 / 100), under);
    }

    #[test]
    fn never_made_larger_and_smaller_where_it_has_to_be() {
        let square = on_white(&busy(256, 256), 256, 256);
        assert_eq!(fitted(&square, &[384], &[90], FULL), None);
        let small = fitted(&square, &[128], &[84], SHARP).unwrap();
        let fits = fitted(&square, &[256, 128], &[84], small.len()).unwrap();
        assert_eq!(image::load_from_memory(&fits).unwrap().width(), 128);
        assert_eq!(fitted(&square, &[128], &[84], 1), None);
        let all = profile_sizes(&busy(300, 300), 300).unwrap();
        assert!(all.sharp.len() <= SHARP && all.small.len() <= SMALL && all.full.is_empty());
        let sides = [all.sharp, all.small].map(|jpeg| image::load_from_memory(&jpeg).unwrap().width());
        assert_eq!(sides, [256, 128]);
    }
}
