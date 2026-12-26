//! Pictures made to fit where they go. What only the device's own codec opens (HEIC) or draws (the part of a picture
//! someone chose) is done by the face, which hands the pixels here.
mod assistant;
mod encoded;
mod sticker;
mod thumbnail;

pub use assistant::CALLS as ASSISTANT;
pub use encoded::CALLS as ENCODED;
pub use sticker::CALLS as STICKER;
pub use thumbnail::CALLS as THUMBNAIL;

use image::metadata::Orientation;
use image::{DynamicImage, ImageDecoder, ImageFormat, ImageReader, Limits};
use std::io::{Cursor, ErrorKind, Write};

/// The longest side of a picture opened here.
const LONGEST: u32 = 16_384;
/// The largest lossless WebP opened here: it takes its pixels twice over while it is.
const LOSSLESS_WEBP: u64 = 8 << 20;

/// Why a picture could not be opened.
#[derive(Debug, PartialEq)]
enum Unopened {
    /// The device's codec may: a format of its own, or a size it can bring down while it reads.
    Codec,
    No,
}

/// Opens a picture's first frame, and says how it is to be turned. `pixels` and `bytes` are the most it may come to.
fn open(picture: &[u8], pixels: u64, bytes: u64) -> Result<(DynamicImage, ImageFormat, Orientation), Unopened> {
    let format = image::guess_format(picture).ok().filter(ImageFormat::reading_enabled).ok_or(Unopened::Codec)?;
    let mut limits = Limits::default();
    limits.max_image_width = Some(LONGEST);
    limits.max_image_height = Some(LONGEST);
    limits.max_alloc = Some(bytes);
    let mut reader = ImageReader::with_format(Cursor::new(picture), format);
    reader.limits(limits);
    let mut decoder = reader.into_decoder().map_err(|_| Unopened::No)?;
    let (width, height) = decoder.dimensions();
    let area = u64::from(width) * u64::from(height);
    if area == 0 || area > pixels {
        return Err(Unopened::No);
    }
    // Four bytes a pixel, which it is made into where it can be seen through. The decoder counts only its own.
    let lossless = picture.get(12..16) == Some(b"VP8L") && area > LOSSLESS_WEBP;
    if lossless || decoder.total_bytes().max(area * 4) > bytes {
        return Err(Unopened::Codec);
    }
    let orientation = decoder.orientation().unwrap_or(Orientation::NoTransforms);
    let opened = DynamicImage::from_decoder(decoder).map_err(|_| Unopened::No)?;
    Ok((opened, format, orientation))
}

/// Somewhere to write a picture of no more than `most` bytes.
struct Within {
    bytes: Vec<u8>,
    most: usize,
    over: bool,
}

impl Write for Within {
    fn write(&mut self, more: &[u8]) -> std::io::Result<usize> {
        self.over |= self.bytes.len() + more.len() > self.most;
        if self.over {
            return Err(ErrorKind::StorageFull.into());
        }
        self.bytes.extend(more);
        Ok(more.len())
    }
    fn flush(&mut self) -> std::io::Result<()> {
        Ok(())
    }
}

/// What `encode` writes. None as soon as it is more than `most` bytes, or where it can't be written.
fn within<E>(most: usize, encode: impl FnOnce(&mut Within) -> Result<(), E>) -> Option<Vec<u8>> {
    let mut to = Within { bytes: Vec::new(), most, over: false };
    let written = encode(&mut to).is_ok();
    // An encoder may write its end as it is dropped, and has nobody to tell where that failed.
    (written && !to.over).then_some(to.bytes)
}
