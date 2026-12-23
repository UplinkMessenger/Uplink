//! Sort only the timestamps. Message contents and ownership stay in Dart.
const MAX_ROWS: usize = 1 << 20;

fn order(times: &[i64], out: &mut [u32]) {
    for (i, slot) in out.iter_mut().enumerate() {
        *slot = i as u32;
    }
    // The original index resolves ties without an additional sort buffer.
    out.sort_unstable_by_key(|&i| (times[i as usize], i));
}

#[allow(unsafe_code)]
mod ffi {
    /// # Safety
    /// The caller provides count aligned timestamps and a separate writable
    /// array of count indices. Both remain valid only for this call.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn uplink_chronology_v1(
        times: *const i64,
        out: *mut u32,
        count: usize,
    ) -> i32 {
        if count == 0
            || count > super::MAX_ROWS
            || times.is_null()
            || out.is_null()
            || !times.is_aligned()
            || !out.is_aligned()
        {
            return 0;
        }
        i32::from(
            std::panic::catch_unwind(|| {
                // SAFETY: length is bounded and the caller owns both buffers.
                let times = unsafe { std::slice::from_raw_parts(times, count) };
                // SAFETY: this output is exclusive and does not alias the input.
                let out = unsafe { std::slice::from_raw_parts_mut(out, count) };
                super::order(times, out);
            })
            .is_ok(),
        )
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn signed_times_and_equal_keys() {
        let mut out = [0; 6];
        super::order(&[7, i64::MAX, 7, i64::MIN, -1, 7], &mut out);
        assert_eq!(out, [3, 4, 0, 2, 5, 1]);
    }
}
