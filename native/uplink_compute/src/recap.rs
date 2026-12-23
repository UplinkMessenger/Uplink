//! Plan a week's prompt pieces in one pass. Split on the original UTF-8
//! budget before collapsing whitespace, as the Dart prompt builder does.
//! Compact each piece in its own UTF-16 span so Dart retains the raw indices.

fn piece(text: &mut [u16], limit: usize) -> Option<[u32; 3]> {
    let (mut read, mut written, mut raw_bytes, mut bytes) = (0, 0, 0, 0);
    let mut gap = false;
    while read < text.len() {
        let u = text[read];
        let (units, cost) = match u {
            0..=0x7f => (1, 1),
            // trim() uses Unicode whitespace, whereas JS \s doesn't match NEL.
            // Leave that edge case and malformed surrogates to the SDK.
            0x85 => return None,
            0x80..=0x7ff => (1, 2),
            0xd800..=0xdbff if matches!(text.get(read + 1), Some(0xdc00..=0xdfff)) => (2, 4),
            0xd800..=0xdfff => return None,
            _ => (1, 3),
        };
        if raw_bytes + cost > limit {
            break;
        }
        raw_bytes += cost;
        if matches!(u, 9..=13 | 32 | 0xa0 | 0x1680 | 0x2000..=0x200a | 0x2028 |
            0x2029 | 0x202f | 0x205f | 0x3000 | 0xfeff)
        {
            gap = written > 0;
        } else {
            if gap {
                text[written] = 32;
                written += 1;
                bytes += 1;
                gap = false;
            }
            text[written] = u;
            if units == 2 {
                text[written + 1] = text[read + 1];
            }
            written += units;
            bytes += cost;
        }
        read += units;
    }
    Some([read as u32, written as u32, bytes as u32])
}

fn plan(rows: &[u32], data: &mut [u16], output: &mut [u32]) -> Option<usize> {
    let mut start: usize = 0;
    let mut count = 0;
    for row in rows.chunks_exact(2) {
        let limit = row[1] as usize;
        if !(1024..=1400).contains(&limit) {
            return None;
        }
        let end = start.checked_add(row[0] as usize)?;
        loop {
            let info = piece(data.get_mut(start..end)?, limit)?;
            output.get_mut(count..count + 3)?.copy_from_slice(&info);
            count += 3;
            start += info[0] as usize;
            if start == end {
                break;
            }
        }
    }
    (start == data.len()).then_some(count)
}

#[allow(unsafe_code)]
mod ffi {
    /// # Safety
    /// The caller owns three independent aligned buffers of the given
    /// element lengths, with exclusive access to text and output.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn uplink_recap_v1(
        rows: *const u32,
        len: usize,
        text: *mut u16,
        units: usize,
        output: *mut u32,
        cap: usize,
    ) -> usize {
        if len == 0
            || len > 131072
            || !len.is_multiple_of(2)
            || units > 4 << 20
            || cap > 1 << 20
            || rows.is_null()
            || text.is_null()
            || output.is_null()
            || !rows.is_aligned()
            || !text.is_aligned()
            || !output.is_aligned()
        {
            return 0;
        }
        std::panic::catch_unwind(|| {
            // SAFETY: bounded lengths, non-overlap and exclusive access as specified above.
            unsafe {
                super::plan(
                    std::slice::from_raw_parts(rows, len),
                    std::slice::from_raw_parts_mut(text, units),
                    std::slice::from_raw_parts_mut(output, cap),
                )
            }
        })
        .ok()
        .flatten()
        .unwrap_or(0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn raw_budget_and_normalized_length() {
        let mut data: Vec<u16> = ("x".repeat(1021) + " 🎶 \na ").encode_utf16().collect();
        let n = data.len() as u32;
        let mut out = [0; 9];
        assert_eq!(plan(&[n, 1024, 0, 1300], &mut data, &mut out), Some(9));
        assert_eq!(out, [1022, 1021, 1021, 6, 4, 6, 0, 0, 0]);
        assert_eq!(String::from_utf16(&data[1022..1026]).unwrap(), "🎶 a");
    }
    #[test]
    fn refuse_invalid_inputs() {
        assert!(plan(&[1, 1200], &mut [0xd800], &mut [0; 3]).is_none());
        assert!(plan(&[1, 0], &mut [1], &mut [0; 3]).is_none());
        assert!(plan(&[1, 1200], &mut [1], &mut [0; 2]).is_none());
        assert!(plan(&[2, 1200], &mut [1], &mut [0; 3]).is_none());
    }
}
