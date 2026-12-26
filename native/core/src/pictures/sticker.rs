//! A picture an assistant drew, cut out of its ground to be a sticker.
use super::within;
use crate::calls;
use image::codecs::png::{CompressionType, FilterType, PngEncoder};
use image::{ExtendedColorType, ImageEncoder};

type Pixel = [u8; 4];

calls! {
    aside {
        /// Cuts a drawing (RGBA pixels) out of its plain or checkered ground and gives it a white rim, as a PNG. None
        /// where it has no such ground: it can be seen through already, or its edges are part of it.
        pub fn sticker_cutout(rgba: &[u8], width: u32, height: u32) -> Option<Vec<u8>> {
            let mut pixels = rgba.as_chunks().0.to_vec();
            assert_eq!(pixels.len(), (width * height) as usize);
            if !cut_out(&mut pixels, width as usize, height as usize) {
                return None;
            }
            within(usize::MAX, |to| {
                PngEncoder::new_with_quality(to, CompressionType::Level(3), FilterType::Paeth)
                    .write_image(pixels.as_flattened(), width, height, ExtendedColorType::Rgba8)
            })
        }
    }
}

fn cut_out(pixels: &mut [Pixel], w: usize, h: usize) -> bool {
    if w.min(h) < 32 || pixels.iter().any(|p| p[3] != 255) {
        return false;
    }
    let sides = pixels.chunks_exact(w).flat_map(|row| [row[0], row[w - 1]]);
    let edges = pixels[..w].iter().chain(&pixels[pixels.len() - w..]).copied();
    let floor = match sides.chain(edges).map(neutral).min() {
        Some(249..) => 243,
        Some(darkest @ 170..) if checkered(pixels, w, h) => darkest - 20,
        _ => return false,
    };
    let Some(mut distance) = outside(pixels, w, floor) else {
        return false;
    };
    measure(&mut distance, w, h);
    let thick = w.min(h) as f64 / 56.0;
    let rim: [Pixel; 256] = std::array::from_fn(|d| match ((thick + 0.5 - d as f64 / 3.0).clamp(0.0, 1.0) * 255.0).round() as u8 {
        0 => [0; 4],
        alpha => [255, 255, 255, alpha],
    });
    for (pixel, d) in pixels.iter_mut().zip(distance) {
        if d != 0 {
            *pixel = rim[d as usize];
        }
    }
    true
}

/// How light a grey is. A colour is none.
fn neutral([r, g, b, _]: Pixel) -> u8 {
    let low = r.min(g).min(b);
    if r.max(g).max(b) - low <= 10 { low } else { 0 }
}

/// Whether it is on the squares that stand for "clear", painted as if they were. Opposite corners of a square are
/// alike along the top and the left, which no stripes are.
fn checkered(pixels: &[Pixel], w: usize, h: usize) -> bool {
    let light = |x: usize, y: usize| pixels[y * w + x][1];
    (2..=w.min(h) / 8).any(|step| {
        let alike = (0..64).filter(|n| {
            let inset = n * step / 64;
            let (x, y) = if n % 2 == 0 { ((w - step) * n / 64, inset) } else { (inset, (h - step) * n / 64) };
            let (a, b) = (light(x, y), light(x + step, y));
            a.abs_diff(b) >= 9 && a.abs_diff(light(x + step, y + step)) <= 5 && b.abs_diff(light(x, y + step)) <= 5
        });
        alike.count() >= 32
    })
}

/// 255 for each pixel of the ground, reached from the corner. White inside the drawing is not reached, and stays.
/// None where there is nothing but ground.
fn outside(pixels: &[Pixel], w: usize, floor: u8) -> Option<Vec<u8>> {
    let mut distance = vec![0; pixels.len()];
    let mut reached = Vec::with_capacity(pixels.len());
    distance[0] = 255;
    reached.push(0u32);
    let mut next = 0;
    while let Some(&i) = reached.get(next) {
        next += 1;
        let i = i as usize;
        let around =
            [(!i.is_multiple_of(w)).then(|| i - 1), (i % w != w - 1).then_some(i + 1), i.checked_sub(w), (i + w < pixels.len()).then_some(i + w)];
        for at in around.into_iter().flatten() {
            if distance[at] == 0 && neutral(pixels[at]) >= floor {
                distance[at] = 255;
                reached.push(at as u32);
            }
        }
    }
    (reached.len() < pixels.len()).then_some(distance)
}

/// How far each pixel of the ground is from the drawing: three a step, four a step aslant. The outermost pixels are
/// left out, as they have to stay clear.
fn measure(distance: &mut [u8], w: usize, h: usize) {
    for forward in [true, false] {
        for y in 1..h - 1 {
            for x in 1..w - 1 {
                let near = y * w + x;
                let i = if forward { near } else { distance.len() - 1 - near };
                if distance[i] == 0 {
                    continue;
                }
                let (beside, row) = if forward { (i - 1, i - w) } else { (i + 1, i + w) };
                let straight = distance[beside].min(distance[row]).saturating_add(3);
                let aslant = distance[row - 1].min(distance[row + 1]).saturating_add(4);
                distance[i] = distance[i].min(straight).min(aslant);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn drawn(on: impl Fn(u32, u32) -> u8) -> Vec<u8> {
        (0..64 * 48u32)
            .flat_map(|i| {
                let (x, y) = (i % 64, i / 64);
                let drawing = (20..44).contains(&x) && (12..36).contains(&y);
                let white = (30..34).contains(&x) && (22..26).contains(&y);
                let light = on(x, y);
                if drawing && !white {
                    [200, 30, 40, 255]
                } else if white {
                    [255; 4]
                } else {
                    [light, light, light, 255]
                }
            })
            .collect()
    }

    #[test]
    fn nothing_to_cut_out() {
        let mut plain = vec![255; 64 * 48 * 4];
        assert_eq!(sticker_cutout(&plain, 64, 48), None);
        plain[403] = 254;
        assert_eq!(sticker_cutout(&plain, 64, 48), None);
        assert_eq!(sticker_cutout(&drawn(|x, _| if x % 16 < 8 { 255 } else { 204 }), 64, 48), None);
    }

    #[test]
    fn cut_out_of_white_and_of_squares() {
        for picture in [drawn(|_, _| 255), drawn(|x, y| if (x / 4 + y / 4) % 2 == 0 { 255 } else { 204 })] {
            let png = sticker_cutout(&picture, 64, 48).unwrap();
            let made = image::load_from_memory(&png).unwrap().into_rgba8();
            let at = |x, y| made.get_pixel(x, y).0;
            assert_eq!((at(0, 0), at(63, 47)), ([0; 4], [0; 4]));
            // The drawing with the white inside it, and a rim around it.
            assert_eq!((at(21, 13), at(31, 23), at(19, 20)[..3].to_vec()), ([200, 30, 40, 255], [255; 4], vec![255; 3]));
            assert!(at(19, 20)[3] > 0);
        }
    }
}
